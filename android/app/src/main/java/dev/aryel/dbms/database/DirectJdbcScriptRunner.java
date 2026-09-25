package dev.aryel.dbms.database;

import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.Statement;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Ejecuta scripts SQL de varias sentencias con una conexión dedicada (no el grupo
 * de solo lectura, porque el estado de sesión de un script no debe filtrarse a
 * otra petición). Cada sentencia se intenta y se reporta individualmente.
 */
final class DirectJdbcScriptRunner {
    static final int MAX_STATEMENTS = 500;
    static final long MAX_TOTAL_BYTES = 2L * 1024 * 1024;
    static final int MIN_PAGE_SIZE = 1;
    static final int MAX_PAGE_SIZE = 500;
    static final int DEFAULT_PAGE_SIZE = 100;
    static final int GLOBAL_ROW_LIMIT = 5000;
    private static final int MAX_RESULT_ITERATIONS = 100;

    private final ScriptRegistry runningScripts = new ScriptRegistry();

    /** Valida y normaliza la lista de sentencias; nunca ejecuta nada. */
    static List<String> parseStatements(BridgeArray statements) {
        if (statements == null || statements.length() == 0) {
            throw new IllegalArgumentException("El script no contiene sentencias");
        }
        if (statements.length() > MAX_STATEMENTS) {
            throw new IllegalArgumentException("El script admite como máximo 500 sentencias");
        }
        List<String> result = new ArrayList<>();
        long totalBytes = 0;
        for (int index = 0; index < statements.length(); index++) {
            Object raw = statements.opt(index);
            String text = raw == null || JSONObject.NULL.equals(raw) ? "" : String.valueOf(raw);
            String trimmed = text.trim();
            if (trimmed.isEmpty()) {
                throw new IllegalArgumentException("La sentencia " + (index + 1) + " del script está vacía");
            }
            totalBytes += trimmed.getBytes(StandardCharsets.UTF_8).length;
            if (totalBytes > MAX_TOTAL_BYTES) {
                throw new IllegalArgumentException("El script supera 2 MB en total");
            }
            result.add(trimmed);
        }
        return result;
    }

    static int clampPageSize(int pageSize) {
        return Math.max(MIN_PAGE_SIZE, Math.min(MAX_PAGE_SIZE, pageSize));
    }

    /**
     * Autoridad de seguridad del script, antes de abrir ninguna conexión. Reutiliza
     * {@link DatabaseBridge#assertQueryAllowed} clasificando el script completo como
     * de solo lectura solo si todas sus sentencias lo son.
     */
    static void assertScriptAllowed(
            boolean connectionReadOnly,
            boolean production,
            String connectionName,
            boolean readOnly,
            boolean transaction,
            List<String> statements,
            boolean confirmedWrite,
            String productionConfirmation) {
        if (transaction && readOnly) {
            throw new IllegalArgumentException(
                    "La transacción del script requiere desactivar el modo de solo lectura");
        }
        boolean classifiedReadOnly = true;
        for (String statement : statements) {
            if (!DirectSqlSafety.isReadOnlySql(statement)) {
                classifiedReadOnly = false;
                break;
            }
        }
        DatabaseBridge.assertQueryAllowed(
                connectionReadOnly, production, connectionName, readOnly, classifiedReadOnly,
                confirmedWrite, productionConfirmation);
    }

    BridgeObject execute(
            JSONObject config,
            String database,
            String schema,
            List<String> statements,
            String executionId,
            boolean readOnly,
            boolean transaction,
            boolean stopOnError,
            int pageSize) throws Exception {
        try (Connection connection = DirectJdbcConnectionFactory.open(config, database)) {
            return runOnConnection(
                    connection, config, schema, statements, executionId,
                    readOnly, transaction, stopOnError, pageSize);
        }
    }

    /**
     * Lógica del script sobre una conexión ya abierta (no la cierra). Separada de
     * {@link #execute} para poder probarla con una {@link Connection} de prueba sin
     * abrir ninguna conexión JDBC real.
     */
    BridgeObject runOnConnection(
            Connection connection,
            JSONObject config,
            String schema,
            List<String> statements,
            String executionId,
            boolean readOnly,
            boolean transaction,
            boolean stopOnError,
            int pageSize) throws Exception {
        return runOnConnection(
                connection, config, schema, statements, executionId,
                readOnly, transaction, stopOnError, pageSize, GLOBAL_ROW_LIMIT);
    }

