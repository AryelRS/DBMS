/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español, ajustes de seguridad/compatibilidad y validación
 * de conexiones ociosas antes de prestarlas.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import org.json.JSONObject;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.sql.Connection;
import java.sql.SQLException;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;

/** Mantiene un grupo pequeño de conexiones JDBC de solo lectura para metadatos y consultas de lectura. */
final class DirectJdbcConnectionPool {
    private static final int MAX_IDLE_PER_TARGET = 2;
    private static final long IDLE_TIMEOUT_NANOS = 60_000_000_000L;
    /** Una conexión ociosa más de este tiempo se valida antes de prestarla. */
    private static final long VALIDATE_AFTER_NANOS = 1_000_000_000L;
    private static final int VALIDATION_TIMEOUT_SECONDS = 2;

    interface ConnectionOpener {
        Connection open(JSONObject config, String database) throws Exception;
    }

    private static final class IdleConnection {
        final Connection connection;
        final long returnedAt;

        IdleConnection(Connection connection, long returnedAt) {
            this.connection = connection;
            this.returnedAt = returnedAt;
        }
    }

    private final ConnectionOpener opener;
    private final Map<String, ArrayDeque<IdleConnection>> idle = new HashMap<>();
    private boolean closed;

    DirectJdbcConnectionPool() {
        this(DirectJdbcConnectionFactory::open);
    }

    DirectJdbcConnectionPool(ConnectionOpener opener) {
        this.opener = opener;
    }

    Connection borrow(JSONObject config, String requestedDatabase) throws Exception {
        String database = requestedDatabase == null ? "" : requestedDatabase;
        return borrow(key(config, database), config, database);
    }

    Connection borrowForTesting(String key) throws Exception {
        return borrow(key, null, "");
    }

    private Connection borrow(String key, JSONObject config, String database) throws Exception {
        Connection connection = take(key, config == null ? "" : config.optString("dbType"));
        if (connection == null) connection = opener.open(config, database);
        BorrowedConnectionHandler handler = new BorrowedConnectionHandler(key, connection);
        return (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(),
                new Class<?>[]{Connection.class},
                handler);
    }

    /**
     * Marca una conexión prestada para cerrarse en vez de devolverse al grupo al
     * llamar a {@code close()}. Útil cuando quien la usó dejó estado de sesión
     * (por ejemplo {@code search_path}) que no pudo restaurar de forma segura.
     * No hace nada si la conexión no proviene de este grupo.
     */
    static void discard(Connection borrowedConnection) {
        if (borrowedConnection == null) return;
        java.lang.reflect.InvocationHandler handler;
        try {
            handler = Proxy.getInvocationHandler(borrowedConnection);
        } catch (IllegalArgumentException notAProxy) {
            return;
        }
        if (handler instanceof BorrowedConnectionHandler) ((BorrowedConnectionHandler) handler).discard();
    }

    private final class BorrowedConnectionHandler implements java.lang.reflect.InvocationHandler {
        private final String key;
        private final Connection physical;
        private boolean released;
        private boolean reusable = true;

        BorrowedConnectionHandler(String key, Connection physical) {
            this.key = key;
            this.physical = physical;
        }

        void discard() { reusable = false; }

        @Override
        public Object invoke(Object proxy, java.lang.reflect.Method method, Object[] args) throws Throwable {
            String name = method.getName();
            if ("close".equals(name)) {
                if (!released) {
                    released = true;
                    if (reusable) release(key, physical);
                    else closeQuietly(physical);
                }
                return null;
            }
            if ("isClosed".equals(name) && released) return true;
            if (released) throw new SQLException("La conexión se devolvió al grupo de conexiones");
            try {
                return method.invoke(physical, args);
            } catch (InvocationTargetException error) {
                Throwable cause = error.getCause();
                if (cause instanceof SQLException) {
                    String state = ((SQLException) cause).getSQLState();
                    if (state != null && state.startsWith("08")) reusable = false;
                }
                throw cause;
            }
        }
    }

