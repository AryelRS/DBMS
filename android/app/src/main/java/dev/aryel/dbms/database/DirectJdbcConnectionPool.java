/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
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

/** Mantiene un grupo pequeño de conexiones JDBC de solo lectura para explorar metadatos. */
final class DirectJdbcConnectionPool {
    private static final int MAX_IDLE_PER_TARGET = 2;
    private static final long IDLE_TIMEOUT_NANOS = 60_000_000_000L;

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
        Connection connection = take(key);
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

    private synchronized Connection take(String key) {
        long now = System.nanoTime();
        pruneExpired(now);
        ArrayDeque<IdleConnection> connections = idle.get(key);
        while (connections != null && !connections.isEmpty()) {
            Connection connection = connections.removeFirst().connection;
            try {
                if (!connection.isClosed()) return connection;
            } catch (SQLException ignored) {
                closeQuietly(connection);
            }
        }
        if (connections != null && connections.isEmpty()) idle.remove(key);
        return null;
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
            connection.setReadOnly(false);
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
