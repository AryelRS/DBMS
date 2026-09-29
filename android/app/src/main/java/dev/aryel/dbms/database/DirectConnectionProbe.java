package dev.aryel.dbms.database;

import android.util.Log;

import com.jcraft.jsch.JSchException;

import org.json.JSONObject;

import java.io.EOFException;
import java.net.ConnectException;
import java.net.InetAddress;
import java.net.NoRouteToHostException;
import java.net.SocketException;
import java.net.SocketTimeoutException;
import java.net.UnknownHostException;
import java.security.cert.CertPathValidatorException;
import java.security.cert.CertificateExpiredException;
import java.sql.Connection;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

import javax.net.ssl.SSLException;
import javax.net.ssl.SSLPeerUnverifiedException;

/**
 * Prueba de conexión por fases: configuración, DNS, túnel, TCP, TLS,
 * autenticación y base de datos. La conexión del controlador es la única
 * conexión al servidor; su socket se observa con {@link DirectTraceSocketFactory}.
 *
 * <p>Los registros usan la etiqueta {@value #TAG} y nunca incluyen usuario,
 * contraseña, claves ni cadenas de conexión.</p>
 */
final class DirectConnectionProbe {
    static final String TAG = "DBMS-Conexion";

    /** Resultado de clasificar un error en la fase donde ocurrió. */
    static final class Failure {
        final String phase;
        final String message;

        Failure(String phase, String message) {
            this.phase = phase;
            this.message = message;
        }
    }

    private final JSONObject config;
    private final boolean debugLogs;
    private final BridgeArray steps = new BridgeArray();
    private final String type;
    private final String host;
    private final int port;
    private final boolean ssh;
    private final boolean proxy;
    private final int timeoutSecs;
    private final long startedAt = System.currentTimeMillis();
    private String resolved = "";

    private DirectConnectionProbe(JSONObject config, boolean debugLogs) {
        this.config = config;
        this.debugLogs = debugLogs;
        this.type = config.optString("dbType");
        this.host = config.optString("host").trim();
        this.port = config.optInt("port");
        this.ssh = config.optBoolean("sshEnabled", false);
        this.proxy = config.optBoolean("proxyEnabled", false);
        this.timeoutSecs = Math.max(1, config.optInt("connectTimeoutSecs", 10));
    }

    static BridgeObject test(JSONObject config, boolean debugLogs) {
        return new DirectConnectionProbe(config, debugLogs).run();
    }

    private boolean relational() {
        return "postgres".equals(type) || "mysql".equals(type) || "sqlserver".equals(type);
    }

    private String transport() {
        return ssh ? (proxy ? "ssh+proxy" : "ssh") : proxy ? "proxy" : "direct";
    }

