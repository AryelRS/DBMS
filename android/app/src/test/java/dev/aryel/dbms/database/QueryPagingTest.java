package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.json.JSONObject;
import org.junit.Test;

import java.lang.reflect.Proxy;
import java.sql.Connection;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.Statement;
import java.util.concurrent.atomic.AtomicInteger;

/** Paginación de la consola sobre un resultado simulado de {@code total} filas. */
public class QueryPagingTest {
    private static JSONObject page(int total, int offset, int pageSize, AtomicInteger maxRows) throws Exception {
        AtomicInteger cursor = new AtomicInteger();
        ResultSetMetaData metadata = (ResultSetMetaData) Proxy.newProxyInstance(
                ResultSetMetaData.class.getClassLoader(), new Class<?>[]{ResultSetMetaData.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "getColumnCount": return 1;
                        case "getColumnLabel": return "n";
                        default: return null;
                    }
                });
        ResultSet rows = (ResultSet) Proxy.newProxyInstance(
                ResultSet.class.getClassLoader(), new Class<?>[]{ResultSet.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "getMetaData": return metadata;
                        // El controlador respeta setMaxRows: no entrega más filas.
                        case "next": return cursor.incrementAndGet() <= Math.min(total, maxRows.get());
                        case "getObject": return cursor.get();
                        default: return null;
                    }
                });
        Statement statement = (Statement) Proxy.newProxyInstance(
                Statement.class.getClassLoader(), new Class<?>[]{Statement.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "execute": return true;
                        case "getResultSet": return rows;
                        case "setMaxRows": maxRows.set((Integer) args[0]); return null;
                        default: return null;
                    }
                });
        Connection physical = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(), new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "isClosed": return false;
                        case "getAutoCommit": return true;
                        case "createStatement": return statement;
                        default: return null;
                    }
                });
        DirectJdbcQueryRunner runner = new DirectJdbcQueryRunner(
                new DirectJdbcConnectionPool((config, database) -> physical));
        return runner.execute(new JSONObject().put("dbType", "mysql"), "", "", "SELECT n FROM t", "",
                offset, pageSize, true, null);
    }

    @Test
    public void pagesContinuePastTheOldFiveHundredRowLimit() throws Exception {
        AtomicInteger maxRows = new AtomicInteger();
        JSONObject result = page(2503, 550, 50, maxRows);
        assertEquals(50, result.getJSONArray("rows").length());
        assertEquals(551, result.getJSONArray("rows").getJSONArray(0).getInt(0));
        assertTrue(result.getBoolean("has_more"));
        assertFalse(result.getBoolean("limit_reached"));
        assertEquals(601, maxRows.get());

        JSONObject last = page(2503, 2500, 50, maxRows);
        assertEquals(3, last.getJSONArray("rows").length());
        assertFalse(last.getBoolean("has_more"));
        assertFalse(last.getBoolean("truncated"));
    }

    @Test
    public void theNavigableLimitPointsToTheFullExport() throws Exception {
        AtomicInteger maxRows = new AtomicInteger();
        int offset = DirectJdbcQueryRunner.MAX_OFFSET - 50;
        JSONObject result = page(50_000, offset, 50, maxRows);
        assertEquals(50, result.getJSONArray("rows").length());
        assertFalse(result.getBoolean("has_more"));
        assertTrue(result.getBoolean("limit_reached"));
        assertTrue(result.getBoolean("truncated"));
        assertEquals(DirectJdbcQueryRunner.MAX_OFFSET + 1, maxRows.get());

        JSONObject clamped = page(50_000, 999_999, 50, maxRows);
        assertEquals(DirectJdbcQueryRunner.MAX_OFFSET, clamped.getInt("offset"));
        assertEquals(0, clamped.getJSONArray("rows").length());
    }
}