    /**
     * Sobrecarga con el tope global de filas como parámetro, para que las pruebas
     * puedan fijar un límite pequeño sin construir miles de filas de prueba.
     */
    BridgeObject runOnConnection(
            Connection connection,
            JSONObject config,
            String schema,
            List<String> statements,
            String executionId,
            boolean readOnly,
            boolean transaction,
            boolean stopOnError,
            int pageSize,
            int rowLimit) throws Exception {
        pageSize = clampPageSize(pageSize);
        long started = System.nanoTime();
        String key = executionId == null || executionId.isEmpty() ? null : executionId;
        ScriptState state = key == null ? null : runningScripts.register(key);
        try {
            connection.setReadOnly(readOnly);
            connection.setAutoCommit(!transaction);
            applySchema(connection, config.optString("dbType"), schema);

            BridgeArray results = new BridgeArray();
            int executed = 0;
            int failedIndex = -1;
            boolean cancelled = false;
            RowBudget budget = new RowBudget(rowLimit);

            for (int index = 0; index < statements.size(); index++) {
                if (state != null && state.cancelled.get()) {
                    cancelled = true;
                    break;
                }
                BridgeObject entry = executeStatement(
                        connection, config, statements.get(index), index, pageSize, budget, state);
                results.put(entry);
                executed++;
                boolean thisFailed = !entry.isNull("error");
                if (thisFailed && failedIndex == -1) failedIndex = index;
                if (state != null && state.cancelled.get()) {
                    cancelled = true;
                    break;
                }
                if (thisFailed && (transaction || stopOnError)) break;
            }

            boolean committed = false;
            boolean rolledBack = false;
            if (transaction) {
                if (cancelled || failedIndex != -1) {
                    rolledBack = safeRollback(connection);
                } else {
                    try {
                        connection.commit();
                        committed = true;
                    } catch (Throwable commitError) {
                        safeRollback(connection);
                        if (commitError instanceof Exception) throw (Exception) commitError;
                        throw (Error) commitError;
                    }
                }
            }

            return new BridgeObject()
                    .put("results", results)
                    .put("executed", executed)
                    .put("failedIndex", failedIndex)
                    .put("cancelled", cancelled)
                    .put("transaction", transaction)
                    .put("committed", committed)
                    .put("rolledBack", rolledBack)
                    .put("rowLimitReached", budget.limitReached)
                    .put("execution_time_ms", (System.nanoTime() - started) / 1_000_000);
        } finally {
            if (key != null) runningScripts.remove(key);
        }
    }

    private BridgeObject executeStatement(
            Connection connection, JSONObject config, String sql, int index, int pageSize,
            RowBudget budget, ScriptState state) {
        long statementStarted = System.nanoTime();
        BridgeObject entry = new BridgeObject().put("index", index);
        BridgeArray columns = new BridgeArray();
        BridgeArray rows = new BridgeArray();
        boolean hasMore = false;
        int extraResults = 0;
        long affected = 0;
        try (Statement statement = connection.createStatement()) {
            statement.setQueryTimeout(Math.max(1, config.optInt("queryTimeoutSecs", 60)));
            statement.setMaxRows(pageSize + 1);
            if (state != null) state.statement = statement;
            try {
                boolean hasRows = statement.execute(sql);
                boolean firstResultCaptured = false;
                int guard = 0;
                while (true) {
                    if (hasRows) {
                        if (!firstResultCaptured) {
                            try (ResultSet resultSet = statement.getResultSet()) {
                                hasMore = readFirstResultSet(resultSet, columns, rows, pageSize, budget);
                            }
                            firstResultCaptured = true;
                        } else {
                            extraResults++;
                            try (ResultSet resultSet = statement.getResultSet()) {
                                // Se cuenta pero no se lee: solo el primer resultado se devuelve.
                            }
                        }
                    } else {
                        int updateCount = statement.getUpdateCount();
                        if (updateCount == -1) break;
                        affected += Math.max(0, updateCount);
                    }
                    guard++;
                    if (guard >= MAX_RESULT_ITERATIONS) break;
                    hasRows = statement.getMoreResults();
                }
            } finally {
                if (state != null) state.statement = null;
            }
            entry.put("error", JSONObject.NULL);
        } catch (Throwable error) {
            entry.put("error", DirectErrors.friendlyMessage(error));
        }
        entry.put("columns", columns)
                .put("rows", rows)
                .put("has_more", hasMore)
                .put("affected_rows", affected)
                .put("extra_results", extraResults)
                .put("execution_time_ms", (System.nanoTime() - statementStarted) / 1_000_000);
        return entry;
    }