    private BridgeObject run() {
        String sslMode;
        try {
            DirectConnectionValidator.validateDraft(config);
            sslMode = relational()
                    ? DirectJdbcConnectionFactory.effectiveSslMode(
                            type, config.optBoolean("ssl", false), config.optString("sslMode", "verify-full"))
                    : config.optBoolean("ssl", false) ? config.optString("sslMode", "verify-full") : "disable";
        } catch (IllegalArgumentException error) {
            log("Inicio: motor=" + type + " host=" + host + " puerto=" + port);
            step("config", "error", DirectErrors.redact(error.getMessage()), -1);
            return finish(false, null, error, sslMode(), new DirectTraceSocketFactory.Trace());
        }
        boolean customUri = !config.optString("connectionString").trim().isEmpty();
        log("Inicio: motor=" + type + " host=" + host + " puerto=" + port
                + " base=" + DirectJson.optionalDatabase(config)
                + " transporte=" + transport() + " tls=" + (sslMode.equals("disable") ? "no" : "sí")
                + " modoTLS=" + sslMode + " timeout=" + timeoutSecs + "s"
                + " contraseña=" + (config.optString("password").isEmpty() ? "ausente" : "presente")
                + (customUri ? " cadena=personalizada" : ""));

        if (customUri) {
            step("dns", "skipped", "Cadena de conexión personalizada: el controlador resuelve el servidor.", -1);
        } else {
            Failure dnsFailure = resolveFirstHop();
            if (dnsFailure != null) {
                return finish(false, dnsFailure, null, sslMode, new DirectTraceSocketFactory.Trace());
            }
        }

        DirectTraceSocketFactory.Trace trace = new DirectTraceSocketFactory.Trace();
        if (!relational()) return runNonRelational(sslMode, trace);

        Connection connection = null;
        Throwable failure = null;
        long started = System.nanoTime();
        DirectTraceSocketFactory.begin(trace);
        try {
            connection = DirectJdbcConnectionFactory.open(config, DirectJson.optionalDatabase(config), true);
        } catch (DirectSshUnknownHostKeyException unknown) {
            // S6: huella sin fijar. Se traduce en el error identificable que espera
            // Flutter, no en un paso más de la prueba (DatabaseBridge.run lo captura).
            throw unknown;
        } catch (Throwable error) {
            failure = error;
        } finally {
            DirectTraceSocketFactory.end();
        }
        long connectMs = (System.nanoTime() - started) / 1_000_000;
        try {
            Failure classified = failure == null ? null : classify(failure, trace, ssh || proxy, sslMode);
            tunnelSteps(trace, classified);
            tcpStep(trace, classified);
            if (connection == null) {
                String phase = classified.phase;
                if (phase.equals("tls")) {
                    step("tls", "error", classified.message, connectMs);
                } else if (sslMode.equals("prefer") && trace.tcpOpened
                        && (phase.equals("auth") || phase.equals("database"))) {
                    step("tls", "skipped", "Modo prefer: no se pudo confirmar si la sesión usó TLS.", -1);
                } else if (!sslMode.equals("disable") && trace.tcpOpened
                        && (phase.equals("auth") || phase.equals("database"))) {
                    step("tls", "ok", "Negociación TLS completada (modo " + sslMode + ").", -1);
                } else {
                    tlsNotReached(sslMode, trace.tcpOpened && !isBeforeTls(phase));
                }
                if (phase.equals("auth")) {
                    step("auth", "error", classified.message, connectMs);
                } else if (phase.equals("database")) {
                    step("auth", "ok", "Credenciales aceptadas por el servidor.", -1);
                } else {
                    step("auth", "skipped", "No alcanzada.", -1);
                }
                if (phase.equals("database")) {
                    step("database", "error", classified.message, connectMs);
                } else {
                    step("database", "skipped", "No alcanzada.", -1);
                }
                if (!isKnownPhase(phase)) step(phase, "error", classified.message, connectMs);
                return finish(false, classified, failure, sslMode, trace);
            }
            return describeConnection(connection, sslMode, trace, connectMs);
        } finally {
            if (connection != null) {
                try {
                    connection.close();
                } catch (Exception ignored) {}
            }
        }
    }

    /** @return el fallo de resolución, o {@code null} si el primer salto se resolvió. */
    private Failure resolveFirstHop() {
        String hopHost = ssh ? (proxy ? config.optString("proxyHost") : config.optString("sshHost"))
                : proxy ? config.optString("proxyHost") : host;
        String hopLabel = ssh ? (proxy ? "proxy HTTP del salto SSH" : "servidor SSH") : proxy ? "proxy HTTP" : "servidor";
        long started = System.nanoTime();
        try {
            InetAddress[] addresses = InetAddress.getAllByName(hopHost.trim());
            long ms = (System.nanoTime() - started) / 1_000_000;
            List<String> values = new ArrayList<>();
            for (InetAddress address : addresses) values.add(address.getHostAddress());
            resolved = String.join(", ", values);
            String note = ssh ? " La base " + host + " se resuelve desde el servidor SSH."
                    : proxy ? " La base " + host + " se resuelve desde el proxy." : "";
            step("dns", "ok", "DNS OK (" + hopLabel + "): " + hopHost.trim() + " → " + resolved + "." + note, ms);
            return null;
        } catch (UnknownHostException error) {
            Failure failure = new Failure("dns", "ERROR DNS: no se pudo resolver " + hopHost.trim()
                    + ". Revisa el nombre, la conexión a Internet o el DNS privado/VPN del dispositivo.");
            step("dns", "error", failure.message, (System.nanoTime() - started) / 1_000_000);
            return failure;
        } catch (SecurityException error) {
            Failure failure = new Failure("android", "Android bloqueó el acceso a red: "
                    + DirectErrors.redact(error.getMessage()));
            step("android", "error", failure.message, -1);
            return failure;
        }
    }

