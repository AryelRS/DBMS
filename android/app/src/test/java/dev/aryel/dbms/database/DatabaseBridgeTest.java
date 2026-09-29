/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.lang.reflect.Proxy;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.SQLException;
import java.sql.Statement;
import java.sql.Types;
import java.util.Arrays;
import java.util.List;
import java.util.Properties;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

import com.jcraft.jsch.JSch;
import com.jcraft.jsch.KeyPair;

import org.json.JSONObject;
import org.junit.Test;

public class DatabaseBridgeTest {
    @Test
    public void validatesReusableSshPasswordProfiles() {
        DirectSshProfileStore.validateFields(
                "Salto de desarrollo", "bastion.example.com", 22, "deploy",
                "password", "secret", "");
    }

    @Test
    public void rejectsReusableSshProfilesWithoutRequiredCredential() {
        IllegalArgumentException error = assertThrows(
                IllegalArgumentException.class,
                () -> DirectSshProfileStore.validateFields(
                        "Salto de producción", "bastion.example.com", 22, "deploy",
                        "private-key", "", ""));
        assertTrue(error.getMessage().contains("clave privada"));
    }

    @Test
    public void inspectsSshPrivateKeyWithoutReturningItsContent() throws Exception {
        KeyPair pair = KeyPair.genKeyPair(new JSch(), KeyPair.RSA, 1024);
        ByteArrayOutputStream privateKey = new ByteArrayOutputStream();
        pair.writePrivateKey(privateKey);
        DirectSshKeyStore.KeyMetadata metadata = DirectSshKeyStore.inspect(
                privateKey.toString(StandardCharsets.UTF_8.name()), "");
        pair.dispose();

        assertEquals("ssh-rsa", metadata.keyType);
        assertTrue(metadata.fingerprint.startsWith("SHA256:"));
    }

    @Test
    public void acceptsSingleReadOnlyStatements() {
        assertTrue(DatabaseBridge.isReadOnlySql("SELECT * FROM users"));
        assertTrue(DatabaseBridge.isReadOnlySql("-- comment\nWITH x AS (SELECT 1) SELECT * FROM x;"));
        assertTrue(DatabaseBridge.isReadOnlySql("EXPLAIN SELECT * FROM users"));
    }

    @Test
    public void blocksWritesAndStatementStacking() {
        assertFalse(DatabaseBridge.isReadOnlySql("UPDATE users SET admin = true"));
        assertFalse(DatabaseBridge.isReadOnlySql("SELECT 1; DELETE FROM users"));
        assertFalse(DatabaseBridge.isReadOnlySql("WITH x AS (DELETE FROM users RETURNING *) SELECT * FROM x"));
        assertFalse(DatabaseBridge.isReadOnlySql("/* hidden */ DROP TABLE users"));
        // SELECT ... INTO crea una tabla o escribe un archivo en el servidor.
        assertFalse(DatabaseBridge.isReadOnlySql("SELECT * INTO copia FROM users"));
        assertFalse(DatabaseBridge.isReadOnlySql("SELECT * FROM users INTO OUTFILE '/tmp/x'"));
    }

    @Test
    public void sqlServerLimitsRowsOnlyForReads() {
        assertTrue(DirectSqlSafety.canLimitRows("sqlserver", "SELECT * FROM users"));
        assertFalse(DirectSqlSafety.canLimitRows("sqlserver", "INSERT INTO t SELECT * FROM users"));
        assertFalse(DirectSqlSafety.canLimitRows("sqlserver", "UPDATE users SET n = 1"));
        assertFalse(DirectSqlSafety.canLimitRows("sqlserver", "SELECT * INTO copia FROM users"));
        assertTrue(DirectSqlSafety.canLimitRows("postgres", "UPDATE users SET n = 1"));
        assertTrue(DirectSqlSafety.canLimitRows("mysql", "DELETE FROM users"));
    }

    @Test
    public void advancedSqlAlwaysRequiresWritableConnectionAndExplicitConfirmation() {
        // Una función con efectos secundarios en un SELECT no se detecta; su
        // clasificación no omite las confirmaciones exigidas por el modo avanzado.
        // SELECT ... INTO sí se clasifica como escritura.
        assertTrue(DatabaseBridge.isReadOnlySql("SELECT nextval('order_seq')"));
        assertFalse(DatabaseBridge.isReadOnlySql("SELECT * INTO users_backup FROM users"));
        assertThrows(
                IllegalArgumentException.class,
                () -> DatabaseBridge.assertQueryAllowed(false, false, "Desarrollo", false, true, false, ""));
        assertThrows(
                IllegalArgumentException.class,
                () -> DatabaseBridge.assertQueryAllowed(true, false, "Solo lectura", false, true, true, ""));

        DatabaseBridge.assertQueryAllowed(false, false, "Desarrollo", false, true, true, "");
    }