    synchronized void closeAll() {
        closed = true;
        for (ArrayDeque<IdleConnection> connections : idle.values()) {
            for (IdleConnection item : connections) closeQuietly(item.connection);
        }
        idle.clear();
    }

    private Connection take(String key, String type) {
        IdleConnection candidate;
        while ((candidate = takeIdle(key)) != null) {
            // El servidor puede haber cerrado la sesión mientras esperaba (terminada
            // desde diagnósticos, reinicio o wait_timeout): se comprueba fuera del
            // bloqueo para no detener otros préstamos durante la ida y vuelta.
            if (System.nanoTime() - candidate.returnedAt <= VALIDATE_AFTER_NANOS
                    || isValid(candidate.connection, type)) {
                return candidate.connection;
            }
            closeQuietly(candidate.connection);
        }
        return null;
    }

    private synchronized IdleConnection takeIdle(String key) {
        pruneExpired(System.nanoTime());
        ArrayDeque<IdleConnection> connections = idle.get(key);
        while (connections != null && !connections.isEmpty()) {
            IdleConnection item = connections.removeFirst();
            try {
                if (!item.connection.isClosed()) return item;
            } catch (SQLException ignored) {
                // Se descarta abajo.
            }
            closeQuietly(item.connection);
        }
        if (connections != null) idle.remove(key);
        return null;
    }

    /** jTDS (SQL Server) no implementa {@code isValid}: el validador por motor consulta {@code SELECT 1}. */
    private static boolean isValid(Connection connection, String type) {
        try {
            return DirectJdbcConnectionFactory.isValid(connection, type, VALIDATION_TIMEOUT_SECONDS);
        } catch (Exception | LinkageError error) {
            return false;
        }
    }

    private synchronized void release(String key, Connection connection) {
        if (closed) {
            closeQuietly(connection);
            return;
        }
        try {
            if (connection.isClosed()) return;
            if (!connection.getAutoCommit()) {
                connection.rollback();
                connection.setAutoCommit(true);
            }
            // El grupo solo sirve lecturas (metadatos y consultas de solo lectura): se
            // conserva el modo de solo lectura para no repetir un SET SESSION en cada préstamo.
            connection.clearWarnings();
        } catch (Throwable error) {
            closeQuietly(connection);
            return;
        }
        ArrayDeque<IdleConnection> connections = idle.computeIfAbsent(key, ignored -> new ArrayDeque<>());
        if (connections.size() >= MAX_IDLE_PER_TARGET) {
            closeQuietly(connection);
            return;
        }
        connections.addFirst(new IdleConnection(connection, System.nanoTime()));
    }

    private void pruneExpired(long now) {
        Iterator<Map.Entry<String, ArrayDeque<IdleConnection>>> pools = idle.entrySet().iterator();
        while (pools.hasNext()) {
            ArrayDeque<IdleConnection> connections = pools.next().getValue();
            Iterator<IdleConnection> entries = connections.iterator();
            while (entries.hasNext()) {
                IdleConnection item = entries.next();
                if (now - item.returnedAt <= IDLE_TIMEOUT_NANOS) continue;
                entries.remove();
                closeQuietly(item.connection);
            }
            if (connections.isEmpty()) pools.remove();
        }
    }

    private static String key(JSONObject config, String database) {
        String value = config.toString() + '\n' + database;
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                    .digest(value.getBytes(StandardCharsets.UTF_8));
            StringBuilder result = new StringBuilder(digest.length * 2);
            for (byte item : digest) result.append(String.format("%02x", item & 0xff));
            return result.toString();
        } catch (Exception ignored) {
            return Integer.toHexString(value.hashCode());
        }
    }

    private static void closeQuietly(Connection connection) {
        try {
            connection.close();
        } catch (Throwable ignored) {}
    }
}
