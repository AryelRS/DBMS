package dev.aryel.dbms.database;

import android.util.Log;

import com.jcraft.jsch.Channel;
import com.jcraft.jsch.JSchException;
import com.jcraft.jsch.Session;

import org.json.JSONObject;

import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.List;

/**
 * Prueba solo el salto SSH: DNS del primer salto, huella, autenticación y, si hay
 * destino, que el servidor SSH abra un canal TCP hacia él. No habla el protocolo
 * de la base ni le envía credenciales. Los registros no incluyen usuario ni secretos.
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
            DirectTransport.assertSshIdentity(config);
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
            String pinned = config.optString("sshHostKeyFingerprint").trim();
            String message = "SSH OK: " + sshHost + ":" + sshPort
                    + (proxy ? " mediante proxy HTTP " + config.optString("proxyHost").trim()
                            + ":" + config.optInt("proxyPort") : "")
                    + " · " + session.getServerVersion() + ". Autenticación aceptada.";
            if (pinned.isEmpty()) {
                step("ssh", "warning", message + " Huella no fijada: comprueba " + fingerprint
                        + " con el administrador y guárdala en el salto.", connectMs);
            } else {
                step("ssh", "ok", message + " Huella verificada: " + fingerprint + ".", connectMs);
            }
            return forward(session) ? finish(true, "") : finish(false, "forward");
        } finally {
            session.disconnect();
        }
    }

    /** Abre un canal direct-tcpip hacia el destino y lo cierra sin enviar datos. */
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
        Channel channel = null;
        try {
            channel = session.getStreamForwarder(target, port);
            channel.connect(DirectTransport.timeoutMillis(config));
            step("forward", "ok", "El servidor SSH abrió un canal TCP hacia " + target + ":" + port
                    + ". No se envió nada a la base.", elapsed(started));
            return true;
        } catch (JSchException error) {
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