    @Test
    public void advancedSqlRequiresExactProductionConnectionNameEvenForSelect() {
        assertThrows(
                IllegalArgumentException.class,
                () -> DatabaseBridge.assertQueryAllowed(false, true, "Producción principal", false, true, true, ""));
        assertThrows(
                IllegalArgumentException.class,
                () -> DatabaseBridge.assertQueryAllowed(false, true, "Producción principal", false, true, true, "Producción"));
        DatabaseBridge.assertQueryAllowed(false, true, "Producción principal", false, true, true, "Producción principal");
    }

    @Test
    public void encodesRedisCommandsUsingUtf8ByteLengths() throws Exception {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        Object reply = DirectRedisConnection.command(
                new ByteArrayInputStream("+OK\r\n".getBytes(StandardCharsets.UTF_8)),
                output,
                "AUTH",
                "niñez");

        assertEquals("OK", reply);
        assertEquals(
                "*2\r\n$4\r\nAUTH\r\n$6\r\nniñez\r\n",
                output.toString(StandardCharsets.UTF_8.name()));
    }

    @Test
    public void surfacesRedisErrorReplies() {
        IOException error = assertThrows(IOException.class, () ->
                DirectRedisConnection.command(
                        new ByteArrayInputStream("-NOAUTH Authentication required\r\n".getBytes(StandardCharsets.UTF_8)),
                        new ByteArrayOutputStream(),
                        "PING"));
        assertTrue(error.getMessage().contains("NOAUTH"));
    }

    @Test
    public void parsesNestedRedisArraysUsedByScanAndCollections() throws Exception {
        Object reply = DirectRedisConnection.command(
                new ByteArrayInputStream(
                        "*2\r\n$2\r\n17\r\n*2\r\n$7\r\nniño:1\r\n$7\r\nniño:2\r\n"
                                .getBytes(StandardCharsets.UTF_8)),
                new ByteArrayOutputStream(),
                "SCAN",
                "0");

        List<?> page = (List<?>) reply;
        assertEquals("17", page.get(0));
        assertEquals(Arrays.asList("niño:1", "niño:2"), page.get(1));
    }

    @Test
    public void parsesNullRedisBulkValues() throws Exception {
        Object reply = DirectRedisConnection.command(
                new ByteArrayInputStream("$-1\r\n".getBytes(StandardCharsets.UTF_8)),
                new ByteArrayOutputStream(),
                "GET",
                "missing");

        assertEquals(null, reply);
    }

    @Test
    public void allowsMysqlEightAuthenticationWhenSslIsDisabled() {
        Properties properties = new Properties();

        DatabaseBridge.applySecurityProperties(properties, "mysql", false, "verify-full");

        assertEquals("disable", properties.getProperty("sslMode"));
        assertEquals("true", properties.getProperty("allowPublicKeyRetrieval"));
    }

    @Test
    public void keepsMysqlPublicKeyRetrievalDisabledWhenSslIsEnabled() {
        Properties properties = new Properties();

        DatabaseBridge.applySecurityProperties(properties, "mysql", true, "required");

        assertEquals("trust", properties.getProperty("sslMode"));
        assertFalse(properties.containsKey("allowPublicKeyRetrieval"));
    }

    @Test
    public void disablesSqlServerSslWhenToggleIsOff() {
        Properties properties = new Properties();

        DatabaseBridge.applySecurityProperties(properties, "sqlserver", false, "verify-full");

        assertEquals("off", properties.getProperty("ssl"));
    }

    @Test
    public void requiresSqlServerEncryptionWithoutCertificateValidation() {
        Properties properties = new Properties();

        DatabaseBridge.applySecurityProperties(properties, "sqlserver", true, "required");

        assertEquals("require", properties.getProperty("ssl"));
    }

    @Test
    public void authenticatesSqlServerCertificateWhenRequested() {
        Properties properties = new Properties();

        DatabaseBridge.applySecurityProperties(properties, "sqlserver", true, "verify-full");

        assertEquals("authenticate", properties.getProperty("ssl"));
    }

