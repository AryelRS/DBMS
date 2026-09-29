package dev.aryel.dbms.database;

import android.util.Log;

import com.jcraft.jsch.Channel;
import com.jcraft.jsch.Session;

import org.json.JSONObject;

import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.List;

/**
 * Prueba solo el salto SSH: DNS del primer salto, huella, autenticación y, si hay
 * destino, que el servidor SSH abra un canal TCP hacia él. Por ese canal se
 * completa un saludo mínimo del protocolo ({@link DirectProtocolGreeting}) sin
 * credenciales de la base. Los registros no incluyen usuario ni secretos.
 */
final class DirectSshTunnelProbe {
    private final JSONObject config;
    private final BridgeArray steps = new BridgeArray();
    private final long startedAt = System.currentTimeMillis();
    private final boolean proxy;
    private final String sshHost;
    private final int sshPort;

    private DirectSshTunnelProbe(JSONObject config) {
        this.config = config;
        this.proxy = config.optBoolean("proxyEnabled", false);
        this.sshHost = config.optString("sshHost").trim();
        this.sshPort = config.optInt("sshPort", 22);
    }

    static BridgeObject test(JSONObject config) {
        return new DirectSshTunnelProbe(config).run();
    }

    private BridgeObject run() {
        try {
            if (!config.optBoolean("sshEnabled", false)) {
                throw new IllegalArgumentException("La conexión no usa un túnel SSH");
            }
            DirectJson.required(sshHost, "Servidor SSH");
            DirectJson.required(config.optString("sshUsername"), "Usuario SSH");
            if (proxy) DirectJson.required(config.optString("proxyHost").trim(), "Servidor del proxy");
            if (sshPort <= 0 || sshPort > 65535) {
                throw new IllegalArgumentException("El puerto SSH debe estar entre 1 y 65535");
            }
        } catch (IllegalArgumentException error) {
            step("config", "error", DirectErrors.redact(error.getMessage()), -1);
            return finish(false, "config");
        }
        log("Inicio túnel: ssh=" + sshHost + ":" + sshPort + " transporte=" + (proxy ? "ssh+proxy" : "ssh"));

        String hop = proxy ? config.optString("proxyHost").trim() : sshHost;
        long started = System.nanoTime();
        try {
            List<String> values = new ArrayList<>();
            for (InetAddress address : InetAddress.getAllByName(hop)) values.add(address.getHostAddress());
            step("dns", "ok", "DNS OK (" + (proxy ? "proxy HTTP del salto" : "servidor SSH") + "): "
                    + hop + " → " + String.join(", ", values) + ".", elapsed(started));
        } catch (UnknownHostException error) {
            step("dns", "error", "ERROR DNS: no se pudo resolver " + hop
                    + ". Revisa el nombre, la conexión a Internet o el DNS privado/VPN del dispositivo.", elapsed(started));
            return finish(false, "dns");
        } catch (SecurityException error) {
            step("android", "error", "Android bloqueó el acceso a red: " + DirectErrors.redact(error.getMessage()), -1);
            return finish(false, "android");
        }

        Session session;
        started = System.nanoTime();
        try {
            session = DirectTransport.connectSsh(config);
        } catch (DirectSshUnknownHostKeyException unknown) {
            // S6: huella sin fijar. DatabaseBridge.run lo traduce en el error
            // identificable que espera Flutter, no en un paso más de esta prueba.
            throw unknown;
        } catch (Throwable error) {
            DirectConnectionProbe.Failure failure = DirectConnectionProbe.classify(
                    error, new DirectTraceSocketFactory.Trace(), true, "disable");
            String message = failure.message;
            if (proxy && String.valueOf(error.getMessage()).contains("ProxyHTTP")) {
                message = "ERROR PROXY: el proxy HTTP " + config.optString("proxyHost").trim() + ":"
                        + config.optInt("proxyPort") + " no abrió el camino hacia el servidor SSH. ("
                        + DirectErrors.redact(error.getMessage()) + ")";
                step("proxy", "error", message, elapsed(started));
                return finish(false, "proxy");
            }
            step(failure.phase, "error", message, elapsed(started));
            return finish(false, failure.phase);
        }
        try {
            long connectMs = elapsed(started);
            String fingerprint = DirectTransport.sha256Fingerprint(session.getHostKey());
            // Desde S6 solo se llega aquí con la huella fijada y verificada: sin ella,
            // connectSsh aborta antes con DirectSshUnknownHostKeyException (arriba).
            String message = "SSH OK: " + sshHost + ":" + sshPort
                    + (proxy ? " mediante proxy HTTP " + config.optString("proxyHost").trim()
                            + ":" + config.optInt("proxyPort") : "")
                    + " · " + session.getServerVersion() + ". Autenticación aceptada.";
            step("ssh", "ok", message + " Huella verificada: " + fingerprint + ".", connectMs);
            return forward(session) ? finish(true, "") : finish(false, "forward");
        } finally {
            session.disconnect();
        }
    }