    private void tunnelSteps(DirectTraceSocketFactory.Trace trace, Failure failure) {
        if (ssh) {
            if (failure != null && failure.phase.equals("ssh")) {
                step("ssh", "error", failure.message, -1);
            } else if (!trace.tunnel.isEmpty()) {
                // Desde S6 el túnel solo llega a abrirse con la huella fijada y
                // verificada: sin ella, connectSsh aborta antes con
                // DirectSshUnknownHostKeyException (huella sin fijar, ver arriba).
                step("ssh", "ok", trace.tunnel + ". Huella verificada.", -1);
            }
        }
        if (proxy && !ssh) {
            if (!trace.tunnelError.isEmpty()) {
                step("proxy", "error", "ERROR PROXY: " + trace.tunnelError, -1);
            } else if (!trace.tunnel.isEmpty()) {
                step("proxy", "ok", trace.tunnel + ".", -1);
            }
        }
    }

    private void tcpStep(DirectTraceSocketFactory.Trace trace, Failure failure) {
        String target = ssh || proxy ? "túnel local " : "";
        if (trace.attempts == 0) {
            step("tcp", "skipped", "No alcanzado: el controlador no abrió el socket.", -1);
        } else if (trace.tcpOpened) {
            step("tcp", "ok", "TCP OK: " + target + trace.remote + " abierto.", trace.connectMs);
        } else {
            step("tcp", "error", failure != null && failure.phase.equals("tcp") ? failure.message
                    : "ERROR TCP " + trace.remote + ": " + trace.tcpError, trace.connectMs);
        }
    }

    private void tlsNotReached(String sslMode, boolean tcpOk) {
        if (sslMode.equals("disable")) {
            step("tls", "skipped", "TLS desactivado por configuración." + plaintextLeg(), -1);
        } else {
            step("tls", "skipped", tcpOk ? "Sin información de TLS." : "No alcanzado.", -1);
        }
    }

    private BridgeObject describeConnection(
            Connection connection,
            String sslMode,
            DirectTraceSocketFactory.Trace trace,
            long connectMs) {
        String[] tls = tlsStatus(connection);
        if (sslMode.equals("disable")) {
            step("tls", "skipped", "TLS desactivado por configuración." + plaintextLeg(), -1);
        } else if (tls == null) {
            step("tls", "warning", "No se pudo consultar el estado TLS de la sesión (modo " + sslMode + ").", -1);
        } else if (!tls[0].isEmpty()) {
            boolean customCa = !config.optString("sslRootCert").trim().isEmpty();
            // MariaDB Connector/J acepta un certificado no emitido por una CA de Android si el
            // servidor (MariaDB 11.4+) demuestra su huella con la contraseña; no es verificación por CA.
            String authority = customCa ? " con la CA configurada"
                    : "mysql".equals(type) ? " por el controlador (CA de Android o huella validada con la contraseña)"
                    : " con las CA de Android";
            String verified = sslMode.equals("verify-full") ? " Certificado y nombre verificados" + authority + "."
                    : sslMode.equals("verify-ca") ? " Certificado verificado" + authority + "; nombre sin verificar."
                    : " Certificado sin verificar (modo " + sslMode + ").";
            step("tls", sslMode.startsWith("verify") ? "ok" : "warning",
                    "TLS OK: " + tls[0] + (tls[1].isEmpty() ? "" : " · " + tls[1]) + "." + verified, -1);
        } else {
            step("tls", "warning", sslMode.equals("prefer")
                    ? "El servidor no admite TLS: el modo prefer continuó sin TLS." + plaintextLeg()
                    : "La sesión no informa cifrado TLS.", -1);
        }
        String user = scalar(connection, "postgres".equals(type) ? "SELECT current_user"
                : "mysql".equals(type) ? "SELECT CURRENT_USER()" : "SELECT SYSTEM_USER");
        step("auth", "ok", "Autenticación OK" + (user == null ? "." : ": " + user + "."), connectMs);
        String database = scalar(connection, "postgres".equals(type) ? "SELECT current_database()"
                : "mysql".equals(type) ? "SELECT DATABASE()" : "SELECT DB_NAME()");
        step("database", "ok", database == null || database.isEmpty()
                ? "Conectado sin base predeterminada." : "Base seleccionada: " + database + ".", -1);
        boolean valid;
        String product = "";
        try {
            valid = DirectJdbcConnectionFactory.isValid(connection, type, timeoutSecs);
            product = connection.getMetaData().getDatabaseProductName() + " "
                    + connection.getMetaData().getDatabaseProductVersion();
        } catch (Exception error) {
            valid = false;
        }
        if (!valid) {
            Failure failure = new Failure("protocol", "La base no superó la comprobación de conexión.");
            step("server", "error", failure.message, -1);
            return finish(false, failure, null, sslMode, trace);
        }
        step("server", "ok", "Conexión establecida: " + product.trim() + ".", -1);
        return finish(true, null, null, sslMode, trace)
                .put("serverVersion", product.trim())
                .put("database", database == null ? "" : database)
                .put("tls", tls != null && !tls[0].isEmpty());
    }

