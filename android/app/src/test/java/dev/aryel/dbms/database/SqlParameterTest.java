package dev.aryel.dbms.database;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import java.lang.reflect.Proxy;
import java.sql.PreparedStatement;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import static org.junit.Assert.*;

public class SqlParameterTest {
    @Test public void bindsValuesWithoutExecutingOrInterpolatingSql() throws Exception {
        List<Object> bound = new ArrayList<>();
        PreparedStatement statement = (PreparedStatement) Proxy.newProxyInstance(
            PreparedStatement.class.getClassLoader(), new Class[]{PreparedStatement.class},
            (proxy, method, args) -> {
                assertEquals("setObject", method.getName());
                assertEquals(bound.size() + 1, args[0]);
                bound.add(args[1]);
                return null;
            });
        String hostile = "'; DROP TABLE prueba; --";
        DirectJdbcQueryRunner.bindParameters(statement,
            new JSONArray().put(hostile).put(42).put(true).put(JSONObject.NULL));
        assertEquals(Arrays.asList(hostile, 42, true, null), bound);
    }
    @Test public void rejectsStructuredValues() {
        assertThrows(IllegalArgumentException.class, () ->
            DirectJdbcQueryRunner.bindParameters(null, new JSONArray().put(new JSONObject())));
    }
}
