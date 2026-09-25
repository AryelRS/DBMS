/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;


import org.json.JSONObject;
import org.json.JSONArray;
import java.sql.PreparedStatement;

import java.math.BigDecimal;
import java.sql.Blob;
import java.sql.Clob;
import java.sql.Connection;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.Statement;
import java.time.temporal.TemporalAccessor;
import java.util.Base64;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

final class DirectJdbcQueryRunner {
    private static final int MAX_ROWS = 501;

    private final Map<String, Statement> runningStatements = new ConcurrentHashMap<>();
    private final DirectJdbcConnectionPool pool;

    DirectJdbcQueryRunner(DirectJdbcConnectionPool pool) {
        this.pool = pool;
    }

    BridgeObject execute(JSONObject config, String database, String schema, String sql,
                     String executionId, int offset, int pageSize, boolean readOnly) throws Exception {
        return execute(config, database, schema, sql, executionId, offset, pageSize, readOnly, null);
    }

    BridgeObject execute(JSONObject config, String database, String schema, String sql,
                     String executionId, int offset, int pageSize, boolean readOnly,
                     JSONArray parameters) throws Exception {
        offset = Math.max(0, Math.min(500, offset));
        pageSize = Math.max(1, Math.min(500, pageSize));
        long started = System.nanoTime();
        boolean applySchema = "postgres".equals(config.optString("dbType"))
                && schema != null && !schema.trim().isEmpty();
        try (Connection connection = readOnly
                ? pool.borrow(config, database)
                : DirectJdbcConnectionFactory.open(config, database)) {
            connection.setReadOnly(readOnly);
            if (applySchema) setSearchPath(connection, schema.trim());
            try (Statement statement = parameters == null ? connection.createStatement()
                    : connection.prepareStatement(sql)) {
                statement.setQueryTimeout(Math.max(1, config.optInt("queryTimeoutSecs", 60)));
                statement.setMaxRows(Math.min(MAX_ROWS, Math.max(1, offset + pageSize + 1)));
                if (executionId != null && !executionId.isEmpty()) runningStatements.put(executionId, statement);
                boolean hasRows;
                if (parameters == null) {
                    hasRows = statement.execute(sql);
                } else {
                    bindParameters((PreparedStatement) statement, parameters);
                    hasRows = ((PreparedStatement) statement).execute();
                }
                BridgeArray columns = new BridgeArray();
                BridgeArray rows = new BridgeArray();
                int affected = 0;
                boolean hasMore = false;
                if (hasRows) {
                    try (ResultSet result = statement.getResultSet()) {
                        ResultSetMetaData metadata = result.getMetaData();
                        for (int column = 1; column <= metadata.getColumnCount(); column++) {
                            columns.put(metadata.getColumnLabel(column));
                        }
                        int rowIndex = 0;
                        while (result.next()) {
                            if (rowIndex++ < offset) continue;
                            if (rows.length() >= pageSize) {
                                hasMore = true;
                                break;
                            }
                            BridgeArray row = new BridgeArray();
                            for (int column = 1; column <= metadata.getColumnCount(); column++) {
                                row.put(jsonValue(result.getObject(column)));
                            }
                            rows.put(row);
                        }
                    }
                } else {
                    affected = Math.max(0, statement.getUpdateCount());
                }
                return new BridgeObject()
                        .put("columns", columns)
                        .put("rows", rows)
                        .put("affected_rows", affected)
                        .put("execution_time_ms", (System.nanoTime() - started) / 1_000_000)
                        .put("truncated", hasMore)
                        .put("has_more", hasMore);
            } finally {
                if (executionId != null) runningStatements.remove(executionId);
                // El search_path modificado no debe filtrarse a otra petición que reutilice
                // esta conexión del grupo; si no se puede restaurar, se descarta en vez de
                // devolverla al grupo con estado de sesión contaminado.
                if (applySchema) restoreSchema(connection);
            }
        }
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

    private static void restoreSchema(Connection connection) {
        try (Statement reset = connection.createStatement()) {
            reset.execute("RESET search_path");
        } catch (Exception error) {
            DirectJdbcConnectionPool.discard(connection);
        }
    }

    static void bindParameters(PreparedStatement statement, JSONArray parameters) throws Exception {
        if (parameters.length() > 1000) throw new IllegalArgumentException("Máximo 1000 parámetros por consulta.");
        for (int i = 0; i < parameters.length(); i++) {
            Object value = parameters.get(i);
            if (value == JSONObject.NULL) value = null;
            if (value != null && !(value instanceof String || value instanceof Number || value instanceof Boolean))
                throw new IllegalArgumentException("Los parámetros SQL deben ser valores simples.");
            statement.setObject(i + 1, value);
        }
    }

    BridgeObject cancel(String executionId) throws Exception {
        Statement statement = runningStatements.get(DirectJson.required(executionId, "executionId"));
        if (statement != null) statement.cancel();
        return new BridgeObject().put("cancelled", statement != null);
    }

    /** Empaqueta un valor JDBC para cruzar el canal; reutilizado por DirectJdbcScriptRunner. */
    static Object jsonValue(Object value) throws Exception {
        if (value == null) return JSONObject.NULL;
        if (value instanceof byte[]) return "base64:" + Base64.getEncoder().encodeToString((byte[]) value);
        if (value instanceof Blob) {
            Blob blob = (Blob) value;
            return "base64:" + Base64.getEncoder().encodeToString(blob.getBytes(1, (int) Math.min(blob.length(), 1_048_576)));
        }
        if (value instanceof Clob) {
            Clob clob = (Clob) value;
            return clob.getSubString(1, (int) Math.min(clob.length(), 1_048_576));
        }
        // Mantener precisión decimal y enteros grandes al cruzar JSON/Flutter.
        if (value instanceof BigDecimal || value instanceof java.math.BigInteger) return value.toString();
        if (value instanceof Number || value instanceof Boolean || value instanceof String) return value;
        if (value instanceof java.util.Date || value instanceof TemporalAccessor) return value.toString();
        return String.valueOf(value);
    }
}