    /** Qué tramo viaja en claro sin TLS: con SSH solo el que va del salto a la base. */
    private String plaintextLeg() {
        String target = host + ":" + port;
        if (ssh) {
            return " SSH cifra el tramo hasta " + config.optString("sshHost").trim() + "; de allí a " + target
                    + (isLoopback(host) ? " el tráfico no sale del servidor SSH."
                            : " viaja sin cifrar por la red del servidor SSH.");
        }
        return proxy ? " El proxy HTTP no cifra: el tráfico hasta " + target + " viaja sin cifrar."
                : " El tráfico hasta " + target + " viaja sin cifrar.";
    }

    static boolean isLoopback(String host) {
        String value = host.trim().toLowerCase(Locale.ROOT);
        return value.equals("localhost") || value.startsWith("127.") || value.equals("::1") || value.equals("[::1]");
    }

    private BridgeObject runNonRelational(String sslMode, DirectTraceSocketFactory.Trace trace) {
        long started = System.nanoTime();
        DirectTraceSocketFactory.begin(trace);
        try {
            if ("redis".equals(type)) DirectRedisConnection.test(config);
            else if ("mongodb".equals(type)) DirectMongoConnection.test(config);
            else if ("etcd".equals(type)) DirectEtcdConnection.test(config);
            else throw new IllegalArgumentException("Motor no admitido: " + type);
            step("server", "ok", "Conexión directa establecida.", (System.nanoTime() - started) / 1_000_000);
            return finish(true, null, null, sslMode, trace);
        } catch (DirectSshUnknownHostKeyException unknown) {
            throw unknown;
        } catch (Throwable error) {
            Failure failure = classify(error, trace, ssh || proxy, sslMode);
            step(failure.phase, "error", failure.message, (System.nanoTime() - started) / 1_000_000);
            return finish(false, failure, error, sslMode, trace);
        } finally {
            DirectTraceSocketFactory.end();
        }
    }

    /** Estado TLS de la sesión: {protocolo, cifrado}; protocolo vacío sin TLS; null si se desconoce. */
    private String[] tlsStatus(Connection connection) {
        try (Statement statement = connection.createStatement()) {
            statement.setQueryTimeout(timeoutSecs);
            if ("postgres".equals(type)) {
                try (ResultSet rows = statement.executeQuery(
                        "SELECT ssl, version, cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid()")) {
                    if (!rows.next()) return null;
                    return rows.getBoolean(1)
                            ? new String[]{nonNull(rows.getString(2)), nonNull(rows.getString(3))}
                            : new String[]{"", ""};
                }
            }
            if ("mysql".equals(type)) {
                String version = "";
                String cipher = "";
                try (ResultSet rows = statement.executeQuery(
                        "SHOW SESSION STATUS WHERE Variable_name IN ('Ssl_version', 'Ssl_cipher')")) {
                    while (rows.next()) {
                        if ("Ssl_version".equalsIgnoreCase(rows.getString(1))) version = nonNull(rows.getString(2));
                        else cipher = nonNull(rows.getString(2));
                    }
                }
                return new String[]{version, cipher};
            }
            try (ResultSet rows = statement.executeQuery(
                    "SELECT encrypt_option FROM sys.dm_exec_connections WHERE session_id = @@SPID")) {
                if (!rows.next()) return null;
                return "TRUE".equalsIgnoreCase(rows.getString(1)) ? new String[]{"TLS", ""} : new String[]{"", ""};
            }
        } catch (Exception error) {
            return null;
        }
    }

    private String scalar(Connection connection, String sql) {
        try (Statement statement = connection.createStatement()) {
            statement.setQueryTimeout(timeoutSecs);
            try (ResultSet rows = statement.executeQuery(sql)) {
                return rows.next() ? rows.getString(1) : null;
            }
        } catch (Exception error) {
            return null;
        }
    }

