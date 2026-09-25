package dev.aryel.dbms.database;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManagerFactory;

/**
 * Saludo mínimo del protocolo de la base a través del túnel, terminado de forma
 * ordenada para que el servidor no lo registre como conexión interrumpida. Nunca
 * envía las credenciales de la conexión.
 *
 * <ul>
 * <li>PostgreSQL: {@code SSLRequest}; con «N» se cierra sin más datos y con «S» se
 * completa la negociación TLS y se cierra con {@code close_notify}. PostgreSQL no
 * registra un cierre sin paquete de inicio.</li>
 * <li>MySQL/MariaDB: el servidor habla primero y cuenta el cierre tras el saludo
 * como error de protocolo ({@code max_connect_errors}). Se completa la
 * autenticación con el usuario inexistente {@value #PROBE_USER} y sin contraseña:
 * un rechazo de acceso no bloquea el equipo.</li>
 * </ul>
 */
final class DirectProtocolGreeting {
    static final String PROBE_USER = "dbms_prueba_tunel";
    private static final int CLIENT_LONG_PASSWORD = 0x1;
    private static final int CLIENT_PROTOCOL_41 = 0x200;
    private static final int CLIENT_TRANSACTIONS = 0x2000;
    private static final int CLIENT_SECURE_CONNECTION = 0x8000;
    private static final int CLIENT_PLUGIN_AUTH = 0x80000;

    /** Estado del paso ({@code ok}, {@code warning}) y mensaje para el informe. */
    static final class Result {
        final String status;
        final String message;

        Result(String status, String message) {
            this.status = status;
            this.message = message;
        }
    }

    private DirectProtocolGreeting() {}

    static boolean supports(String type) {
        return "postgres".equals(type) || "mysql".equals(type);
    }

    static Result run(String type, Socket socket, JSONObject config) throws Exception {
        if ("postgres".equals(type)) return postgres(socket, config);
        if ("mysql".equals(type)) return mysql(socket);
        throw new IllegalArgumentException("Motor sin saludo de protocolo: " + type);
    }

    private static Result postgres(Socket socket, JSONObject config) throws Exception {
        OutputStream output = socket.getOutputStream();
        // SSLRequest: longitud 8 y código 80877103.
        output.write(new byte[]{0, 0, 0, 8, 0x04, (byte) 0xD2, 0x16, 0x2F});
        output.flush();
        int answer = socket.getInputStream().read();
        if (answer == 'N') {
            return new Result("ok", "PostgreSQL respondió sin TLS disponible; cierre ordenado sin iniciar sesión.");
        }
        if (answer != 'S') {
            return new Result("warning", answer < 0
                    ? "El servicio cerró la conexión sin responder: ¿es PostgreSQL?"
                    : String.format(Locale.ROOT, "El servicio no respondió como PostgreSQL (byte 0x%02X).", answer));
        }
        String host = config.optString("host").trim();
        try (SSLSocket tls = (SSLSocket) tlsFactory(config).createSocket(socket, host, config.optInt("port"), false)) {
            tls.startHandshake();
            return new Result("ok", "PostgreSQL admite TLS (" + tls.getSession().getProtocol()
                    + "); negociación completada y cerrada con close_notify, sin iniciar sesión.");
        } catch (IOException error) {
            return new Result("warning", "PostgreSQL admite TLS, pero su certificado no se pudo validar con "
                    + (config.optString("sslRootCert").trim().isEmpty() ? "las CA de Android" : "la CA configurada")
                    + "; el servidor puede registrar la negociación fallida. ("
                    + DirectErrors.redact(error.getMessage()) + ")");
        }
    }

    private static SSLSocketFactory tlsFactory(JSONObject config) throws Exception {
        String pem = config.optString("sslRootCert").trim();
        if (pem.isEmpty()) return (SSLSocketFactory) SSLSocketFactory.getDefault();
        TrustManagerFactory trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        trust.init(DirectPemSslFactory.trustStore(pem));
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(null, trust.getTrustManagers(), null);
        return context.getSocketFactory();
    }

    private static Result mysql(Socket socket) throws IOException {
        InputStream input = socket.getInputStream();
        OutputStream output = socket.getOutputStream();
        Packet greeting = Packet.read(input);
        if (greeting.first() == 0xFF) {
            return new Result("warning", "MySQL/MariaDB rechazó la conexión desde el servidor SSH: " + greeting.error());
        }
        if (greeting.first() != 10) {
            return new Result("warning", String.format(Locale.ROOT,
                    "El servicio no respondió como MySQL/MariaDB (protocolo %d).", greeting.first()));
        }
        byte[] data = greeting.payload;
        int end = 1;
        while (end < data.length && data[end] != 0) end++;
        String version = new String(data, 1, end - 1, StandardCharsets.US_ASCII);
        // MariaDB antepone «5.5.5-» por compatibilidad con clientes antiguos.
        if (version.startsWith("5.5.5-") && version.contains("MariaDB")) version = version.substring(6);
        int position = end + 1 + 4 + 8 + 1;
        if (position + 2 > data.length) throw new EOFException("Saludo MySQL incompleto");
        int capabilities = (data[position] & 0xFF) | (data[position + 1] & 0xFF) << 8;
        position += 2 + 1 + 2;
        if (position + 2 <= data.length) {
            capabilities |= ((data[position] & 0xFF) | (data[position + 1] & 0xFF) << 8) << 16;
        }
        if ((capabilities & CLIENT_PROTOCOL_41) == 0) {
            return new Result("warning", "Servidor " + version + " con protocolo anterior a 4.1: se cierra tras el saludo.");
        }
        handshakeResponse(output, greeting.sequence + 1, capabilities);
        for (int round = 0; round < 6; round++) {
            Packet reply = Packet.read(input);
            int next = reply.sequence + 1;
            switch (reply.first()) {
                case 0x00:
                    // COM_QUIT: cierre ordenado de la sesión.
                    Packet.write(output, 0, new byte[]{0x01});
                    return new Result("warning", "MySQL/MariaDB " + version + " aceptó el usuario inexistente «"
                            + PROBE_USER + "» sin contraseña: revisa si existe una cuenta anónima. Sesión cerrada con COM_QUIT.");
                case 0xFF:
                    return mysqlRejected(version, reply);
                case 0xFE:
                    // Cambio de método de autenticación: respuesta vacía, equivalente a sin contraseña.
                    Packet.write(output, next, new byte[0]);
                    break;
                case 0x01:
                    if (reply.payload.length > 1 && reply.payload[1] == 0x04) {
                        Packet.write(output, next, new byte[]{0});
                    } else if (reply.payload.length <= 1 || reply.payload[1] != 0x03) {
                        return new Result("warning", "MySQL/MariaDB " + version
                                + " pidió un paso de autenticación no previsto; conexión cerrada.");
                    }
                    break;
                default:
                    return new Result("warning", "MySQL/MariaDB " + version
                            + " respondió de forma inesperada durante la autenticación; conexión cerrada.");
            }
        }
        return new Result("warning", "MySQL/MariaDB " + version + " no terminó la autenticación; conexión cerrada.");
    }

