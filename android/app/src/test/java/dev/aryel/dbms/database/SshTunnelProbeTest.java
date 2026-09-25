package dev.aryel.dbms.database;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;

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
    public void rejectsIncompleteOrUnpinnedProductionJumpBeforeNetwork() throws Exception {
        JSONObject result = DirectSshTunnelProbe.test(jump().put("sshHost", ""));
        assertFalse(result.getBoolean("ok"));
        assertEquals("config", result.getString("phase"));
        assertEquals("config:error", phases(result));

        result = DirectSshTunnelProbe.test(jump().put("isProduction", true));
        assertEquals("config", result.getString("phase"));
        assertTrue(result.getString("message").contains("huella"));

        result = DirectSshTunnelProbe.test(jump().put("sshEnabled", false));
        assertEquals("config", result.getString("phase"));

        result = DirectSshTunnelProbe.test(jump().put("proxyEnabled", true).put("proxyHost", ""));
        assertEquals("config", result.getString("phase"));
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
}