    private static boolean readFirstResultSet(
            ResultSet resultSet, BridgeArray columns, BridgeArray rows, int pageSize, RowBudget budget)
            throws Exception {
        ResultSetMetaData metadata = resultSet.getMetaData();
        for (int column = 1; column <= metadata.getColumnCount(); column++) {
            columns.put(metadata.getColumnLabel(column));
        }
        boolean hasMore = false;
        int localCount = 0;
        while (resultSet.next()) {
            if (localCount >= pageSize) {
                hasMore = true;
                break;
            }
            if (!budget.take()) {
                hasMore = true;
                break;
            }
            BridgeArray row = new BridgeArray();
            for (int column = 1; column <= metadata.getColumnCount(); column++) {
                row.put(DirectJdbcQueryRunner.jsonValue(resultSet.getObject(column)));
            }
            rows.put(row);
            localCount++;
        }
        return hasMore;
    }

    private static void applySchema(Connection connection, String dbType, String schema) throws Exception {
        if ("postgres".equals(dbType) && schema != null && !schema.trim().isEmpty()) {
            setSearchPath(connection, schema.trim());
        }
        // MySQL: la base ya actúa como catálogo. SQL Server (jTDS): setSchema no está implementado.
    }

    /**
     * {@code Connection.setSchema} (JDBC 4.1) no está disponible en el android.jar de
     * compilación; se fija {@code search_path} con una sentencia parametrizada. El
     * esquema viaja como parámetro y {@code quote_ident} lo cita en el servidor, sin
     * concatenar SQL con el valor.
     */
    private static void setSearchPath(Connection connection, String schema) throws Exception {
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT set_config('search_path', quote_ident(?), false)")) {
            statement.setString(1, schema);
            statement.execute();
        }
    }

    private static boolean safeRollback(Connection connection) {
        try {
            connection.rollback();
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    /** Cancela el script en curso; usado por el método de puente {@code cancel}. */
    boolean cancel(String executionId) {
        if (executionId == null || executionId.isEmpty()) return false;
        ScriptState state = runningScripts.get(executionId);
        if (state == null) return false;
        state.cancelled.set(true);
        Statement statement = state.statement;
        if (statement != null) {
            try {
                statement.cancel();
            } catch (Throwable ignored) {
                // Best effort: el bucle principal también consulta la bandera «cancelled».
            }
        }
        return true;
    }

    private static final class ScriptState {
        final AtomicBoolean cancelled = new AtomicBoolean(false);
        volatile Statement statement;
    }

    /** Registro de scripts en curso por executionId, independiente del de consultas simples. */
    private static final class ScriptRegistry {
        private final ConcurrentHashMap<String, ScriptState> scripts = new ConcurrentHashMap<>();

        ScriptState register(String key) {
            ScriptState state = new ScriptState();
            scripts.put(key, state);
            return state;
        }

        ScriptState get(String key) {
            return scripts.get(key);
        }

        void remove(String key) {
            scripts.remove(key);
        }
    }

    /** Tope global de filas conservadas en todo el script, compartido entre sentencias. */
    private static final class RowBudget {
        private int remaining;
        boolean limitReached;

        RowBudget(int limit) {
            this.remaining = limit;
        }

        boolean take() {
            if (remaining <= 0) {
                limitReached = true;
                return false;
            }
            remaining--;
            return true;
        }
    }
}