    private static Result mysqlRejected(String version, Packet reply) {
        int code = reply.errorCode();
        if (code == 1045) {
            return new Result("ok", "MySQL/MariaDB " + version + " completó el saludo y rechazó el usuario de prueba «"
                    + PROBE_USER + "», como se esperaba; el servidor cerró la sesión. Un acceso denegado no cuenta"
                    + " para max_connect_errors.");
        }
        if (code == 3159) {
            return new Result("ok", "MySQL " + version + " completó el saludo y exige TLS"
                    + " (require_secure_transport); el servidor cerró la sesión.");
        }
        return new Result("warning", "MySQL/MariaDB " + version + " completó el saludo con el error " + reply.error());
    }

    private static void handshakeResponse(OutputStream output, int sequence, int serverCapabilities)
            throws IOException {
        boolean pluginAuth = (serverCapabilities & CLIENT_PLUGIN_AUTH) != 0;
        int capabilities = CLIENT_LONG_PASSWORD | CLIENT_PROTOCOL_41 | CLIENT_TRANSACTIONS
                | CLIENT_SECURE_CONNECTION | (pluginAuth ? CLIENT_PLUGIN_AUTH : 0);
        ByteArrayOutputStream payload = new ByteArrayOutputStream();
        writeInt(payload, capabilities);
        writeInt(payload, 16 * 1024 * 1024);
        payload.write(33); // utf8_general_ci
        payload.write(new byte[23], 0, 23);
        byte[] user = PROBE_USER.getBytes(StandardCharsets.US_ASCII);
        payload.write(user, 0, user.length);
        payload.write(0);
        payload.write(0); // Respuesta de autenticación vacía: sin contraseña.
        if (pluginAuth) {
            byte[] plugin = "mysql_native_password".getBytes(StandardCharsets.US_ASCII);
            payload.write(plugin, 0, plugin.length);
            payload.write(0);
        }
        Packet.write(output, sequence, payload.toByteArray());
    }

    private static void writeInt(ByteArrayOutputStream output, int value) {
        for (int shift = 0; shift < 32; shift += 8) output.write((value >>> shift) & 0xFF);
    }

    /** Paquete del protocolo MySQL: longitud de 3 bytes, secuencia y contenido. */
    private static final class Packet {
        final int sequence;
        final byte[] payload;

        private Packet(int sequence, byte[] payload) {
            this.sequence = sequence;
            this.payload = payload;
        }

        static Packet read(InputStream input) throws IOException {
            byte[] header = readFully(input, 4);
            int length = (header[0] & 0xFF) | (header[1] & 0xFF) << 8 | (header[2] & 0xFF) << 16;
            if (length == 0 || length > 64 * 1024) throw new IOException("Paquete MySQL de tamaño no válido: " + length);
            return new Packet(header[3] & 0xFF, readFully(input, length));
        }

        static void write(OutputStream output, int sequence, byte[] payload) throws IOException {
            byte[] packet = new byte[payload.length + 4];
            packet[0] = (byte) payload.length;
            packet[1] = (byte) (payload.length >>> 8);
            packet[2] = (byte) (payload.length >>> 16);
            packet[3] = (byte) sequence;
            System.arraycopy(payload, 0, packet, 4, payload.length);
            output.write(packet);
            output.flush();
        }

        int first() {
            return payload[0] & 0xFF;
        }

        int errorCode() {
            return payload.length < 3 ? -1 : (payload[1] & 0xFF) | (payload[2] & 0xFF) << 8;
        }

        String error() {
            int start = payload.length > 3 && payload[3] == '#' ? 9 : 3;
            String message = start < payload.length
                    ? new String(payload, start, payload.length - start, StandardCharsets.UTF_8) : "";
            return errorCode() + " " + DirectErrors.redact(message);
        }

        private static byte[] readFully(InputStream input, int length) throws IOException {
            byte[] buffer = new byte[length];
            int offset = 0;
            while (offset < length) {
                int read = input.read(buffer, offset, length - offset);
                if (read < 0) throw new EOFException("El servidor cerró la conexión durante el saludo");
                offset += read;
            }
            return buffer;
        }
    }
}
