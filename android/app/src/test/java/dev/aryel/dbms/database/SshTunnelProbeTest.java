package dev.aryel.dbms.database;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.KeyStore;
import java.util.Base64;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;

import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;

import static org.junit.Assert.*;

/** Prueba aislada del salto SSH: configuración y fallos antes de tocar la base. */
public class SshTunnelProbeTest {
    private static JSONObject jump() throws Exception {
        return new JSONObject().put("sshEnabled", true).put("sshHost", "127.0.0.1")
                .put("sshPort", 22).put("sshUsername", "usuario")
                .put("sshAuthMethod", "password").put("sshPassword", "secreto-ssh")
                .put("connectTimeoutSecs", 3);
    }

    private static String phases(JSONObject result) {
        StringBuilder text = new StringBuilder();
        JSONArray steps = result.optJSONArray("steps");
        for (int i = 0; steps != null && i < steps.length(); i++) {
            text.append(steps.optJSONObject(i).optString("phase")).append(':')
                    .append(steps.optJSONObject(i).optString("status")).append(' ');
        }
        return text.toString().trim();
    }

    @Test
    public void rejectsIncompleteJumpConfigurationBeforeNetwork() throws Exception {
        JSONObject result = DirectSshTunnelProbe.test(jump().put("sshHost", ""));
        assertFalse(result.getBoolean("ok"));
        assertEquals("config", result.getString("phase"));
        assertEquals("config:error", phases(result));

        result = DirectSshTunnelProbe.test(jump().put("sshEnabled", false));
        assertEquals("config", result.getString("phase"));

        result = DirectSshTunnelProbe.test(jump().put("proxyEnabled", true).put("proxyHost", ""));
        assertEquals("config", result.getString("phase"));
    }

