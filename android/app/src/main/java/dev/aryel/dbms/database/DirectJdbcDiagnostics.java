/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español, ajustes de seguridad/compatibilidad y
 * explicación de bloqueos no visibles en MySQL/MariaDB.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;


import org.json.JSONObject;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.Locale;

/**
 * Diagnósticos fijos de solo lectura para el monitor de sesiones.
 *
 * <p>Flutter selecciona acciones y nunca proporciona SQL administrativo.
 * Las sentencias de cada motor permanecen en Android para limitar las operaciones.</p>
 */
final class DirectJdbcDiagnostics {
    private static final int MAX_SESSIONS = 200;

    private DirectJdbcDiagnostics() {}

    static Object list(JSONObject config, String database, String kind) throws Exception {
        String type = relationalType(config);
        try (Connection connection = DirectJdbcConnectionFactory.open(config, database)) {
            connection.setReadOnly(true);
            String sql;
            if ("sessions".equals(kind)) {
                sql = sessionsSql(type);
            } else if ("locks".equals(kind)) {
                boolean mariaDb = "mysql".equals(type) && connection.getMetaData()
                        .getDatabaseProductVersion().toLowerCase(Locale.ROOT).contains("mariadb");
                if ("mysql".equals(type) && !mariaDb && !performanceSchemaEnabled(connection)) {
                    // Con performance_schema desactivado las tablas de bloqueos existen pero
                    // siempre están vacías: una lista vacía engañaría.
                    throw new IllegalArgumentException(
                            "MySQL tiene performance_schema desactivado: no se pueden ver los bloqueos. "
                                    + "Actívalo en la configuración del servidor.");
                }
                sql = locksSql(type, mariaDb);
            } else {
                throw new IllegalArgumentException("Acción de diagnóstico no admitida: " + kind);
            }
            try (Statement statement = connection.createStatement()) {
                statement.setQueryTimeout(Math.max(1, config.optInt("queryTimeoutSecs", 60)));
                statement.setMaxRows(MAX_SESSIONS);
                try (ResultSet rows = statement.executeQuery(sql)) {
                    return "sessions".equals(kind) ? readSessions(rows) : readLocks(rows);
                } catch (SQLException error) {
                    if ("locks".equals(kind) && "mysql".equals(type) && isPrivilegeError(error)) {
                        throw new IllegalArgumentException("Tu usuario no puede ver los bloqueos: MySQL exige "
                                + "SELECT sobre performance_schema y MariaDB el privilegio PROCESS.\n"
                                + "Detalle del servidor: " + error.getMessage());
                    }
                    throw error;
                }
            }
        }
    }

    private static boolean performanceSchemaEnabled(Connection connection) throws SQLException {
        try (Statement statement = connection.createStatement();
             ResultSet rows = statement.executeQuery("SELECT @@performance_schema")) {
            return rows.next() && rows.getInt(1) != 0;
        }
    }

    /** Falta de SELECT (1142), de un privilegio global como PROCESS (1227) o de acceso (1044). */
    static boolean isPrivilegeError(SQLException error) {
        int code = error.getErrorCode();
        return code == 1142 || code == 1227 || code == 1044;
    }

    static BridgeObject interrupt(JSONObject config, String database, String action, String sessionId) throws Exception {
        String type = relationalType(config);
        long numericSessionId = parseSessionId(sessionId);
        if (!"cancel".equals(action) && !"terminate".equals(action)) {
            throw new IllegalArgumentException("Operación de sesión no admitida: " + action);
        }
        if ("sqlserver".equals(type) && "cancel".equals(action)) {
            throw new IllegalArgumentException("SQL Server no permite cancelar solo la consulta actual; utiliza terminar sesión");
        }

        try (Connection connection = DirectJdbcConnectionFactory.open(config, database)) {
            boolean affected;
            if ("postgres".equals(type)) {
                try (PreparedStatement statement = connection.prepareStatement(postgresInterruptSql(action))) {
                    statement.setLong(1, numericSessionId);
                    statement.setQueryTimeout(Math.max(1, config.optInt("queryTimeoutSecs", 60)));
                    try (ResultSet rows = statement.executeQuery()) {
                        affected = rows.next() && rows.getBoolean(1);
                    }
                }
            } else {
                // KILL no admite parámetros en MySQL y SQL Server.
                // numericSessionId ya se validó como entero positivo.
                String sql;
                if ("mysql".equals(type)) {
                    sql = "cancel".equals(action)
                            ? "KILL QUERY " + numericSessionId
                            : "KILL CONNECTION " + numericSessionId;
                } else {
                    // KILL de SQL Server siempre termina la sesión; la interfaz
                    // ofrece únicamente terminar para este motor.
                    sql = "KILL " + numericSessionId;
                }
                try (Statement statement = connection.createStatement()) {
                    statement.setQueryTimeout(Math.max(1, config.optInt("queryTimeoutSecs", 60)));
                    statement.execute(sql);
                    affected = true;
                }
            }
            if (!affected) throw new IllegalArgumentException("La sesión no existe, terminó o tu usuario carece de permisos");
            return new BridgeObject()
                    .put("ok", true)
                    .put("message", "cancel".equals(action) ? "Se solicitó cancelar la consulta en ejecución" : "Se solicitó terminar la sesión de la base");
        }
    }

