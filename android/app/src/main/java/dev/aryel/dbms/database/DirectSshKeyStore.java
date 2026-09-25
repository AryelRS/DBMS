/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import android.content.Context;
import android.content.SharedPreferences;

import com.jcraft.jsch.JSch;
import com.jcraft.jsch.KeyPair;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;

/** Guarda claves privadas SSH reutilizables en la bóveda cifrada con Android Keystore. */
final class DirectSshKeyStore {
    private static final String PREFERENCES = "dbx_direct_ssh_keys";
    private static final String IDS = "key_ids";
    private static final String VAULT_PREFIX = "direct.ssh.key.";

    private final Context context;
    private final SecureVaultStore vault;

    DirectSshKeyStore(Context context) {
        this.context = context.getApplicationContext();
        this.vault = new SecureVaultStore(this.context);
    }

    private SharedPreferences preferences() {
        return context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE);
    }

    List<JSONObject> all() throws Exception {
        List<JSONObject> values = new ArrayList<>();
        for (String id : preferences().getStringSet(IDS, Collections.emptySet())) {
            JSONObject value = get(id);
            if (value != null) values.add(value);
        }
        values.sort((left, right) -> left.optString("name").compareToIgnoreCase(right.optString("name")));
        return values;
    }

    JSONObject get(String id) throws Exception {
        String raw = vault.get(VAULT_PREFIX + id);
        return raw == null ? null : new JSONObject(raw);
    }

    JSONObject save(JSONObject incoming) throws Exception {
        String id = incoming.optString("id", "").trim();
        if (id.isEmpty()) id = UUID.randomUUID().toString();
        JSONObject existing = get(id);
        JSONObject merged = existing == null ? new JSONObject() : new JSONObject(existing.toString());
        boolean replacesPrivateKey = !incoming.optString("privateKey").isEmpty();
        JSONArray names = incoming.names();
        if (names != null) {
            for (int index = 0; index < names.length(); index++) {
                String name = names.getString(index);
                Object value = incoming.get(name);
                // La pantalla no recibe secretos guardados; una cadena vacía conserva el valor cifrado anterior.
                if (isSecret(name) && value instanceof String && ((String) value).isEmpty() && existing != null
                        && (!name.equals("privateKeyPassphrase") || !replacesPrivateKey)) continue;
                merged.put(name, value);
            }
        }
        if (replacesPrivateKey && incoming.optString("privateKeyPassphrase").isEmpty()) {
            merged.remove("privateKeyPassphrase");
        }
        merged.put("id", id);
        String name = DirectJson.required(merged.optString("name"), "Nombre de la clave SSH");
        String privateKey = DirectJson.required(merged.optString("privateKey"), "Clave privada SSH");
        KeyMetadata metadata = inspect(privateKey, merged.optString("privateKeyPassphrase"));
        merged.put("name", name);
        merged.put("keyType", metadata.keyType);
        merged.put("fingerprint", metadata.fingerprint);
        vault.put(VAULT_PREFIX + id, merged.toString());

        Set<String> ids = new LinkedHashSet<>(preferences().getStringSet(IDS, Collections.emptySet()));
        ids.add(id);
        if (!preferences().edit().putStringSet(IDS, ids).commit()) {
            throw new IllegalStateException("No se pudo actualizar el índice de claves SSH");
        }
        return merged;
    }

    JSONObject saveLegacy(String profileId, String name, String privateKey, String passphrase) throws Exception {
        String id = "legacy-" + profileId;
        JSONObject existing = get(id);
        if (existing != null) return existing;
        return save(new JSONObject()
                .put("id", id)
                .put("name", name)
                .put("privateKey", privateKey)
                .put("privateKeyPassphrase", passphrase));
    }

    /**
     * Genera un par de claves en el dispositivo. La clave privada solo se guarda
     * cifrada en la bóveda y nunca se devuelve a Flutter; la pública sí, para
     * instalarla en el servidor.
     */
    JSONObject generate(String name, String algorithm) throws Exception {
        String label = DirectJson.required(name, "Nombre de la clave SSH").trim();
        int type;
        int size;
        if ("rsa".equals(algorithm)) {
            type = KeyPair.RSA;
            size = 3072;
        } else if ("ed25519".equals(algorithm) || algorithm == null || algorithm.isEmpty()) {
            type = KeyPair.ED25519;
            size = 256;
        } else {
            throw new IllegalArgumentException("Algoritmo de clave SSH no admitido: " + algorithm);
        }
        KeyPair pair = KeyPair.genKeyPair(new JSch(), type, size);
        try {
            ByteArrayOutputStream privateKey = new ByteArrayOutputStream();
            // Formato OpenSSH v1 sin frase: la bóveda Keystore ya cifra el contenido.
            pair.writeOpenSSHv1PrivateKey(privateKey, null);
            JSONObject saved = save(new JSONObject()
                    .put("name", label)
                    .put("privateKey", new String(privateKey.toByteArray(), StandardCharsets.UTF_8))
                    .put("generated", true)
                    .put("comment", comment(label)));
            return saved;
        } finally {
            pair.dispose();
        }
    }

    /** Comentario seguro para authorized_keys: sin espacios ni comillas. */
    static String comment(String name) {
        String safe = name.replaceAll("[^A-Za-z0-9._-]", "-").replaceAll("-{2,}", "-");
        if (safe.length() > 40) safe = safe.substring(0, 40);
        return "dbms-" + safe + "-" + new SimpleDateFormat("yyyyMMdd", Locale.ROOT).format(new Date());
    }

    boolean remove(String id) {
        Set<String> ids = new LinkedHashSet<>(preferences().getStringSet(IDS, Collections.emptySet()));
        boolean existed = ids.remove(id);
        vault.remove(VAULT_PREFIX + id);
        preferences().edit().putStringSet(IDS, ids).commit();
        return existed;
    }

    static BridgeObject summary(JSONObject key) {
        String publicKey = publicKeyLine(key);
        return new BridgeObject()
                .put("id", key.optString("id"))
                .put("name", key.optString("name"))
                .put("keyType", key.optString("keyType"))
                .put("fingerprint", key.optString("fingerprint"))
                .put("generated", key.optBoolean("generated", false))
                .put("publicKey", publicKey)
                .put("authorizedKeysLine", publicKey.isEmpty() ? "" : restrictedLine(publicKey))
                .put("hasPrivateKey", !key.optString("privateKey").isEmpty())
                .put("hasPassphrase", !key.optString("privateKeyPassphrase").isEmpty())
                .put("usageCount", 0);
    }

    /** Opciones de authorized_keys que solo permiten reenvío de puertos, sin shell ni comandos. */
    static final String TUNNEL_ONLY_OPTIONS = "restrict,port-forwarding,command=\"/bin/false\"";

    static String restrictedLine(String publicKey) {
        return TUNNEL_ONLY_OPTIONS + " " + publicKey;
    }

    /** Clave pública OpenSSH («tipo base64 comentario») derivada de la privada guardada. */
    static String publicKeyLine(JSONObject key) {
        String privateKey = key.optString("privateKey");
        if (privateKey.isEmpty()) return "";
        KeyPair pair = null;
        try {
            pair = KeyPair.load(new JSch(), privateKey.getBytes(StandardCharsets.UTF_8), null);
            String passphrase = key.optString("privateKeyPassphrase");
            if (pair.isEncrypted() && (passphrase.isEmpty() || !pair.decrypt(passphrase))) return "";
            String comment = key.optString("comment");
            if (comment.isEmpty()) comment = comment(key.optString("name", "clave"));
            return pair.getKeyTypeString() + " "
                    + Base64.getEncoder().encodeToString(pair.getPublicKeyBlob()) + " " + comment;
        } catch (Exception error) {
            return "";
        } finally {
            if (pair != null) pair.dispose();
        }
    }

    static KeyMetadata inspect(String privateKey, String passphrase) {
        if (privateKey.getBytes(StandardCharsets.UTF_8).length > 256 * 1024) {
            throw new IllegalArgumentException("El archivo de clave privada SSH no puede superar 256 KB");
        }
        KeyPair pair = null;
        try {
            pair = KeyPair.load(new JSch(), privateKey.getBytes(StandardCharsets.UTF_8), null);
            if (pair.isEncrypted() && (passphrase.isEmpty() || !pair.decrypt(passphrase))) {
                throw new IllegalArgumentException("La contraseña de la clave privada SSH es incorrecta o falta");
            }
            byte[] publicKey = pair.getPublicKeyBlob();
            if (publicKey == null || publicKey.length == 0) {
                throw new IllegalArgumentException("No se pudo leer la información pública de la clave SSH");
            }
            String digest = Base64.getEncoder().withoutPadding().encodeToString(
                    MessageDigest.getInstance("SHA-256").digest(publicKey));
            return new KeyMetadata(pair.getKeyTypeString(), "SHA256:" + digest);
        } catch (IllegalArgumentException error) {
            throw error;
        } catch (Exception error) {
            throw new IllegalArgumentException("No se pudo interpretar la clave SSH; usa OpenSSH o PEM", error);
        } finally {
            if (pair != null) pair.dispose();
        }
    }

    private static boolean isSecret(String name) {
        return name.equals("privateKey") || name.equals("privateKeyPassphrase");
    }

    static final class KeyMetadata {
        final String keyType;
        final String fingerprint;

        KeyMetadata(String keyType, String fingerprint) {
            this.keyType = keyType;
            this.fingerprint = fingerprint;
        }
    }
}
