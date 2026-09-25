package dev.aryel.dbms.database;

import com.jcraft.jsch.ChannelExec;
import com.jcraft.jsch.JSch;
import com.jcraft.jsch.Session;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/**
 * Instala o retira una clave pública en {@code ~/.ssh/authorized_keys} usando un
 * salto con contraseña, como ssh-copy-id. Exige la huella fijada del servidor para
 * no entregar la contraseña a un equipo suplantado.
 */
final class DirectSshKeyInstaller {
    private static final String MARKER = "DBMS_OK";

    private DirectSshKeyInstaller() {}

    static BridgeObject apply(JSONObject profile, String authorizedLine, boolean remove, int timeoutMillis)
            throws Exception {
        if (!"password".equals(profile.optString("authMethod", "password"))) {
            throw new IllegalArgumentException("Para instalar la clave usa un salto que se autentique con contraseña");
        }
        String fingerprint = profile.optString("hostKeyFingerprint").trim();
        if (fingerprint.isEmpty()) {
            throw new IllegalArgumentException("Fija la huella SHA256 del servidor en el salto antes de instalar la clave");
        }
        String command = command(authorizedLine, remove);
        Session session = new JSch().getSession(
                DirectJson.required(profile.optString("username"), "Usuario SSH"),
                DirectJson.required(profile.optString("host"), "Servidor SSH"),
                profile.optInt("port", 22));
        session.setPassword(profile.optString("password"));
        session.setConfig("PreferredAuthentications", "password,keyboard-interactive");
        session.setHostKeyRepository(DirectTransport.pinnedRepository(fingerprint));
        session.setConfig("StrictHostKeyChecking", "yes");
        try {
            session.connect(timeoutMillis);
            ChannelExec channel = (ChannelExec) session.openChannel("exec");
            channel.setCommand(command);
            ByteArrayOutputStream errors = new ByteArrayOutputStream();
            channel.setErrStream(errors);
            InputStream output = channel.getInputStream();
            channel.connect(timeoutMillis);
            String result = new String(readAll(output), StandardCharsets.UTF_8);
            while (!channel.isClosed()) Thread.sleep(50);
            int status = channel.getExitStatus();
            channel.disconnect();
            if (status != 0 || !result.contains(MARKER)) {
                throw new IllegalStateException("El servidor no confirmó el cambio de authorized_keys (código " + status
                        + "): " + DirectErrors.redact(errors.toString(StandardCharsets.UTF_8.name()).trim()));
            }
            return new BridgeObject()
                    .put("ok", true)
                    .put("message", remove
                            ? "Clave retirada de authorized_keys en " + session.getHost()
                            : "Clave instalada en authorized_keys de " + session.getHost() + " (solo túneles)");
        } finally {
            session.disconnect();
        }
    }

    /**
     * Orden POSIX idempotente. La línea solo contiene caracteres de una clave
     * OpenSSH y opciones propias; se valida antes de citarla entre comillas simples.
     */
    static String command(String authorizedLine, boolean remove) {
        String line = authorizedLine == null ? "" : authorizedLine.trim();
        if (!line.matches("[A-Za-z0-9+/=@._,:\"\\- ]+") || !line.matches(".*(ssh-|ecdsa-)[a-z0-9-]+ [A-Za-z0-9+/=]+ .*")) {
            throw new IllegalArgumentException("La línea de clave pública no tiene un formato OpenSSH válido");
        }
        String[] parts = line.split(" ");
        String keyBlob = "";
        for (int i = 0; i < parts.length - 1; i++) {
            if (parts[i].startsWith("ssh-") || parts[i].startsWith("ecdsa-")) keyBlob = parts[i + 1];
        }
        if (remove) {
            // Retira cualquier línea con ese material de clave, con o sin opciones.
            return "umask 077; f=\"$HOME/.ssh/authorized_keys\"; if [ -f \"$f\" ]; then "
                    + "t=$(mktemp \"$HOME/.ssh/.dbms.XXXXXX\") && { grep -vF '" + keyBlob + "' \"$f\" > \"$t\"; true; } "
                    + "&& chmod 600 \"$t\" && mv \"$t\" \"$f\"; fi && echo " + MARKER;
        }
        return "umask 077; mkdir -p \"$HOME/.ssh\" && touch \"$HOME/.ssh/authorized_keys\" && "
                + "{ grep -qxF '" + line + "' \"$HOME/.ssh/authorized_keys\" || printf '%s\\n' '" + line
                + "' >> \"$HOME/.ssh/authorized_keys\"; } && echo " + MARKER;
    }

    private static byte[] readAll(InputStream input) throws Exception {
        ByteArrayOutputStream buffer = new ByteArrayOutputStream();
        byte[] chunk = new byte[4096];
        int read;
        while ((read = input.read(chunk)) >= 0) buffer.write(chunk, 0, read);
        return buffer.toByteArray();
    }
}