    /** Las funciones reciben el PID como {@code integer}: con un {@code bigint} no existen. */
    static String postgresInterruptSql(String action) {
        String function = "cancel".equals(action) ? "pg_cancel_backend" : "pg_terminate_backend";
        return "SELECT " + function + "(CAST(? AS integer))";
    }

    static String sessionsSql(String type) {
        if ("postgres".equals(type)) {
            return "SELECT CAST(pid AS text) AS session_id, COALESCE(usename, '') AS user_name, "
                    + "COALESCE(datname, '') AS database_name, COALESCE(client_addr::text, 'local') AS client, "
                    + "COALESCE(state, '') AS state, COALESCE(application_name, '') AS command, "
                    + "COALESCE(query, '') AS query_text, CAST(query_start AS text) AS query_started_at, "
                    + "CAST(xact_start AS text) AS transaction_started_at, "
                    + "CASE WHEN query_start IS NULL THEN 0 ELSE CAST(EXTRACT(EPOCH FROM (clock_timestamp() - query_start)) * 1000 AS bigint) END AS duration_ms, "
                    + "CASE WHEN xact_start IS NULL THEN 0 ELSE CAST(EXTRACT(EPOCH FROM (clock_timestamp() - xact_start)) * 1000 AS bigint) END AS transaction_duration_ms, "
                    + "COALESCE(wait_event_type, '') AS wait_type, COALESCE(wait_event, '') AS wait_event "
                    + "FROM pg_stat_activity WHERE pid <> pg_backend_pid() AND datname IS NOT NULL "
                    + "ORDER BY xact_start NULLS LAST, query_start NULLS LAST";
        }
        if ("mysql".equals(type)) {
            return "SELECT CAST(ID AS CHAR) AS session_id, COALESCE(USER, '') AS user_name, "
                    + "COALESCE(DB, '') AS database_name, COALESCE(HOST, '') AS client, "
                    + "COALESCE(STATE, '') AS state, COALESCE(COMMAND, '') AS command, "
                    + "COALESCE(INFO, '') AS query_text, '' AS query_started_at, '' AS transaction_started_at, "
                    + "CAST(COALESCE(TIME, 0) * 1000 AS SIGNED) AS duration_ms, 0 AS transaction_duration_ms, "
                    + "CASE WHEN STATE IS NULL THEN '' ELSE STATE END AS wait_type, '' AS wait_event "
                    + "FROM information_schema.PROCESSLIST WHERE ID <> CONNECTION_ID() ORDER BY TIME DESC";
        }
        return "SELECT CAST(s.session_id AS varchar(20)) AS session_id, COALESCE(s.login_name, '') AS user_name, "
                + "COALESCE(DB_NAME(r.database_id), '') AS database_name, COALESCE(s.host_name, '') AS client, "
                + "COALESCE(r.status, s.status, '') AS state, COALESCE(r.command, '') AS command, "
                + "COALESCE(t.text, '') AS query_text, COALESCE(CONVERT(varchar(33), r.start_time, 126), '') AS query_started_at, "
                + "COALESCE(CONVERT(varchar(33), tx.transaction_begin_time, 126), '') AS transaction_started_at, "
                + "COALESCE(r.total_elapsed_time, 0) AS duration_ms, "
                + "CASE WHEN tx.transaction_begin_time IS NULL THEN 0 ELSE DATEDIFF_BIG(millisecond, tx.transaction_begin_time, GETDATE()) END AS transaction_duration_ms, "
                + "COALESCE(r.wait_type, '') AS wait_type, COALESCE(r.wait_resource, '') AS wait_event "
                + "FROM sys.dm_exec_sessions s LEFT JOIN sys.dm_exec_requests r ON r.session_id = s.session_id "
                + "LEFT JOIN sys.dm_exec_connections c ON c.session_id = s.session_id "
                + "OUTER APPLY sys.dm_exec_sql_text(COALESCE(r.sql_handle, c.most_recent_sql_handle)) t "
                + "OUTER APPLY (SELECT MIN(active_tx.transaction_begin_time) AS transaction_begin_time "
                + "FROM sys.dm_tran_session_transactions session_tx "
                + "JOIN sys.dm_tran_active_transactions active_tx ON active_tx.transaction_id = session_tx.transaction_id "
                + "WHERE session_tx.session_id = s.session_id) tx "
                + "WHERE s.is_user_process = 1 AND s.session_id <> @@SPID "
                + "ORDER BY COALESCE(r.total_elapsed_time, 0) DESC, s.session_id";
    }