    @Test
    public void validatesJtdsSqlServerConnectionsWithAQuery() throws Exception {
        AtomicBoolean isValidCalled = new AtomicBoolean(false);
        AtomicBoolean queryCalled = new AtomicBoolean(false);
        ResultSet rows = (ResultSet) Proxy.newProxyInstance(
                ResultSet.class.getClassLoader(),
                new Class<?>[]{ResultSet.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("next")) return true;
                    if (method.getName().equals("getInt")) return 1;
                    return null;
                });
        Statement statement = (Statement) Proxy.newProxyInstance(
                Statement.class.getClassLoader(),
                new Class<?>[]{Statement.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("setQueryTimeout")) {
                        assertEquals(7, args[0]);
                        return null;
                    }
                    if (method.getName().equals("executeQuery")) {
                        assertEquals("SELECT 1", args[0]);
                        queryCalled.set(true);
                        return rows;
                    }
                    return null;
                });
        Connection connection = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(),
                new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("isValid")) {
                        isValidCalled.set(true);
                        throw new AbstractMethodError();
                    }
                    if (method.getName().equals("createStatement")) return statement;
                    return null;
                });

        assertTrue(DirectJdbcConnectionFactory.isValid(connection, "sqlserver", 7));
        assertFalse(isValidCalled.get());
        assertTrue(queryCalled.get());
    }

    @Test
    public void keepsStandardJdbcValidationForPostgres() throws Exception {
        AtomicBoolean isValidCalled = new AtomicBoolean(false);
        Connection connection = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(),
                new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("isValid")) {
                        isValidCalled.set(true);
                        assertEquals(5, args[0]);
                        return true;
                    }
                    if (method.getName().equals("createStatement")) {
                        throw new AssertionError("PostgreSQL debe usar Connection.isValid");
                    }
                    return null;
                });

        assertTrue(DirectJdbcConnectionFactory.isValid(connection, "postgres", 5));
        assertTrue(isValidCalled.get());
    }

    @Test
    public void jdbcPoolReusesConnectionsAndKeepsThemReadOnly() throws Exception {
        AtomicInteger opens = new AtomicInteger();
        AtomicInteger physicalCloses = new AtomicInteger();
        AtomicBoolean readOnly = new AtomicBoolean();
        Connection physical = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(),
                new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "isClosed": return physicalCloses.get() > 0;
                        case "getAutoCommit": return true;
                        case "setReadOnly": readOnly.set((boolean) args[0]); return null;
                        case "clearWarnings": return null;
                        case "close": physicalCloses.incrementAndGet(); return null;
                        default: return null;
                    }
                });
        DirectJdbcConnectionPool pool = new DirectJdbcConnectionPool((config, database) -> {
            opens.incrementAndGet();
            return physical;
        });
        Connection first = pool.borrowForTesting("connection-1:dbx");
        first.setReadOnly(true);
        first.close();
        // El grupo solo sirve lecturas: no repite SET SESSION ... READ WRITE al devolverla.
        assertTrue(readOnly.get());

        Connection second = pool.borrowForTesting("connection-1:dbx");
        second.close();
        assertEquals(1, opens.get());
        assertEquals(0, physicalCloses.get());

        pool.closeAll();
        assertEquals(1, physicalCloses.get());
    }

    @Test
    public void poolDiscardClosesThePhysicalConnectionInsteadOfReturningItToTheIdlePool() throws Exception {
        AtomicInteger physicalCloses = new AtomicInteger();
        Connection physical = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(),
                new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "isClosed": return physicalCloses.get() > 0;
                        case "getAutoCommit": return true;
                        case "close": physicalCloses.incrementAndGet(); return null;
                        default: return null;
                    }
                });
        AtomicInteger opens = new AtomicInteger();
        DirectJdbcConnectionPool pool = new DirectJdbcConnectionPool((config, database) -> {
            opens.incrementAndGet();
            return physical;
        });

        Connection borrowed = pool.borrowForTesting("connection-2:dbx");
        DirectJdbcConnectionPool.discard(borrowed);
        borrowed.close();
        assertEquals(1, physicalCloses.get());

        // Al no haberse devuelto al grupo, un segundo préstamo abre una conexión nueva.
        Connection second = pool.borrowForTesting("connection-2:dbx");
        second.close();
        assertEquals(2, opens.get());
    }

    @Test
    public void poolDiscardIsANoOpForAConnectionThatDoesNotComeFromThisPool() {
        Connection notPooled = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(), new Class<?>[]{Connection.class},
                (proxy, method, args) -> null);
        // No debe lanzar ni afectar a una conexión ajena al grupo.
        DirectJdbcConnectionPool.discard(notPooled);
        DirectJdbcConnectionPool.discard(null);
    }

    @Test
    public void postgresQueriesWithSchemaSetSearchPathBeforeExecutingAndResetItAfterwards() throws Exception {
        List<String> preparedSqlCalls = new java.util.ArrayList<>();
        List<Object> boundSchemas = new java.util.ArrayList<>();
        List<Object> executedSql = new java.util.ArrayList<>();
        Statement mainStatement = (Statement) Proxy.newProxyInstance(
                Statement.class.getClassLoader(), new Class<?>[]{Statement.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "execute":
                            executedSql.add(args[0]);
                            return !"RESET search_path".equals(args[0]);
                        case "getResultSet": return emptyResultSet();
                        case "getUpdateCount": return 0;
                        default: return null;
                    }
                });
        PreparedStatement preparedStatement = (PreparedStatement) Proxy.newProxyInstance(
                PreparedStatement.class.getClassLoader(), new Class<?>[]{PreparedStatement.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "setString": boundSchemas.add(args[1]); return null;
                        case "execute": return true;
                        default: return null;
                    }
                });
        Connection physical = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(), new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "isClosed": return false;
                        case "getAutoCommit": return true;
                        case "createStatement": return mainStatement;
                        case "prepareStatement": preparedSqlCalls.add((String) args[0]); return preparedStatement;
                        default: return null;
                    }
                });
        DirectJdbcConnectionPool pool = new DirectJdbcConnectionPool((config, database) -> physical);
        DirectJdbcQueryRunner runner = new DirectJdbcQueryRunner(pool);
        JSONObject config = new JSONObject().put("dbType", "postgres");

        runner.execute(config, "midb", "ventas", "SELECT 1", "", 0, 50, true, null);

        assertEquals(1, preparedSqlCalls.size());
        assertTrue(preparedSqlCalls.get(0).contains("set_config"));
        assertTrue(preparedSqlCalls.get(0).contains("quote_ident"));
        assertEquals(Arrays.asList("ventas"), boundSchemas);
        assertTrue(executedSql.contains("SELECT 1"));
        assertTrue(executedSql.contains("RESET search_path"));
    }

    @Test
    public void mysqlQueriesWithSchemaNeverSetSearchPath() throws Exception {
        Statement mainStatement = (Statement) Proxy.newProxyInstance(
                Statement.class.getClassLoader(), new Class<?>[]{Statement.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "execute": return true;
                        case "getResultSet": return emptyResultSet();
                        default: return null;
                    }
                });
        AtomicInteger prepareCalls = new AtomicInteger();
        Connection physical = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(), new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "isClosed": return false;
                        case "getAutoCommit": return true;
                        case "createStatement": return mainStatement;
                        case "prepareStatement": prepareCalls.incrementAndGet(); return null;
                        default: return null;
                    }
                });
        DirectJdbcConnectionPool pool = new DirectJdbcConnectionPool((config, database) -> physical);
        DirectJdbcQueryRunner runner = new DirectJdbcQueryRunner(pool);
        JSONObject config = new JSONObject().put("dbType", "mysql");

        runner.execute(config, "midb", "ventas", "SELECT 1", "", 0, 50, true, null);

        assertEquals(0, prepareCalls.get());
    }

    @Test
    public void postgresQueryDiscardsThePooledConnectionWhenSearchPathCannotBeRestored() throws Exception {
        Statement mainStatement = (Statement) Proxy.newProxyInstance(
                Statement.class.getClassLoader(), new Class<?>[]{Statement.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "execute":
                            if ("RESET search_path".equals(args[0])) throw new SQLException("conexión interrumpida");
                            return true;
                        case "getResultSet": return emptyResultSet();
                        default: return null;
                    }
                });
        PreparedStatement preparedStatement = (PreparedStatement) Proxy.newProxyInstance(
                PreparedStatement.class.getClassLoader(), new Class<?>[]{PreparedStatement.class},
                (proxy, method, args) -> method.getName().equals("execute") ? true : null);
        AtomicInteger opens = new AtomicInteger();
        AtomicInteger physicalCloses = new AtomicInteger();
        Connection physical = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(), new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "isClosed": return physicalCloses.get() > 0;
                        case "getAutoCommit": return true;
                        case "createStatement": return mainStatement;
                        case "prepareStatement": return preparedStatement;
                        case "close": physicalCloses.incrementAndGet(); return null;
                        default: return null;
                    }
                });
        DirectJdbcConnectionPool pool = new DirectJdbcConnectionPool((config, database) -> {
            opens.incrementAndGet();
            return physical;
        });
        DirectJdbcQueryRunner runner = new DirectJdbcQueryRunner(pool);
        JSONObject config = new JSONObject().put("dbType", "postgres");

        runner.execute(config, "midb", "ventas", "SELECT 1", "", 0, 50, true, null);
        assertEquals(1, opens.get());

        // La conexión no se devolvió al grupo: un segundo préstamo abre otra física.
        pool.borrow(config, "midb").close();
        assertEquals(2, opens.get());
        assertEquals(1, physicalCloses.get());
    }

    private static ResultSet emptyResultSet() {
        ResultSetMetaData metadata = (ResultSetMetaData) Proxy.newProxyInstance(
                ResultSetMetaData.class.getClassLoader(), new Class<?>[]{ResultSetMetaData.class},
                (proxy, method, args) -> method.getName().equals("getColumnCount") ? 0 : null);
        return (ResultSet) Proxy.newProxyInstance(
                ResultSet.class.getClassLoader(), new Class<?>[]{ResultSet.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("getMetaData")) return metadata;
                    if (method.getName().equals("next")) return false;
                    return null;
                });
    }

    @Test
    public void diagnosticsUseVendorSpecificFixedQueries() {
        assertTrue(DirectJdbcDiagnostics.sessionsSql("postgres").contains("pg_stat_activity"));
        assertTrue(DirectJdbcDiagnostics.sessionsSql("mysql").contains("information_schema.PROCESSLIST"));
        assertTrue(DirectJdbcDiagnostics.sessionsSql("sqlserver").contains("sys.dm_exec_sessions"));
        assertTrue(DirectJdbcDiagnostics.locksSql("postgres", false).contains("pg_blocking_pids"));
        assertTrue(DirectJdbcDiagnostics.locksSql("mysql", true).contains("INNODB_LOCK_WAITS"));
        assertTrue(DirectJdbcDiagnostics.locksSql("mysql", false).contains("performance_schema.data_lock_waits"));
        assertTrue(DirectJdbcDiagnostics.locksSql("sqlserver", false).contains("blocking_session_id"));
    }

    @Test
    public void diagnosticsOnlyAcceptPositiveNumericSessionIds() {
        assertEquals(42L, DirectJdbcDiagnostics.parseSessionId("42"));
        assertThrows(IllegalArgumentException.class, () -> DirectJdbcDiagnostics.parseSessionId("0"));
        assertThrows(IllegalArgumentException.class, () -> DirectJdbcDiagnostics.parseSessionId("1; DROP TABLE users"));
    }

    @Test
    public void tableTransactionsConvertTypedFormValuesBeforeBinding() {
        assertEquals(new BigDecimal("42"), DirectJdbcTableTransaction.jdbcValue("42", Types.INTEGER));
        assertEquals(new BigDecimal("12.50"), DirectJdbcTableTransaction.jdbcValue("12.50", Types.DECIMAL));
        assertEquals(true, DirectJdbcTableTransaction.jdbcValue("1", Types.BOOLEAN));
        assertEquals(false, DirectJdbcTableTransaction.jdbcValue("false", Types.BIT));
        assertEquals("2026-08-05", DirectJdbcTableTransaction.jdbcValue("2026-08-05", Types.DATE));
        assertThrows(
                IllegalArgumentException.class,
                () -> DirectJdbcTableTransaction.jdbcValue("not-a-number", Types.INTEGER));
        assertThrows(
                IllegalArgumentException.class,
                () -> DirectJdbcTableTransaction.jdbcValue("yes", Types.BOOLEAN));
    }

    @Test
    public void tableTransactionsUsePlaceholdersAndEscapeIdentifiers() {
        assertEquals("?, ?, ?", DirectJdbcTableTransaction.placeholders(3));
        assertEquals("\"users\"\"archive\"", DirectJdbcTableTransaction.quote("users\"archive", "postgres"));
        assertEquals("`users``archive`", DirectJdbcTableTransaction.quote("users`archive", "mysql"));
        assertEquals("[users]]archive]", DirectJdbcTableTransaction.quote("users]archive", "sqlserver"));
        assertThrows(IllegalArgumentException.class, () -> DirectJdbcTableTransaction.quote("", "postgres"));
        assertThrows(
                IllegalArgumentException.class,
                () -> DirectJdbcTableTransaction.quote("users\0archive", "postgres"));
    }
}