    private static String nonNull(String value) {
        return value == null ? "" : value;
    }

    private static boolean isBeforeTls(String phase) {
        return phase.equals("config") || phase.equals("dns") || phase.equals("tcp")
                || phase.equals("ssh") || phase.equals("proxy") || phase.equals("android")
                || phase.equals("driver");
    }

    private static boolean isKnownPhase(String phase) {
        return phase.equals("tls") || phase.equals("auth") || phase.equals("database")
                || phase.equals("tcp") || phase.equals("ssh") || phase.equals("proxy");
    }

    /**
     * Clasifica un error del controlador en la fase donde se produjo. Conserva
     * el mensaje original redactado para no ocultar la causa al usuario.
     */
    static Failure classify(Throwable error, DirectTraceSocketFactory.Trace trace, boolean tunnel, String sslMode) {
        List<Throwable> chain = new ArrayList<>();
        for (Throwable cause = error; cause != null && !chain.contains(cause); cause = cause.getCause()) {
            chain.add(cause);
        }
        String all = describeChain(chain).toLowerCase(Locale.ROOT);
        String detail = DirectErrors.redact(rootMessage(chain));

        for (Throwable cause : chain) {
            if (cause instanceof NoClassDefFoundError || cause instanceof NoSuchMethodError
                    || cause instanceof ClassNotFoundException || cause instanceof LinkageError) {
                return new Failure("driver", "El controlador no es compatible con esta versión de Android: "
                        + cause.getClass().getSimpleName() + ": " + DirectErrors.redact(cause.getMessage()));
            }
        }
        for (Throwable cause : chain) {
            if (cause instanceof JSchException) {
                String message = cause.getMessage() == null ? "" : cause.getMessage();
                String lower = message.toLowerCase(Locale.ROOT);
                String hint = lower.contains("auth") ? "El servidor SSH rechazó las credenciales o la clave."
                        : lower.contains("hostkey") || lower.contains("host key")
                        ? "La huella del servidor SSH no coincide con la guardada."
                        : lower.contains("timeout") || lower.contains("timed out")
                        ? "El servidor SSH no respondió a tiempo."
                        : lower.contains("unknownhost") ? "No se pudo resolver el servidor SSH."
                        : "No se pudo establecer el túnel SSH.";
                return new Failure("ssh", "ERROR SSH: " + hint + " (" + DirectErrors.redact(message) + ")");
            }
        }
        for (Throwable cause : chain) {
            String message = cause.getMessage() == null ? "" : cause.getMessage();
            if (cause instanceof SecurityException || message.contains("EACCES") || message.contains("EPERM")) {
                return new Failure("android", "Android bloqueó el socket: " + DirectErrors.redact(message)
                        + ". Revisa el permiso INTERNET, restricciones de datos o VPN.");
            }
        }
        if (error instanceof IllegalArgumentException) {
            return new Failure("config", "ERROR DE CONFIGURACIÓN: " + DirectErrors.redact(error.getMessage()));
        }
        for (Throwable cause : chain) {
            if (cause instanceof UnknownHostException) {
                return new Failure("dns", "ERROR DNS: no se pudo resolver " + DirectErrors.redact(cause.getMessage()) + ".");
            }
        }
        if (all.contains("does not support ssl") || all.contains("no soporta ssl")
                || all.contains("ssl not enabled in the server")) {
            return new Failure("tls", "ERROR TLS: el servidor no admite TLS y el modo «" + sslMode
                    + "» lo exige. Si la red es de confianza elige «Desactivado»"
                    + " (o «Preferir» en PostgreSQL), o conecta mediante un túnel SSH. (" + detail + ")");
        }
        for (Throwable cause : chain) {
            if (cause instanceof CertificateExpiredException) {
                return new Failure("tls", "ERROR TLS: el certificado del servidor caducó. (" + detail + ")");
            }
        }
        for (Throwable cause : chain) {
            if (cause instanceof SSLPeerUnverifiedException) {
                return new Failure("tls", hostnameMismatch(detail, tunnel));
            }
        }
        if (all.contains("hostnameverifier") || all.contains("hostname") && all.contains("verif")
                || all.contains("no subject alternative") || all.contains("doesn't match")) {
            return new Failure("tls", hostnameMismatch(detail, tunnel));
        }
        for (Throwable cause : chain) {
            if (cause instanceof CertPathValidatorException || all.contains("trust anchor")
                    || all.contains("pkix") || all.contains("certificate_unknown")
                    || all.contains("self signed") || all.contains("self-signed")) {
                return new Failure("tls", "ERROR TLS: certificate_unknown. Android no confía en la autoridad"
                        + " que emitió el certificado del servidor. Usa un certificado de una CA reconocida o"
                        + " configura el certificado CA del servidor;"
                        + " «require» cifra sin verificar la identidad y solo debe usarse conociendo el riesgo. ("
                        + detail + ")");
            }
        }
        for (Throwable cause : chain) {
            if (cause instanceof SSLException) {
                return new Failure("tls", "ERROR TLS: falló la negociación. (" + detail + ")");
            }
        }
        SQLException sql = null;
        for (Throwable cause : chain) {
            if (cause instanceof SQLException) {
                sql = (SQLException) cause;
                break;
            }
        }
        if (sql != null) {
            String state = sql.getSQLState() == null ? "" : sql.getSQLState();
            int code = sql.getErrorCode();
            if (state.equals("3D000") || code == 1049 || code == 1044 || code == 4060) {
                return new Failure("database", "ERROR BASE DE DATOS: " + DirectErrors.redact(sql.getMessage()));
            }
            if (state.startsWith("28") || code == 1045 || code == 1130 || code == 18456
                    || all.contains("password authentication failed") || all.contains("access denied")
                    || all.contains("pg_hba.conf")) {
                return new Failure("auth", "ERROR AUTH: " + DirectErrors.redact(sql.getMessage()));
            }
            if (code == 1129) {
                return new Failure("auth", "ERROR AUTH: el servidor bloqueó esta IP por errores de conexión"
                        + " repetidos (" + DirectErrors.redact(sql.getMessage()) + ")");
            }
        }
        if (!trace.tcpOpened) {
            for (Throwable cause : chain) {
                if (cause instanceof SocketTimeoutException) {
                    return new Failure("tcp", "ERROR TCP " + trace.remote + ": connection timed out. Sin respuesta:"
                            + " firewall, red móvil/Wi-Fi, IP o puerto incorrectos, o servidor caído. (" + detail + ")");
                }
                if (cause instanceof ConnectException) {
                    return new Failure("tcp", "ERROR TCP " + trace.remote + ": conexión rechazada. El puerto está"
                            + " cerrado o el servicio no escucha en esa interfaz. (" + detail + ")");
                }
                if (cause instanceof NoRouteToHostException) {
                    return new Failure("tcp", "ERROR TCP " + trace.remote + ": sin ruta hacia el servidor. (" + detail + ")");
                }
                if (cause instanceof SocketException && trace.attempts > 0) {
                    return new Failure("tcp", "ERROR TCP " + trace.remote + ": " + detail);
                }
            }
        }
        if (tunnel && !trace.tunnelError.isEmpty()) {
            return new Failure("proxy", "ERROR PROXY: " + trace.tunnelError);
        }
        for (Throwable cause : chain) {
            if (cause instanceof EOFException || cause instanceof SocketException
                    || all.contains("unexpected end") || all.contains("end of stream")) {
                return new Failure("protocol", tunnel
                        ? "ERROR TÚNEL: el túnel no pudo abrir el canal hacia " + "la base. Comprueba host y puerto"
                        + " remotos y que el salto permita reenvío TCP. (" + detail + ")"
                        : "ERROR PROTOCOLO: el servidor cerró la conexión durante la negociación. ¿Puerto correcto?"
                        + " (" + detail + ")");
            }
            if (cause instanceof SocketTimeoutException) {
                return new Failure("protocol", "ERROR PROTOCOLO: el servidor no respondió durante la negociación."
                        + " (" + detail + ")");
            }
        }
        return new Failure("protocol", "ERROR: " + DirectErrors.friendlyMessage(error));
    }