    static String locksSql(String type, boolean mariaDb) {
        if ("postgres".equals(type)) {
            return "SELECT CAST(waiting.pid AS text) AS waiting_session_id, CAST(blocking.pid AS text) AS blocking_session_id, "
                    + "COALESCE(waiting.datname, '') AS database_name, COALESCE(waiting.wait_event, '') AS object_name, "
                    + "COALESCE(waiting.wait_event_type, 'Lock') AS wait_type, "
                    + "CASE WHEN waiting.query_start IS NULL THEN 0 ELSE CAST(EXTRACT(EPOCH FROM (clock_timestamp() - waiting.query_start)) * 1000 AS bigint) END AS duration_ms, "
                    + "COALESCE(waiting.query, '') AS waiting_query, COALESCE(blocking.query, '') AS blocking_query "
                    + "FROM pg_stat_activity waiting CROSS JOIN LATERAL unnest(pg_blocking_pids(waiting.pid)) AS blocker(pid) "
                    + "JOIN pg_stat_activity blocking ON blocking.pid = blocker.pid ORDER BY duration_ms DESC";
        }
        if ("mysql".equals(type) && mariaDb) {
            return "SELECT CAST(requesting.trx_mysql_thread_id AS CHAR) AS waiting_session_id, "
                    + "CAST(blocking.trx_mysql_thread_id AS CHAR) AS blocking_session_id, "
                    + "'' AS database_name, COALESCE(w.requested_lock_id, '') AS object_name, "
                    + "'InnoDB lock' AS wait_type, CAST(TIMESTAMPDIFF(MICROSECOND, requesting.trx_wait_started, NOW()) / 1000 AS SIGNED) AS duration_ms, "
                    + "COALESCE(requesting.trx_query, '') AS waiting_query, COALESCE(blocking.trx_query, '') AS blocking_query "
                    + "FROM information_schema.INNODB_LOCK_WAITS w "
                    + "JOIN information_schema.INNODB_TRX requesting ON requesting.trx_id = w.requesting_trx_id "
                    + "JOIN information_schema.INNODB_TRX blocking ON blocking.trx_id = w.blocking_trx_id "
                    + "ORDER BY duration_ms DESC";
        }
        if ("mysql".equals(type)) {
            return "SELECT CAST(requesting_thread.PROCESSLIST_ID AS CHAR) AS waiting_session_id, "
                    + "CAST(blocking_thread.PROCESSLIST_ID AS CHAR) AS blocking_session_id, "
                    + "COALESCE(requesting_lock.OBJECT_SCHEMA, '') AS database_name, "
                    + "COALESCE(CONCAT(requesting_lock.OBJECT_SCHEMA, '.', requesting_lock.OBJECT_NAME), '') AS object_name, "
                    + "COALESCE(requesting_lock.LOCK_TYPE, 'InnoDB lock') AS wait_type, "
                    + "CAST(COALESCE(requesting_thread.PROCESSLIST_TIME, 0) * 1000 AS SIGNED) AS duration_ms, "
                    + "COALESCE(requesting_sql.SQL_TEXT, requesting_thread.PROCESSLIST_INFO, '') AS waiting_query, "
                    + "COALESCE(blocking_sql.SQL_TEXT, blocking_thread.PROCESSLIST_INFO, '') AS blocking_query "
                    + "FROM performance_schema.data_lock_waits w "
                    + "JOIN performance_schema.data_locks requesting_lock ON requesting_lock.ENGINE_LOCK_ID = w.REQUESTING_ENGINE_LOCK_ID "
                    + "JOIN performance_schema.data_locks blocking_lock ON blocking_lock.ENGINE_LOCK_ID = w.BLOCKING_ENGINE_LOCK_ID "
                    + "LEFT JOIN performance_schema.threads requesting_thread ON requesting_thread.THREAD_ID = requesting_lock.THREAD_ID "
                    + "LEFT JOIN performance_schema.threads blocking_thread ON blocking_thread.THREAD_ID = blocking_lock.THREAD_ID "
                    + "LEFT JOIN performance_schema.events_statements_current requesting_sql ON requesting_sql.THREAD_ID = requesting_thread.THREAD_ID "
                    + "LEFT JOIN performance_schema.events_statements_current blocking_sql ON blocking_sql.THREAD_ID = blocking_thread.THREAD_ID";
        }
        return "SELECT CAST(waiting.session_id AS varchar(20)) AS waiting_session_id, "
                + "CAST(waiting.blocking_session_id AS varchar(20)) AS blocking_session_id, "
                + "COALESCE(DB_NAME(waiting.database_id), '') AS database_name, COALESCE(waiting.wait_resource, '') AS object_name, "
                + "COALESCE(waiting.wait_type, 'LOCK') AS wait_type, COALESCE(waiting.wait_time, 0) AS duration_ms, "
                + "COALESCE(waiting_text.text, '') AS waiting_query, COALESCE(blocking_text.text, '') AS blocking_query "
                + "FROM sys.dm_exec_requests waiting "
                + "LEFT JOIN sys.dm_exec_requests blocking ON blocking.session_id = waiting.blocking_session_id "
                + "LEFT JOIN sys.dm_exec_connections blocking_connection ON blocking_connection.session_id = waiting.blocking_session_id "
                + "OUTER APPLY sys.dm_exec_sql_text(waiting.sql_handle) waiting_text "
                + "OUTER APPLY sys.dm_exec_sql_text(COALESCE(blocking.sql_handle, blocking_connection.most_recent_sql_handle)) blocking_text "
                + "WHERE waiting.blocking_session_id > 0 ORDER BY waiting.wait_time DESC";
    }