    /**
     * S6: ya no hay un camino especial para producción que falle antes de tocar la
     * red; un salto sin huella (production o no) sigue las mismas fases que
     * cualquier otro hasta que, si llega a negociar con el servidor, se le exige
     * confianza en el primer uso (ver {@link #discoveringRepositoryCapturesFingerprintAndAlwaysRejects}).
     * Aquí el puerto cerrado hace fallar la conexión antes de recibir ninguna clave.
     */
    @Test
    public void productionJumpWithoutPinnedFingerprintFailsLikeAnyOtherJump() throws Exception {
        int port;
        try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            port = server.getLocalPort();
        }
        JSONObject result = DirectSshTunnelProbe.test(jump().put("sshPort", port).put("isProduction", true));
        assertFalse(result.getBoolean("ok"));
        assertEquals("ssh", result.getString("phase"));
    }

    /**
     * Lógica del repositorio de confianza en el primer uso (S6), aislada de JSch y de
     * la red: registra la huella SHA256 de la clave presentada y siempre la rechaza
     * (NOT_INCLUDED), para que DirectTransport.connectSsh aborte antes de autenticarse
     * y pueda traducir el rechazo en DirectSshUnknownHostKeyException con esa huella.
     */
    @Test
    public void discoveringRepositoryCapturesFingerprintAndAlwaysRejects() throws Exception {
        DirectTransport.DiscoveringHostKeyRepository repository = new DirectTransport.DiscoveringHostKeyRepository();
        assertNull(repository.observed());
        byte[] key = "clave-de-servidor-de-prueba".getBytes(StandardCharsets.UTF_8);

        int status = repository.check("servidor.interno", key);

        assertEquals(com.jcraft.jsch.HostKeyRepository.NOT_INCLUDED, status);
        String expected = "SHA256:" + Base64.getEncoder().withoutPadding()
                .encodeToString(java.security.MessageDigest.getInstance("SHA-256").digest(key));
        assertEquals(expected, repository.observed());
        assertTrue(expected.startsWith("SHA256:"));
        assertFalse(expected.contains("="));
    }

    @Test
    public void nonSshServerFailsInSshPhaseWithoutLeakingSecrets() throws Exception {
        try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            Thread responder = new Thread(() -> {
                try (Socket socket = server.accept()) {
                    OutputStream output = socket.getOutputStream();
                    output.write("HTTP/1.1 400 Bad Request\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
                    output.flush();
                } catch (Exception ignored) {}
            });
            responder.setDaemon(true);
            responder.start();
            JSONObject result = DirectSshTunnelProbe.test(jump()
                    .put("sshPort", server.getLocalPort())
                    .put("host", "db.interna").put("port", 5432));
            assertFalse(result.getBoolean("ok"));
            assertEquals("ssh", result.getString("phase"));
            assertEquals("dns:ok ssh:error", phases(result));
            assertFalse(result.toString().contains("secreto-ssh"));
            assertFalse(result.toString().contains("usuario"));
        }
    }

    @Test
    public void closedSshPortFailsBeforeForwarding() throws Exception {
        int port;
        try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            port = server.getLocalPort();
        }
        JSONObject result = DirectSshTunnelProbe.test(jump().put("sshPort", port));
        assertFalse(result.getBoolean("ok"));
        assertEquals("ssh", result.getString("phase"));
        assertFalse(phases(result).contains("forward"));
    }

    /** Servidor falso de un único cliente; devuelve lo que el cliente envió hasta cerrar. */
    private interface Script {
        void run(DataInputStream input, OutputStream output) throws Exception;
    }

    private static DirectProtocolGreeting.Result greet(String type, Script script,
                                                       CompletableFuture<byte[]> received) throws Exception {
        try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            Thread thread = new Thread(() -> {
                try (Socket socket = server.accept()) {
                    RecordingInput recording = new RecordingInput(socket.getInputStream());
                    script.run(new DataInputStream(recording), socket.getOutputStream());
                    socket.getOutputStream().flush();
                    // Tras el guion solo se espera el cierre ordenado del cliente, sin más datos.
                    int extra = recording.read();
                    received.complete(extra < 0 ? recording.bytes() : null);
                } catch (Exception error) {
                    received.completeExceptionally(error);
                }
            });
            thread.setDaemon(true);
            thread.start();
            try (Socket client = new Socket()) {
                client.connect(server.getLocalSocketAddress(), 3_000);
                client.setSoTimeout(3_000);
                DirectProtocolGreeting.Result result = DirectProtocolGreeting.run(type, client,
                        new JSONObject().put("host", "db.interna").put("port", 5432).put("password", "secreto-db"));
                client.close();
                return result;
            }
        }
    }

    private static final class RecordingInput extends InputStream {
        private final InputStream input;
        private final ByteArrayOutputStream copy = new ByteArrayOutputStream();

        RecordingInput(InputStream input) { this.input = input; }

        @Override public int read() throws java.io.IOException {
            int value = input.read();
            if (value >= 0) copy.write(value);
            return value;
        }

        byte[] bytes() { return copy.toByteArray(); }
    }

    private static void mysqlPacket(OutputStream output, int sequence, byte[] payload) throws Exception {
        output.write(new byte[]{(byte) payload.length, (byte) (payload.length >> 8), (byte) (payload.length >> 16),
                (byte) sequence});
        output.write(payload);
        output.flush();
    }

    private static byte[] readMysqlPacket(DataInputStream input, int expectedSequence) throws Exception {
        int length = input.readUnsignedByte() | input.readUnsignedByte() << 8 | input.readUnsignedByte() << 16;
        assertEquals(expectedSequence, input.readUnsignedByte());
        byte[] payload = new byte[length];
        input.readFully(payload);
        return payload;
    }

    private static byte[] mysqlGreeting() throws Exception {
        ByteArrayOutputStream greeting = new ByteArrayOutputStream();
        greeting.write(10);
        greeting.write("5.5.5-10.6.27-MariaDB\0".getBytes(StandardCharsets.US_ASCII));
        greeting.write(new byte[]{1, 0, 0, 0});
        greeting.write("12345678".getBytes(StandardCharsets.US_ASCII));
        greeting.write(0);
        int capabilities = 0x1 | 0x200 | 0x8000 | 0x80000;
        greeting.write(new byte[]{(byte) capabilities, (byte) (capabilities >> 8), 33, 2, 0,
                (byte) (capabilities >> 16), (byte) (capabilities >> 24), 21});
        greeting.write(new byte[10]);
        greeting.write("123456789012\0".getBytes(StandardCharsets.US_ASCII));
        greeting.write("mysql_native_password\0".getBytes(StandardCharsets.US_ASCII));
        return greeting.toByteArray();
    }

    private static byte[] mysqlError(int code, String message) {
        byte[] text = ("#28000" + message).getBytes(StandardCharsets.UTF_8);
        byte[] payload = new byte[3 + text.length];
        payload[0] = (byte) 0xFF;
        payload[1] = (byte) code;
        payload[2] = (byte) (code >> 8);
        System.arraycopy(text, 0, payload, 3, text.length);
        return payload;
    }

    @Test
    public void postgresSslRequestClosesCleanlyWhenTlsIsUnavailable() throws Exception {
        CompletableFuture<byte[]> received = new CompletableFuture<>();
        DirectProtocolGreeting.Result result = greet("postgres", (input, output) -> {
            assertEquals(8, input.readInt());
            assertEquals(80877103, input.readInt());
            output.write('N');
        }, received);
        assertEquals("ok", result.status);
        assertEquals(8, received.get(3, TimeUnit.SECONDS).length);
    }

    @Test
    public void postgresGreetingDetectsAnotherService() throws Exception {
        CompletableFuture<byte[]> received = new CompletableFuture<>();
        DirectProtocolGreeting.Result result = greet("postgres", (input, output) -> {
            input.readFully(new byte[8]);
            output.write('H');
        }, received);
        assertEquals("warning", result.status);
        assertTrue(result.message.contains("0x48"));
    }

    @Test
    public void mysqlCompletesAuthenticationWithProbeUserAndNoPassword() throws Exception {
        CompletableFuture<byte[]> received = new CompletableFuture<>();
        DirectProtocolGreeting.Result result = greet("mysql", (input, output) -> {
            mysqlPacket(output, 0, mysqlGreeting());
            byte[] response = readMysqlPacket(input, 1);
            String text = new String(response, StandardCharsets.ISO_8859_1);
            assertTrue(text.contains(DirectProtocolGreeting.PROBE_USER + "\0\0mysql_native_password\0"));
            assertFalse(text.contains("secreto"));
            // Cambio de método como el de MySQL 8 para usuarios inexistentes.
            ByteArrayOutputStream change = new ByteArrayOutputStream();
            change.write(0xFE);
            change.write("caching_sha2_password\0".getBytes(StandardCharsets.US_ASCII));
            change.write(new byte[21]);
            mysqlPacket(output, 2, change.toByteArray());
            assertEquals(0, readMysqlPacket(input, 3).length);
            mysqlPacket(output, 4, mysqlError(1045,
                    "Access denied for user 'dbms_prueba_tunel'@'10.0.0.5' (using password: NO)"));
        }, received);
        assertEquals("ok", result.status);
        assertTrue(result.message.contains("10.6.27-MariaDB"));
        assertTrue(result.message.contains("como se esperaba"));
        assertNotNull(received.get(3, TimeUnit.SECONDS));
    }

    @Test
    public void mysqlAcceptedProbeUserQuitsAndWarnsAboutAnonymousAccount() throws Exception {
        CompletableFuture<byte[]> received = new CompletableFuture<>();
        DirectProtocolGreeting.Result result = greet("mysql", (input, output) -> {
            mysqlPacket(output, 0, mysqlGreeting());
            readMysqlPacket(input, 1);
            mysqlPacket(output, 2, new byte[]{0, 0, 0, 2, 0, 0, 0});
            assertArrayEquals(new byte[]{0x01}, readMysqlPacket(input, 0));
        }, received);
        assertEquals("warning", result.status);
        assertTrue(result.message.contains("COM_QUIT"));
        assertNotNull(received.get(3, TimeUnit.SECONDS));
    }

    @Test
    public void mysqlBlockedHostIsReportedFromGreeting() throws Exception {
        CompletableFuture<byte[]> received = new CompletableFuture<>();
        DirectProtocolGreeting.Result result = greet("mysql", (input, output) ->
                mysqlPacket(output, 0, mysqlError(1129, "Host is blocked because of many connection errors")), received);
        assertEquals("warning", result.status);
        assertTrue(result.message.contains("1129"));
        assertEquals(0, received.get(3, TimeUnit.SECONDS).length);
    }

    @Test
    public void loopbackTargetsStayInsideTheSshServer() {
        assertTrue(DirectConnectionProbe.isLoopback("localhost"));
        assertTrue(DirectConnectionProbe.isLoopback("127.0.0.1"));
        assertTrue(DirectConnectionProbe.isLoopback("::1"));
        assertFalse(DirectConnectionProbe.isLoopback("db.interna"));
    }

    /** Resultado del saludo PostgreSQL con TLS y si el servidor recibió close_notify. */
    private static DirectProtocolGreeting.Result postgresTls(boolean withCa, CompletableFuture<Boolean> closeNotify)
            throws Exception {
        File dir = Files.createTempDirectory("dbms-tls").toFile();
        File store = new File(dir, "servidor.p12");
        Process keytool = new ProcessBuilder(System.getProperty("java.home") + "/bin/keytool", "-genkeypair",
                "-alias", "pg", "-keyalg", "EC", "-groupname", "secp256r1", "-dname", "CN=db.interna",
                "-validity", "2", "-storetype", "PKCS12", "-keystore", store.getPath(),
                "-storepass", "clave-prueba", "-keypass", "clave-prueba").redirectErrorStream(true).start();
        assertEquals(0, keytool.waitFor());
        KeyStore keys = KeyStore.getInstance("PKCS12");
        try (FileInputStream input = new FileInputStream(store)) {
            keys.load(input, "clave-prueba".toCharArray());
        }
        String pem = "-----BEGIN CERTIFICATE-----\n"
                + Base64.getMimeEncoder().encodeToString(keys.getCertificate("pg").getEncoded())
                + "\n-----END CERTIFICATE-----\n";
        KeyManagerFactory managers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        managers.init(keys, "clave-prueba".toCharArray());
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(managers.getKeyManagers(), null, null);
        try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            Thread thread = new Thread(() -> {
                try (Socket socket = server.accept()) {
                    socket.setSoTimeout(3_000);
                    DataInputStream input = new DataInputStream(socket.getInputStream());
                    assertEquals(8, input.readInt());
                    assertEquals(80877103, input.readInt());
                    socket.getOutputStream().write('S');
                    socket.getOutputStream().flush();
                    try (SSLSocket tls = (SSLSocket) context.getSocketFactory().createSocket(
                            socket, "localhost", socket.getPort(), true)) {
                        tls.setUseClientMode(false);
                        tls.startHandshake();
                        // close_notify del cliente: fin de flujo limpio, sin paquete de inicio.
                        closeNotify.complete(tls.getInputStream().read() < 0);
                    }
                } catch (Exception error) {
                    closeNotify.completeExceptionally(error);
                }
            });
            thread.setDaemon(true);
            thread.start();
            try (Socket client = new Socket()) {
                client.connect(server.getLocalSocketAddress(), 3_000);
                client.setSoTimeout(3_000);
                return DirectProtocolGreeting.run("postgres", client, new JSONObject()
                        .put("host", "db.interna").put("port", 5432).put("sslRootCert", withCa ? pem : ""));
            }
        }
    }

    @Test
    public void postgresTlsHandshakeEndsWithCloseNotify() throws Exception {
        CompletableFuture<Boolean> closeNotify = new CompletableFuture<>();
        DirectProtocolGreeting.Result result = postgresTls(true, closeNotify);
        assertEquals(result.message, "ok", result.status);
        assertTrue(result.message.contains("close_notify"));
        assertTrue(closeNotify.get(3, TimeUnit.SECONDS));
    }

    @Test
    public void postgresTlsWithUntrustedCertificateIsOnlyAWarning() throws Exception {
        CompletableFuture<Boolean> closeNotify = new CompletableFuture<>();
        DirectProtocolGreeting.Result result = postgresTls(false, closeNotify);
        assertEquals("warning", result.status);
        assertTrue(result.message.contains("CA de Android"));
    }
}
