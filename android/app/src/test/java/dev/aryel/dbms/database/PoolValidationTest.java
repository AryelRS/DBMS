package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;

import org.json.JSONObject;
import org.junit.Test;

import java.lang.reflect.Proxy;
import java.sql.Connection;
import java.sql.ResultSet;
import java.sql.Statement;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

/** El grupo valida una conexión ociosa antes de prestarla, con el validador de cada motor. */
public class PoolValidationTest {
    private static Connection connection(AtomicBoolean alive, boolean jtds) {
        ResultSet one = (ResultSet) Proxy.newProxyInstance(
                ResultSet.class.getClassLoader(), new Class<?>[]{ResultSet.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "next": return true;
                        case "getInt": return 1;
                        default: return null;
                    }
                });
        Statement statement = (Statement) Proxy.newProxyInstance(
                Statement.class.getClassLoader(), new Class<?>[]{Statement.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("executeQuery")) {
                        if (!alive.get()) throw new java.sql.SQLException("conexión cerrada", "08006");
                        return one;
                    }
                    return null;
                });
        return (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(), new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "isClosed": return false;
                        case "getAutoCommit": return true;
                        // jTDS no implementa isValid en Android.
                        case "isValid":
                            if (jtds) throw new AbstractMethodError("isValid");
                            return alive.get();
                        case "createStatement": return statement;
                        default: return null;
                    }
                });
    }

    private static int reuseAfterIdle(String type, boolean jtds, boolean aliveAfterIdle) throws Exception {
        AtomicBoolean alive = new AtomicBoolean(true);
        AtomicInteger opens = new AtomicInteger();
        DirectJdbcConnectionPool pool = new DirectJdbcConnectionPool((config, database) -> {
            opens.incrementAndGet();
            return connection(alive, jtds);
        });
        JSONObject config = new JSONObject().put("dbType", type);
        pool.borrow(config, "db").close();
        alive.set(aliveAfterIdle);
        Thread.sleep(1_100);
        pool.borrow(config, "db").close();
        return opens.get();
    }

    @Test
    public void aTerminatedIdleConnectionIsReplaced() throws Exception {
        assertEquals(2, reuseAfterIdle("postgres", false, false));
        assertEquals(1, reuseAfterIdle("postgres", false, true));
    }

    @Test
    public void sqlServerIsValidatedWithAQueryInsteadOfIsValid() throws Exception {
        assertEquals(1, reuseAfterIdle("sqlserver", true, true));
        assertEquals(2, reuseAfterIdle("sqlserver", true, false));
    }
}
