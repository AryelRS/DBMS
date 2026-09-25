package dev.aryel.dbms.database;

import com.jcraft.jsch.JSchException;

import org.json.JSONObject;
import org.junit.Test;

import java.io.InputStream;
import java.io.OutputStream;
import java.net.ConnectException;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.net.UnknownHostException;
import java.security.cert.CertPathValidatorException;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.Properties;

import javax.net.ssl.SSLHandshakeException;
import javax.net.ssl.SSLPeerUnverifiedException;

import static org.junit.Assert.*;

/** Modos TLS por motor, método de conexión y clasificación de fallos de la prueba. */
public class ConnectionProbeTest {
    @Test
    public void postgresModesMapToPgJdbcWithoutForcingTls() {
        Properties properties = new Properties();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "prefer");
        assertEquals("prefer", properties.getProperty("sslmode"));
        assertFalse(properties.containsKey("sslfactory"));
        assertFalse(org.postgresql.jdbc.SslMode.PREFER.requireEncryption());

        properties.clear();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "disable");
        assertEquals("disable", properties.getProperty("sslmode"));

        properties.clear();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "verify-ca");
        assertEquals("verify-ca", properties.getProperty("sslmode"));
        assertEquals("org.postgresql.ssl.DefaultJavaSSLFactory", properties.getProperty("sslfactory"));

        properties.clear();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "require");
        assertEquals("require", properties.getProperty("sslmode"));
    }

    @Test
    public void mysqlModesMatchMariaDbConnectorAndRejectPrefer() {
        Properties properties = new Properties();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "mysql", true, "require");
        assertEquals("trust", properties.getProperty("sslMode"));
        properties.clear();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "mysql", true, "verify-ca");
        assertEquals("verify-ca", properties.getProperty("sslMode"));
        properties.clear();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "mysql", true, "disable");
        assertEquals("disable", properties.getProperty("sslMode"));
        for (String mode : new String[]{"disable", "trust", "verify-ca", "verify-full"}) {
            org.mariadb.jdbc.export.SslMode.from(mode);
        }
        assertThrows(IllegalArgumentException.class,
                () -> DirectJdbcConnectionFactory.effectiveSslMode("mysql", true, "prefer"));
        assertEquals("disable", DirectJdbcConnectionFactory.effectiveSslMode("mysql", false, "prefer"));
        assertEquals("require", DirectJdbcConnectionFactory.effectiveSslMode("postgres", true, "required"));
    }

    @Test
    public void validatorRejectsUnsupportedModesAndTimeouts() throws Exception {
        JSONObject draft = new JSONObject().put("name", "Demo").put("host", "db.local")
                .put("port", 3306).put("dbType", "mysql").put("ssl", true).put("sslMode", "prefer");
        assertThrows(IllegalArgumentException.class, () -> DirectConnectionValidator.validateDraft(draft));
        draft.put("sslMode", "disable").put("connectTimeoutSecs", 0);
        assertThrows(IllegalArgumentException.class, () -> DirectConnectionValidator.validateDraft(draft));
        draft.put("connectTimeoutSecs", 20);
        DirectConnectionValidator.validateDraft(draft);
    }

    @Test
    public void explicitConnectionModeSetsTransportFlags() throws Exception {
        JSONObject draft = new JSONObject().put("connectionMode", "proxy").put("sshEnabled", true);
        DirectConnectionValidator.normalizeTransport(draft);
        assertFalse(draft.getBoolean("sshEnabled"));
        assertTrue(draft.getBoolean("proxyEnabled"));
        assertEquals("proxy", DirectConnectionValidator.connectionMode(draft));
        draft.put("connectionMode", "direct");
        DirectConnectionValidator.normalizeTransport(draft);
        assertEquals("direct", DirectConnectionValidator.connectionMode(draft));
        draft.put("connectionMode", "ssh").put("proxyEnabled", true);
        DirectConnectionValidator.normalizeTransport(draft);
        assertTrue(draft.getBoolean("proxyEnabled"));
        assertEquals("ssh", DirectConnectionValidator.connectionMode(draft));
        draft.put("connectionMode", "socks");
        assertThrows(IllegalArgumentException.class, () -> DirectConnectionValidator.normalizeTransport(draft));
    }

    @Test
    public void classifiesFailuresByPhase() {
        DirectTraceSocketFactory.Trace closed = new DirectTraceSocketFactory.Trace();
        closed.attempts = 1;
        closed.remote = "35.195.45.191:3306";
        DirectTraceSocketFactory.Trace open = new DirectTraceSocketFactory.Trace();
        open.attempts = 1;
        open.tcpOpened = true;

        assertEquals("tcp", phase(new SQLException("Socket timeout", "08000",
                new SocketTimeoutException("failed to connect after 15000ms")), closed));
        assertEquals("tcp", phase(new SQLException("x", new ConnectException("ECONNREFUSED")), closed));
        assertEquals("dns", phase(new SQLException("x", new UnknownHostException("db.invalid")), closed));
        assertEquals("tls", phase(new SQLException("The server does not support SSL.", "08004"), open));
        assertEquals("tls", phase(new SQLException(
                "(conn=1) Trying to connect with ssl, but ssl not enabled in the server", "08000"), open));
        SSLHandshakeException untrusted = new SSLHandshakeException("x");
        untrusted.initCause(new CertPathValidatorException("Trust anchor for certification path not found."));
        assertTrue(DirectConnectionProbe.classify(new SQLException("x", untrusted),
                open, false, "verify-full").message.contains("certificate_unknown"));
        assertTrue(DirectConnectionProbe.classify(new SQLException("x", new SSLPeerUnverifiedException("x")),
                open, false, "verify-full").message.contains("no coincide"));
        assertEquals("tls", phase(new SQLException("(conn=1) Cannot use authentication plugin"
                + " mysql_native_password with a Self signed certificates.", "08000"), open));
        assertEquals("auth", phase(new SQLException("Access denied for user 'guest'", "28000", 1045), open));
        assertEquals("auth", phase(new SQLException("password authentication failed", "28P01"), open));
        assertEquals("database", phase(new SQLException("database \"x\" does not exist", "3D000"), open));
        assertEquals("database", phase(new SQLException("Unknown database 'x'", "42000", 1049), open));
        assertEquals("ssh", phase(new RuntimeException(new JSchException("Auth fail")), closed));
        assertEquals("driver", phase(new NoClassDefFoundError("java/lang/management/ManagementFactory"), closed));
        assertEquals("config", phase(new IllegalArgumentException("Modo TLS no admitido"), closed));
    }

    @Test
    public void redactionKeepsMysqlPasswordIndicator() {
        String message = DirectErrors.redact("Access denied for user 'guest'@'1.2.3.4' (using password: YES)");
        assertTrue(message.contains("using password: YES)"));
        assertFalse(DirectErrors.redact("password=YES)secreto").contains("secreto"));
    }

    @Test
    public void pgJdbcUsesTracedSocketOfTheRealConnection() throws Exception {
        try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            Thread responder = new Thread(() -> {
                try (Socket client = server.accept()) {
                    InputStream input = client.getInputStream();
                    input.read(new byte[8]);
                    OutputStream output = client.getOutputStream();
                    output.write('N'); // SSLRequest rechazado: servidor sin TLS.
                    output.flush();
                    Thread.sleep(200);
                } catch (Exception ignored) {}
            });
            responder.start();
            Properties properties = new Properties();
            properties.setProperty("user", "demo");
            properties.setProperty("password", "x");
            properties.setProperty("connectTimeout", "5");
            DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "require");
            properties.setProperty("socketFactory", DirectTraceSocketFactory.class.getName());
            DirectTraceSocketFactory.Trace trace = new DirectTraceSocketFactory.Trace();
            DirectTraceSocketFactory.begin(trace);
            try {
                Exception error = assertThrows(Exception.class, () -> DriverManager.getConnection(
                        "jdbc:postgresql://127.0.0.1:" + server.getLocalPort() + "/demo", properties));
                assertTrue(trace.tcpOpened);
                assertEquals("127.0.0.1:" + server.getLocalPort(), trace.remote);
                assertEquals("tls", DirectConnectionProbe.classify(error, trace, false, "require").phase);
            } finally {
                DirectTraceSocketFactory.end();
                responder.join(2_000);
            }
        }
    }

    @Test
    public void mariaDbUsesTracedSocketAndReportsClosedPort() throws Exception {
        int port;
        try (ServerSocket reserved = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            port = reserved.getLocalPort();
        }
        Properties properties = new Properties();
        properties.setProperty("user", "guest");
        properties.setProperty("password", "x");
        properties.setProperty("connectTimeout", "3000");
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "mysql", false, "disable");
        properties.setProperty("socketFactory", DirectTraceSocketFactory.class.getName());
        DirectTraceSocketFactory.Trace trace = new DirectTraceSocketFactory.Trace();
        DirectTraceSocketFactory.begin(trace);
        try {
            Exception error = assertThrows(Exception.class, () -> DriverManager.getConnection(
                    "jdbc:mariadb://127.0.0.1:" + port + "/sakila", properties));
            assertTrue(trace.attempts > 0);
            assertFalse(trace.tcpOpened);
            assertEquals("tcp", DirectConnectionProbe.classify(error, trace, false, "disable").phase);
        } finally {
            DirectTraceSocketFactory.end();
        }
    }

    /** Certificado público de una CA de laboratorio; no incluye claves privadas. */
    private static final String TEST_CA = "-----BEGIN CERTIFICATE-----\n" +
            "MIIDEzCCAfugAwIBAgIUcgGg20pGf1l7ovLMSXqmcdYKXNUwDQYJKoZIhvcNAQEL\n" +
            "BQAwGTEXMBUGA1UEAwwOREJNUyBQcnVlYmEgQ0EwHhcNMjYwOTI1MTIyODUyWhcN\n" +
            "MjYxMDAyMTIyODUyWjAZMRcwFQYDVQQDDA5EQk1TIFBydWViYSBDQTCCASIwDQYJ\n" +
            "KoZIhvcNAQEBBQADggEPADCCAQoCggEBALo8A603uSvzSBmUD7Cw6AUFiaX2i4ke\n" +
            "omWTgOQjybNtkrBalqUSlSlWcXtsOMpkKcSPM3cYupDMZN1axWuFFzPljjUmo/c/\n" +
            "qjzxJmvcUHODdrijJhbj3HgUiu9Ca0CaXWOCy31LcuRB0OdbgwUGZttmt0czVudk\n" +
            "wY46lnFm2yifEQOy0Mn+kkAY5Z0Jw3a+4Nc7ZWPYaacw0Jd+SM544ROe+VIDAQCk\n" +
            "eZLSgfsCU1QPwrxpKNs42dL6X/oibviiDp6YLf+1B1h+nQtf13fABMG1IyzRLb7I\n" +
            "Vx0EpcIuNp5FVKDIEvcHY2EjV24Pd7kBEer2Ggk/GyNGM2FaYlGyJkECAwEAAaNT\n" +
            "MFEwHQYDVR0OBBYEFLAQIeDnFBNtkiAOkvUC7ZgWB/ceMB8GA1UdIwQYMBaAFLAQ\n" +
            "IeDnFBNtkiAOkvUC7ZgWB/ceMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZIhvcNAQEL\n" +
            "BQADggEBAAPw4unwstqr7Ge20VA2goXkRD/mbPI0LBS9CxwWVI9VkdyUDzLmp699\n" +
            "yieK2k/Q9tjyI0+SCO0xi6n3DWGkbrZ2dP+vaQRMJ7KKUK1L2YOhEgYe1A9ypgW2\n" +
            "skLIaNkE0qOwX8U+apqQjK48VISjJhDL/cZ0Bfn5PkEW3A4oajHtTyuUpHSVxeXK\n" +
            "pdJFj/PwLgR13v5wadT06JHW0ySE4Gy/vvgiKmSr4QF7MP3uhj13a2GREcbU9MTI\n" +
            "B/h/GEVm6I/D6ag6IBMqGjeUapi2HwQCvNmUtfjEB83lCVP1Ecxnii6YDQ51MeyB\n" +
            "fENo9OXiruo8zmVHyr/FQGuLqw4nUMk=\n" +
            "-----END CERTIFICATE-----\n";

    @Test
    public void customCaReplacesAndroidTrustOnlyForVerifyModes() throws Exception {
        Properties properties = new Properties();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "verify-full", TEST_CA);
        assertEquals(DirectPemSslFactory.class.getName(), properties.getProperty("sslfactory"));
        assertNotNull(new DirectPemSslFactory(properties).getDefaultCipherSuites());
        properties.clear();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "require", TEST_CA);
        assertFalse(properties.containsKey("sslfactory"));
        properties.clear();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "mysql", true, "verify-ca", TEST_CA);
        assertEquals(TEST_CA, properties.getProperty("serverSslCert"));
        assertThrows(java.security.GeneralSecurityException.class,
                () -> DirectPemSslFactory.trustStore("-----BEGIN CERTIFICATE-----\n-----END CERTIFICATE-----\n"));
        JSONObject draft = new JSONObject().put("name", "Demo").put("host", "db.local").put("port", 5432)
                .put("dbType", "postgres").put("sslRootCert", "no es PEM");
        assertThrows(IllegalArgumentException.class, () -> DirectConnectionValidator.validateDraft(draft));
        draft.put("sslRootCert", TEST_CA);
        DirectConnectionValidator.validateDraft(draft);
    }

    @Test
    public void mysqlVerifyFullUsesAndroidHostnamePluginWithoutJndi() throws Exception {
        Properties properties = new Properties();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "mysql", true, "verify-full");
        assertEquals(DirectMariaDbTlsPlugin.TYPE, properties.getProperty("tlsSocketType"));
        properties.clear();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "mysql", true, "verify-ca");
        assertFalse(properties.containsKey("tlsSocketType"));
        assertTrue(org.mariadb.jdbc.plugin.tls.TlsSocketPluginLoader.get(DirectMariaDbTlsPlugin.TYPE)
                instanceof DirectMariaDbTlsPlugin);
        DirectMariaDbTlsPlugin rejecting = new DirectMariaDbTlsPlugin() {
            @Override
            javax.net.ssl.HostnameVerifier hostnameVerifier() {
                return (host, session) -> false;
            }
        };
        assertThrows(SSLPeerUnverifiedException.class, () -> rejecting.verify("db.local", null, 1));
    }

    private static String phase(Throwable error, DirectTraceSocketFactory.Trace trace) {
        return DirectConnectionProbe.classify(error, trace, false, "verify-full").phase;
    }
}