    private static String hostnameMismatch(String detail, boolean tunnel) {
        return "ERROR TLS: el nombre del servidor no coincide con el certificado (verify-full)."
                + " Usa el nombre que figura en el certificado o «verify-ca»."
                + (tunnel ? " Con túnel, MySQL/MariaDB verifica el extremo local 127.0.0.1; usa «verify-ca»." : "")
                + " (" + detail + ")";
    }

    private static String rootMessage(List<Throwable> chain) {
        for (int i = chain.size() - 1; i >= 0; i--) {
            String message = chain.get(i).getMessage();
            if (message != null && !message.isEmpty()) {
                return chain.get(i).getClass().getSimpleName() + ": " + message;
            }
        }
        return chain.isEmpty() ? "" : chain.get(0).getClass().getSimpleName();
    }

    private static String describeChain(List<Throwable> chain) {
        StringBuilder text = new StringBuilder();
        for (Throwable cause : chain) {
            text.append(cause.getClass().getName()).append(": ").append(cause.getMessage()).append('\n');
        }
        return text.toString();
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

    private String sslMode() {
        return config.optBoolean("ssl", false) ? config.optString("sslMode", "verify-full") : "disable";
    }

    private BridgeObject finish(
            boolean ok,
            Failure failure,
            Throwable error,
            String sslMode,
            DirectTraceSocketFactory.Trace trace) {
        long finished = System.currentTimeMillis();
        SimpleDateFormat clock = new SimpleDateFormat("HH:mm:ss.SSS", Locale.ROOT);
        String summary = "Resumen: motor=" + type + " host=" + host + " puerto=" + port
                + " dns=" + (resolved.isEmpty() ? "-" : resolved)
                + " transporte=" + transport()
                + " tls=" + (sslMode.equals("disable") ? "desactivado" : "activado") + " modo=" + sslMode
                + " inicio=" + clock.format(new Date(startedAt))
                + (ok ? " fin=" : " fallo=") + clock.format(new Date(finished))
                + " timeout=" + timeoutSecs + "s"
                + " tcpAbierto=" + trace.tcpOpened
                + " tlsIniciado=" + (!sslMode.equals("disable") && trace.tcpOpened)
                + " autenticación=" + reached("auth")
                + " base=" + reached("database")
                + " resultado=" + (ok ? "OK" : failure == null ? "ERROR" : "ERROR " + failure.phase)
                + (error == null ? "" : " excepción=" + error.getClass().getName()
                        + " causa=" + DirectErrors.redact(rootMessage(chainOf(error))));
        log(summary);
        if (error != null && debugLogs) logChain(error);
        String message = ok ? "Conexión establecida." : failure != null ? failure.message : firstError();
        return new BridgeObject()
                .put("ok", ok)
                .put("message", message)
                .put("phase", failure == null ? (ok ? "" : "error") : failure.phase)
                .put("steps", steps)
                .put("elapsedMs", finished - startedAt);
    }

    private String reached(String phase) {
        for (int i = 0; i < steps.length(); i++) {
            JSONObject step = steps.optJSONObject(i);
            if (step != null && phase.equals(step.optString("phase"))) {
                String status = step.optString("status");
                return status.equals("ok") ? "OK" : status.equals("skipped") ? "no" : status;
            }
        }
        return "no";
    }

    private String firstError() {
        for (int i = 0; i < steps.length(); i++) {
            JSONObject step = steps.optJSONObject(i);
            if (step != null && "error".equals(step.optString("status"))) return step.optString("message");
        }
        return "Error de conexión.";
    }

    private static List<Throwable> chainOf(Throwable error) {
        List<Throwable> chain = new ArrayList<>();
        for (Throwable cause = error; cause != null && !chain.contains(cause); cause = cause.getCause()) chain.add(cause);
        return chain;
    }

    /** Traza completa sin mensajes sin redactar; solo en compilaciones depurables. */
    private void logChain(Throwable error) {
        int index = 0;
        for (Throwable cause : chainOf(error)) {
            StringBuilder text = new StringBuilder()
                    .append(index++ == 0 ? "Excepción: " : "Causada por: ")
                    .append(cause.getClass().getName()).append(": ")
                    .append(DirectErrors.redact(cause.getMessage()));
            StackTraceElement[] frames = cause.getStackTrace();
            for (int i = 0; i < Math.min(frames.length, 40); i++) text.append("\n    at ").append(frames[i]);
            if (frames.length > 40) text.append("\n    ... ").append(frames.length - 40).append(" más");
            Log.w(TAG, text.toString());
        }
    }

    private static void log(String line) {
        try {
            Log.i(TAG, line);
        } catch (RuntimeException ignored) {
            // Pruebas JVM sin implementación de android.util.Log.
        }
    }
}