    /** Abre un canal direct-tcpip hacia el destino, saluda al protocolo si lo conoce y lo cierra en orden. */
    private boolean forward(Session session) {
        String target = config.optString("host").trim();
        int port = config.optInt("port");
        if (!config.has("host")) {
            step("forward", "skipped", "El salto no define destino; el reenvío TCP se comprueba desde"
                    + " «Probar túnel SSH» en el formulario de la conexión.", -1);
            return true;
        }
        if (target.isEmpty() || port <= 0 || port > 65535) {
            step("forward", "skipped", "Indica servidor y puerto de la base para comprobar el reenvío TCP.", -1);
            return true;
        }
        long started = System.nanoTime();
        int timeout = DirectTransport.timeoutMillis(config);
        Channel channel = null;
        try {
            channel = session.getStreamForwarder(target, port);
            // Sin flujo de entrada asignado, connect espera la confirmación y conserva el motivo de rechazo.
            InputStream fromRemote = channel.getInputStream();
            channel.connect(timeout);
            step("forward", "ok", "El servidor SSH abrió un canal TCP cifrado hacia " + target + ":" + port
                    + (DirectConnectionProbe.isLoopback(target) ? " (dentro del propio servidor SSH)." : "."),
                    elapsed(started));
            greet(channel, fromRemote, timeout);
            return true;
        } catch (Exception error) {
            int reason = channel == null ? -1 : channel.getExitStatus();
            String cause = reason == 1
                    ? "el servidor SSH prohíbe el reenvío TCP (AllowTcpForwarding, PermitOpen o restricciones de la clave)"
                    : reason == 2
                    ? "el servidor SSH no pudo conectar con el destino: host o puerto incorrectos, servicio caído"
                            + " o cortafuegos entre el salto y la base"
                    : reason == 4 ? "el servidor SSH no tiene recursos para abrir el canal"
                    : "el servidor SSH no abrió el canal a tiempo";
            step("forward", "error", "ERROR TÚNEL " + target + ":" + port + ": " + cause + ". ("
                    + DirectErrors.redact(error.getMessage()) + ")", elapsed(started));
            return false;
        } finally {
            if (channel != null) channel.disconnect();
        }
    }

    /** El saludo no decide el resultado: el túnel ya funciona aunque el servicio responda mal. */
    private void greet(Channel channel, InputStream fromRemote, int timeout) {
        String type = config.optString("dbType");
        if (!DirectProtocolGreeting.supports(type)) {
            step("protocol", "skipped", "Sin saludo de protocolo para este motor: el canal se cierra sin enviar datos.", -1);
            return;
        }
        long started = System.nanoTime();
        try (ChannelSocket bridge = new ChannelSocket(fromRemote, channel.getOutputStream(), timeout)) {
            DirectProtocolGreeting.Result result = DirectProtocolGreeting.run(type, bridge.client, config);
            bridge.finish(channel, timeout);
            step("protocol", result.status, result.message, elapsed(started));
        } catch (Exception error) {
            step("protocol", "warning", "El canal se abrió, pero el servicio no completó el saludo: "
                    + error.getClass().getSimpleName() + ": " + DirectErrors.redact(error.getMessage()),
                    elapsed(started));
        }
    }

