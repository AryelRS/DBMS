/* Adaptado para DBMS Flutter el 25-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

public class ScriptRunnerTest {

    // ---- Lógica pura, sin base de datos ----

    @Test
    public void parseStatementsTrimsAndRejectsEmptyEntries() {
        BridgeArray statements = new BridgeArray();
        statements.put("  SELECT 1  ");
        statements.put("SELECT 2");
        List<String> result = DirectJdbcScriptRunner.parseStatements(statements);
        assertEquals(Arrays.asList("SELECT 1", "SELECT 2"), result);
    }

    @Test
    public void parseStatementsRejectsEmptyList() {
        assertThrows(IllegalArgumentException.class, () -> DirectJdbcScriptRunner.parseStatements(new BridgeArray()));
        assertThrows(IllegalArgumentException.class, () -> DirectJdbcScriptRunner.parseStatements(null));
    }

    @Test
    public void parseStatementsRejectsBlankStatementAfterTrim() {
        BridgeArray statements = new BridgeArray();
        statements.put("SELECT 1");
        statements.put("   ");
        IllegalArgumentException error = assertThrows(
                IllegalArgumentException.class, () -> DirectJdbcScriptRunner.parseStatements(statements));
        assertTrue(error.getMessage().contains("2"));
    }

    @Test
    public void parseStatementsRejectsMoreThan500Statements() {
        BridgeArray statements = new BridgeArray();
        for (int i = 0; i < 501; i++) statements.put("SELECT " + i);
        assertThrows(IllegalArgumentException.class, () -> DirectJdbcScriptRunner.parseStatements(statements));
    }

    @Test
    public void parseStatementsRejectsScriptsOver2Mib() {
        BridgeArray statements = new BridgeArray();
        String big = repeat("a", 600_000);
        for (int i = 0; i < 4; i++) statements.put(big);
        assertThrows(IllegalArgumentException.class, () -> DirectJdbcScriptRunner.parseStatements(statements));
    }

    @Test
    public void clampPageSizeStaysWithinOneAnd500() {
        assertEquals(1, DirectJdbcScriptRunner.clampPageSize(0));
        assertEquals(1, DirectJdbcScriptRunner.clampPageSize(-5));
        assertEquals(500, DirectJdbcScriptRunner.clampPageSize(10_000));
        assertEquals(100, DirectJdbcScriptRunner.clampPageSize(100));
    }

    @Test
    public void assertScriptAllowedRejectsTransactionWithReadOnlyMode() {
        IllegalArgumentException error = assertThrows(
                IllegalArgumentException.class,
                () -> DirectJdbcScriptRunner.assertScriptAllowed(
                        false, false, "Desarrollo", true, true,
                        Arrays.asList("SELECT 1"), true, ""));
        assertTrue(error.getMessage().contains("solo lectura"));
    }

    @Test
    public void assertScriptAllowedBlocksWriteStatementsInReadOnlyMode() {
        assertThrows(
                IllegalArgumentException.class,
                () -> DirectJdbcScriptRunner.assertScriptAllowed(
                        false, false, "Desarrollo", true, false,
                        Arrays.asList("SELECT 1", "DELETE FROM users"), true, ""));
        // Todas de solo lectura: sí se permite.
        DirectJdbcScriptRunner.assertScriptAllowed(
                false, false, "Desarrollo", true, false,
                Arrays.asList("SELECT 1", "SELECT 2"), false, "");
    }

    @Test
    public void assertScriptAllowedRequiresConfirmationAndWritableConnectionForWrites() {
        assertThrows(
                IllegalArgumentException.class,
                () -> DirectJdbcScriptRunner.assertScriptAllowed(
                        true, false, "Solo lectura", false, false,
                        Arrays.asList("DELETE FROM users"), true, ""));
        assertThrows(
                IllegalArgumentException.class,
                () -> DirectJdbcScriptRunner.assertScriptAllowed(
                        false, false, "Desarrollo", false, false,
                        Arrays.asList("DELETE FROM users"), false, ""));
        assertThrows(
                IllegalArgumentException.class,
                () -> DirectJdbcScriptRunner.assertScriptAllowed(
                        false, true, "Producción principal", false, false,
                        Arrays.asList("DELETE FROM users"), true, "Producción"));
        DirectJdbcScriptRunner.assertScriptAllowed(
                false, true, "Producción principal", false, true,
                Arrays.asList("DELETE FROM users"), true, "Producción principal");
    }

    // ---- Iteración de resultados y transacciones con Connection/Statement/ResultSet de prueba ----

    @Test
    public void runsStatementsInOrderAndSumsAffectedRowsAcrossExtraResults() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(
                Arrays.asList("id", "name"),
                Arrays.asList(Arrays.asList(1, "a"), Arrays.asList(2, "b")));
        // Sentencia con un ResultSet, un recuento de actualización adicional, y otro ResultSet extra.
        FakeStatement multiResult = FakeStatement.results(resultSet, 4, resultSet);
        FakeStatement plainUpdate = FakeStatement.updateOnly(7);
        FakeConnection connection = new FakeConnection(Arrays.asList(multiResult, plainUpdate));

        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        JSONObject config = new JSONObject().put("dbType", "postgres");
        BridgeObject response = runner.runOnConnection(
                connection.proxy(), config, "", Arrays.asList("SELECT * FROM t", "UPDATE t SET x=1"),
                "", true, false, true, 100);

        assertEquals(2, response.getInt("executed"));
        assertEquals(-1, response.getInt("failedIndex"));
        assertFalse(response.getBoolean("cancelled"));
        JSONArray results = response.getJSONArray("results");
        assertEquals(2, results.length());

        JSONObject first = results.getJSONObject(0);
        assertEquals(0, first.getInt("index"));
        assertTrue(first.isNull("error"));
        assertEquals(2, first.getJSONArray("columns").length());
        assertEquals(2, first.getJSONArray("rows").length());
        assertEquals(4, first.getLong("affected_rows"));
        assertEquals(1, first.getInt("extra_results"));

        JSONObject second = results.getJSONObject(1);
        assertEquals(1, second.getInt("index"));
        assertTrue(second.isNull("error"));
        assertEquals(7, second.getLong("affected_rows"));
        assertEquals(0, second.getJSONArray("columns").length());
    }

    @Test
    public void recordsPerStatementErrorAndStopsOnErrorByDefault() throws Exception {
        FakeStatement ok = FakeStatement.updateOnly(1);
        FakeStatement failing = FakeStatement.throwsOnExecute(new SQLException("sintaxis inválida"));
        FakeStatement neverReached = FakeStatement.updateOnly(1);
        FakeConnection connection = new FakeConnection(Arrays.asList(ok, failing, neverReached));

        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        JSONObject config = new JSONObject().put("dbType", "postgres");
        BridgeObject response = runner.runOnConnection(
                connection.proxy(), config, "", Arrays.asList("A", "B", "C"),
                "", true, false, true, 100);

        assertEquals(2, response.getInt("executed"));
        assertEquals(1, response.getInt("failedIndex"));
        JSONArray results = response.getJSONArray("results");
        assertEquals(2, results.length());
        assertFalse(results.getJSONObject(1).isNull("error"));
    }

    @Test
    public void continuesAfterErrorWhenStopOnErrorIsFalse() throws Exception {
        FakeStatement ok = FakeStatement.updateOnly(1);
        FakeStatement failing = FakeStatement.throwsOnExecute(new SQLException("sintaxis inválida"));
        FakeStatement after = FakeStatement.updateOnly(2);
        FakeConnection connection = new FakeConnection(Arrays.asList(ok, failing, after));

        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        JSONObject config = new JSONObject().put("dbType", "postgres");
        BridgeObject response = runner.runOnConnection(
                connection.proxy(), config, "", Arrays.asList("A", "B", "C"),
                "", true, false, false, 100);

        assertEquals(3, response.getInt("executed"));
        assertEquals(1, response.getInt("failedIndex"));
    }

    @Test
    public void transactionCommitsWhenAllStatementsSucceed() throws Exception {
        FakeStatement first = FakeStatement.updateOnly(1);
        FakeStatement second = FakeStatement.updateOnly(1);
        FakeConnection connection = new FakeConnection(Arrays.asList(first, second));

        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        JSONObject config = new JSONObject().put("dbType", "postgres");
        BridgeObject response = runner.runOnConnection(
                connection.proxy(), config, "", Arrays.asList("A", "B"),
                "", false, true, true, 100);

        assertTrue(response.getBoolean("committed"));
        assertFalse(response.getBoolean("rolledBack"));
        assertFalse(connection.autoCommit);
        assertEquals(1, connection.commitCount);
        assertEquals(0, connection.rollbackCount);
    }

    @Test
    public void transactionRollsBackOnFirstErrorAndStopsExecuting() throws Exception {
        FakeStatement ok = FakeStatement.updateOnly(1);
        FakeStatement failing = FakeStatement.throwsOnExecute(new SQLException("violación de restricción"));
        FakeStatement neverReached = FakeStatement.updateOnly(1);
        FakeConnection connection = new FakeConnection(Arrays.asList(ok, failing, neverReached));

        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        JSONObject config = new JSONObject().put("dbType", "postgres");
        // stopOnError=false a propósito: la transacción debe forzar la parada igualmente.
        BridgeObject response = runner.runOnConnection(
                connection.proxy(), config, "", Arrays.asList("A", "B", "C"),
                "", false, true, false, 100);

        assertEquals(2, response.getInt("executed"));
        assertFalse(response.getBoolean("committed"));
        assertTrue(response.getBoolean("rolledBack"));
        assertEquals(1, connection.rollbackCount);
        assertEquals(0, connection.commitCount);
    }

    @Test
    public void globalRowLimitStopsSavingRowsButKeepsExecutingStatements() throws Exception {
        FakeResultSet bigResult = FakeResultSet.of(
                Arrays.asList("n"),
                rowsOfSingleColumn(3));
        FakeStatement firstStatement = FakeStatement.results(bigResult);
        FakeResultSet secondResult = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(3));
        FakeStatement secondStatement = FakeStatement.results(secondResult);
        FakeConnection connection = new FakeConnection(Arrays.asList(firstStatement, secondStatement));

        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        JSONObject config = new JSONObject().put("dbType", "postgres");
        // Con pageSize alto, el límite global (fijado a 5 en esta prueba) corta antes.
        BridgeObject response = runner.runOnConnection(
                connection.proxy(), config, "", Arrays.asList("SELECT * FROM a", "SELECT * FROM b"),
                "", true, false, true, 100, 5);

        assertTrue(response.getBoolean("rowLimitReached"));
        JSONArray results = response.getJSONArray("results");
        JSONObject first = results.getJSONObject(0);
        JSONObject second = results.getJSONObject(1);
        assertEquals(3, first.getJSONArray("rows").length());
        assertFalse(first.getBoolean("has_more"));
        assertEquals(2, second.getJSONArray("rows").length());
        assertTrue(second.getBoolean("has_more"));
    }

    @Test
    public void cancelStopsFurtherStatementsAndRollsBackTransaction() throws Exception {
        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        FakeStatement first = FakeStatement.updateOnly(1);
        // La segunda sentencia, al ejecutarse, cancela el script desde "otro hilo".
        FakeStatement second = FakeStatement.updateOnlyWithSideEffect(1, s -> runner.cancel("script-1"));
        FakeStatement neverReached = FakeStatement.updateOnly(1);
        FakeConnection connection = new FakeConnection(Arrays.asList(first, second, neverReached));

        JSONObject config = new JSONObject().put("dbType", "postgres");
        BridgeObject response = runner.runOnConnection(
                connection.proxy(), config, "", Arrays.asList("A", "B", "C"),
                "script-1", false, true, false, 100);

        assertTrue(response.getBoolean("cancelled"));
        assertEquals(2, response.getInt("executed"));
        assertTrue(response.getBoolean("rolledBack"));
        assertEquals(1, connection.rollbackCount);
    }

    @Test
    public void cancelOnUnknownExecutionIdReturnsFalse() {
        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        assertFalse(runner.cancel("no-existe"));
        assertFalse(runner.cancel(""));
        assertFalse(runner.cancel(null));
    }

    @Test
    public void postgresWithSchemaSetsSearchPathThroughParameterizedStatement() throws Exception {
        FakeStatement statement = FakeStatement.updateOnly(0);
        FakeConnection connection = new FakeConnection(Arrays.asList(statement));

        DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
        JSONObject config = new JSONObject().put("dbType", "postgres");
        runner.runOnConnection(
                connection.proxy(), config, "ventas", Arrays.asList("SELECT 1"),
                "", true, false, true, 100);

        assertEquals(1, connection.preparedStatements.size());
        FakePreparedStatement prepared = connection.preparedStatements.get(0);
        assertTrue(prepared.sql.contains("set_config"));
        assertTrue(prepared.sql.contains("quote_ident"));
        assertEquals("ventas", prepared.boundParameters.get(1));
    }

    @Test
    public void mysqlAndSqlServerNeverReceiveASchemaStatement() throws Exception {
        for (String type : new String[]{"mysql", "sqlserver"}) {
            FakeStatement statement = FakeStatement.updateOnly(0);
            FakeConnection connection = new FakeConnection(Arrays.asList(statement));
            DirectJdbcScriptRunner runner = new DirectJdbcScriptRunner();
            JSONObject config = new JSONObject().put("dbType", type);
            runner.runOnConnection(
                    connection.proxy(), config, "ventas", Arrays.asList("SELECT 1"),
                    "", true, false, true, 100);
            assertTrue(connection.preparedStatements.isEmpty());
        }
    }

    private static List<List<Object>> rowsOfSingleColumn(int count) {
        List<List<Object>> rows = new ArrayList<>();
        for (int i = 0; i < count; i++) rows.add(Arrays.asList((Object) i));
        return rows;
    }

    private static String repeat(String text, int times) {
        StringBuilder builder = new StringBuilder(text.length() * times);
        for (int i = 0; i < times; i++) builder.append(text);
        return builder.toString();
    }

    // ---- Dobles de prueba mínimos basados en Proxy, siguiendo el estilo de DatabaseBridgeTest ----

    /** Cola de pasos (ResultSet o recuento de actualización) que reproduce execute()/getMoreResults(). */
    private static final class FakeStatement {
        private final List<Object> steps; // FakeResultSet o Integer (recuento de actualización)
        private int position = -1;
        private java.util.function.Consumer<FakeStatement> onExecuteSideEffect;
        private SQLException throwOnExecute;
        boolean cancelled;
        boolean closed;

        private FakeStatement(List<Object> steps) {
            this.steps = steps;
        }

        static FakeStatement results(Object... steps) {
            return new FakeStatement(new ArrayList<>(Arrays.asList(steps)));
        }

        static FakeStatement updateOnly(int updateCount) {
            return new FakeStatement(new ArrayList<>(Arrays.asList((Object) updateCount)));
        }

        static FakeStatement updateOnlyWithSideEffect(int updateCount, java.util.function.Consumer<FakeStatement> effect) {
            FakeStatement statement = updateOnly(updateCount);
            statement.onExecuteSideEffect = effect;
            return statement;
        }

        static FakeStatement throwsOnExecute(SQLException error) {
            FakeStatement statement = new FakeStatement(new ArrayList<>());
            statement.throwOnExecute = error;
            return statement;
        }

        boolean currentIsResultSet() {
            return position >= 0 && position < steps.size() && steps.get(position) instanceof FakeResultSet;
        }

        Statement asProxy() {
            InvocationHandler handler = (proxy, method, args) -> {
                switch (method.getName()) {
                    case "setQueryTimeout":
                    case "setMaxRows":
                    case "close":
                        if (method.getName().equals("close")) closed = true;
                        return null;
                    case "cancel":
                        cancelled = true;
                        return null;
                    case "execute":
                        if (throwOnExecute != null) throw throwOnExecute;
                        if (onExecuteSideEffect != null) onExecuteSideEffect.accept(this);
                        position = 0;
                        return currentIsResultSet();
                    case "getResultSet":
                        return ((FakeResultSet) steps.get(position)).asProxy();
                    case "getUpdateCount":
                        if (position < 0 || position >= steps.size()) return -1;
                        Object step = steps.get(position);
                        return step instanceof Integer ? (Integer) step : -1;
                    case "getMoreResults":
                        position++;
                        return currentIsResultSet();
                    default:
                        return null;
                }
            };
            return (Statement) Proxy.newProxyInstance(
                    Statement.class.getClassLoader(), new Class<?>[]{Statement.class}, handler);
        }
    }

    private static final class FakeResultSet {
        final List<String> columns;
        final List<List<Object>> rows;
        int cursor = -1;

        private FakeResultSet(List<String> columns, List<List<Object>> rows) {
            this.columns = columns;
            this.rows = rows;
        }

        static FakeResultSet of(List<String> columns, List<List<Object>> rows) {
            return new FakeResultSet(columns, rows);
        }

        ResultSet asProxy() {
            InvocationHandler handler = (proxy, method, args) -> {
                switch (method.getName()) {
                    case "getMetaData":
                        return metadataProxy();
                    case "next":
                        cursor++;
                        return cursor < rows.size();
                    case "getObject":
                        int column = (Integer) args[0] - 1;
                        return rows.get(cursor).get(column);
                    case "close":
                        return null;
                    default:
                        return null;
                }
            };
            return (ResultSet) Proxy.newProxyInstance(
                    ResultSet.class.getClassLoader(), new Class<?>[]{ResultSet.class}, handler);
        }

        private ResultSetMetaData metadataProxy() {
            InvocationHandler handler = (proxy, method, args) -> {
                switch (method.getName()) {
                    case "getColumnCount": return columns.size();
                    case "getColumnLabel": return columns.get((Integer) args[0] - 1);
                    default: return null;
                }
            };
            return (ResultSetMetaData) Proxy.newProxyInstance(
                    ResultSetMetaData.class.getClassLoader(), new Class<?>[]{ResultSetMetaData.class}, handler);
        }
    }

    private static final class FakePreparedStatement {
        final String sql;
        final Map<Integer, Object> boundParameters = new LinkedHashMap<>();

        FakePreparedStatement(String sql) {
            this.sql = sql;
        }

        PreparedStatement asProxy() {
            InvocationHandler handler = (proxy, method, args) -> {
                switch (method.getName()) {
                    case "setString":
                        boundParameters.put((Integer) args[0], args[1]);
                        return null;
                    case "execute":
                        return true;
                    case "close":
                        return null;
                    default:
                        return null;
                }
            };
            return (PreparedStatement) Proxy.newProxyInstance(
                    PreparedStatement.class.getClassLoader(), new Class<?>[]{PreparedStatement.class}, handler);
        }
    }

    private static final class FakeConnection implements InvocationHandler {
        private final List<FakeStatement> statements;
        private final AtomicInteger nextStatement = new AtomicInteger(0);
        final List<FakePreparedStatement> preparedStatements = new ArrayList<>();
        boolean autoCommit = true;
        boolean readOnly;
        int commitCount;
        int rollbackCount;

        FakeConnection(List<FakeStatement> statements) {
            this.statements = statements;
        }

        Connection proxy() {
            return (Connection) Proxy.newProxyInstance(
                    Connection.class.getClassLoader(), new Class<?>[]{Connection.class}, this);
        }

        @Override
        public Object invoke(Object proxy, Method method, Object[] args) throws Throwable {
            switch (method.getName()) {
                case "setReadOnly":
                    readOnly = (Boolean) args[0];
                    return null;
                case "setAutoCommit":
                    autoCommit = (Boolean) args[0];
                    return null;
                case "createStatement":
                    return statements.get(nextStatement.getAndIncrement()).asProxy();
                case "prepareStatement":
                    FakePreparedStatement prepared = new FakePreparedStatement((String) args[0]);
                    preparedStatements.add(prepared);
                    return prepared.asProxy();
                case "commit":
                    commitCount++;
                    return null;
                case "rollback":
                    rollbackCount++;
                    return null;
                case "close":
                    return null;
                default:
                    return null;
            }
        }
    }
}