    static long parseSessionId(String value) {
        try {
            long parsed = Long.parseLong(value == null ? "" : value.trim());
            if (parsed <= 0) throw new NumberFormatException();
            return parsed;
        } catch (NumberFormatException error) {
            throw new IllegalArgumentException("El identificador de sesión debe ser un entero positivo");
        }
    }

    private static String relationalType(JSONObject config) {
        String type = config.optString("dbType");
        if (!"postgres".equals(type) && !"mysql".equals(type) && !"sqlserver".equals(type)) {
            throw new IllegalArgumentException("El diagnóstico de sesiones admite PostgreSQL, MySQL/MariaDB y SQL Server");
        }
        return type;
    }

    private static BridgeArray readSessions(ResultSet rows) throws Exception {
        BridgeArray result = new BridgeArray();
        while (rows.next()) {
            result.put(new BridgeObject()
                    .put("sessionId", text(rows, "session_id"))
                    .put("user", text(rows, "user_name"))
                    .put("database", text(rows, "database_name"))
                    .put("client", text(rows, "client"))
                    .put("state", text(rows, "state"))
                    .put("command", text(rows, "command"))
                    .put("query", query(rows, "query_text"))
                    .put("queryStartedAt", text(rows, "query_started_at"))
                    .put("transactionStartedAt", text(rows, "transaction_started_at"))
                    .put("durationMs", number(rows, "duration_ms"))
                    .put("transactionDurationMs", number(rows, "transaction_duration_ms"))
                    .put("waitType", text(rows, "wait_type"))
                    .put("waitEvent", text(rows, "wait_event")));
        }
        return result;
    }

    private static BridgeArray readLocks(ResultSet rows) throws Exception {
        BridgeArray result = new BridgeArray();
        while (rows.next()) {
            result.put(new BridgeObject()
                    .put("waitingSessionId", text(rows, "waiting_session_id"))
                    .put("blockingSessionId", text(rows, "blocking_session_id"))
                    .put("database", text(rows, "database_name"))
                    .put("objectName", text(rows, "object_name"))
                    .put("waitType", text(rows, "wait_type"))
                    .put("durationMs", number(rows, "duration_ms"))
                    .put("waitingQuery", query(rows, "waiting_query"))
                    .put("blockingQuery", query(rows, "blocking_query")));
        }
        return result;
    }

    private static String text(ResultSet rows, String column) throws Exception {
        String value = rows.getString(column);
        return value == null ? "" : value;
    }

    private static final java.util.regex.Pattern MARIADB_STATEMENT_OPTIONS =
            java.util.regex.Pattern.compile("(?is)^SET STATEMENT .*? FOR\\s+");

    /**
     * MariaDB Connector/J envuelve cada sentencia con límites de tiempo y filas
     * ({@code SET STATEMENT max_statement_time=60, SQL_SELECT_LIMIT=11 FOR ...}); en
     * los diagnósticos interesa la sentencia de la persona.
     */
    static String withoutStatementOptions(String query) {
        return MARIADB_STATEMENT_OPTIONS.matcher(query).replaceFirst("");
    }

    private static String query(ResultSet rows, String column) throws Exception {
        return withoutStatementOptions(text(rows, column));
    }

    private static long number(ResultSet rows, String column) throws Exception {
        long value = rows.getLong(column);
        return rows.wasNull() ? 0 : Math.max(0, value);
    }
}