    /**
     * Socket local unido al canal SSH para disponer de tiempos de espera y TLS con la
     * API estándar. Solo acepta la conexión de su propio extremo.
     */
    private static final class ChannelSocket implements Closeable {
        final Socket client = new Socket();
        private final Socket peer;
        private final Thread upstream;

        ChannelSocket(InputStream fromRemote, OutputStream toRemote, int timeoutMillis) throws IOException {
            Socket accepted = null;
            try (ServerSocket listener = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
                listener.setSoTimeout(timeoutMillis);
                client.connect(listener.getLocalSocketAddress(), timeoutMillis);
                accepted = listener.accept();
                if (accepted.getPort() != client.getLocalPort()) {
                    throw new IOException("Otra aplicación se conectó al puente local del túnel");
                }
                client.setSoTimeout(timeoutMillis);
            } catch (IOException error) {
                if (accepted != null) accepted.close();
                client.close();
                throw error;
            }
            peer = accepted;
            upstream = pump(peer.getInputStream(), toRemote, null, "dbms-tunel-subida");
            pump(fromRemote, peer.getOutputStream(), peer, "dbms-tunel-bajada");
        }

        /**
         * Cierra el extremo local, espera a que los últimos bytes y el EOF lleguen al
         * canal y a que el servidor cierre su lado, para no cortar la sesión a medias.
         */
        void finish(Channel channel, int timeoutMillis) throws InterruptedException {
            try {
                client.close();
            } catch (IOException ignored) {}
            upstream.join(Math.min(timeoutMillis, 3_000));
            long deadline = System.currentTimeMillis() + Math.min(timeoutMillis, 3_000);
            while (!channel.isEOF() && !channel.isClosed() && System.currentTimeMillis() < deadline) Thread.sleep(20);
        }

        private static Thread pump(InputStream input, OutputStream output, Socket halfClose, String name) {
            Thread thread = new Thread(() -> {
                byte[] buffer = new byte[8192];
                try {
                    int read;
                    while ((read = input.read(buffer)) >= 0) {
                        output.write(buffer, 0, read);
                        output.flush();
                    }
                    if (halfClose != null) halfClose.shutdownOutput();
                    else output.close();
                } catch (IOException ignored) {
                    // El canal o el socket se cerraron; close() libera el resto.
                }
            }, name);
            thread.setDaemon(true);
            thread.start();
            return thread;
        }

        @Override
        public void close() {
            for (Socket socket : new Socket[]{client, peer}) {
                try {
                    if (socket != null) socket.close();
                } catch (IOException ignored) {}
            }
        }
    }

    private static long elapsed(long startedNanos) {
        return (System.nanoTime() - startedNanos) / 1_000_000;
    }

    private void step(String phase, String status, String message, long ms) {
        BridgeObject item = new BridgeObject()
                .put("phase", phase)
                .put("status", status)
                .put("message", message);
        if (ms >= 0) item.put("ms", ms);
        steps.put(item);
        log("[" + phase + "] " + status + (ms >= 0 ? " (" + ms + " ms)" : "") + ": " + message);
    }

    private BridgeObject finish(boolean ok, String phase) {
        String message = "Túnel SSH establecido.";
        for (int i = 0; !ok && i < steps.length(); i++) {
            JSONObject step = steps.optJSONObject(i);
            if (step != null && "error".equals(step.optString("status"))) message = step.optString("message");
        }
        log("Resumen túnel: ssh=" + sshHost + ":" + sshPort + " resultado=" + (ok ? "OK" : "ERROR " + phase));
        return new BridgeObject()
                .put("ok", ok)
                .put("message", message)
                .put("phase", phase)
                .put("steps", steps)
                .put("elapsedMs", System.currentTimeMillis() - startedAt);
    }

    private static void log(String line) {
        try {
            Log.i(DirectConnectionProbe.TAG, line);
        } catch (RuntimeException ignored) {
            // Pruebas JVM sin implementación de android.util.Log.
        }
    }
}
