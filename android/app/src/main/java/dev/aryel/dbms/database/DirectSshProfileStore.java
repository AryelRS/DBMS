/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import android.content.Context;
import android.content.SharedPreferences;


import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.UUID;

/** Guarda perfiles SSH reutilizables sin exponer credenciales a Flutter. */
final class DirectSshProfileStore {
    private static final String PREFERENCES = "dbx_direct_ssh_profiles";
    private static final String IDS = "profile_ids";
    private static final String VAULT_PREFIX = "direct.ssh.profile.";

    private final Context context;
    private final SecureVaultStore vault;
    private final DirectSshKeyStore keys;

    DirectSshProfileStore(Context context) {
        this.context = context.getApplicationContext();
        this.vault = new SecureVaultStore(this.context);
        this.keys = new DirectSshKeyStore(this.context);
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
        if (raw == null) return null;
        JSONObject profile = new JSONObject(raw);
        // Las claves embebidas heredadas se migran al almacén independiente en la primera lectura.
        // Se conserva el identificador del salto para mantener las referencias existentes.
        if ("private-key".equals(profile.optString("authMethod"))
                && profile.optString("keyId").isEmpty()
                && !profile.optString("privateKey").isEmpty()) {
            JSONObject key = keys.saveLegacy(
                    id,
                    profile.optString("name", "SSH") + " clave",
                    profile.optString("privateKey"),
                    profile.optString("privateKeyPassphrase"));
            profile.put("keyId", key.optString("id"));
            profile.remove("privateKey");
            profile.remove("privateKeyPassphrase");
            vault.put(VAULT_PREFIX + id, profile.toString());
        }
        return profile;
    }

    JSONObject save(JSONObject incoming) throws Exception {
        String id = incoming.optString("id", "").trim();
        if (id.isEmpty()) id = UUID.randomUUID().toString();
        JSONObject merged = merge(incoming, id);
        validate(merged);
        if ("private-key".equals(merged.optString("authMethod"))
                && keys.get(merged.optString("keyId")) == null) {
            throw new IllegalArgumentException("La clave SSH seleccionada no existe; actualiza e inténtalo de nuevo");
        }
        // Al cambiar de autenticación se eliminan los secretos sin uso. Vacío conserva el valor anterior;
        // por eso la limpieza debe ocurrir después de combinar los campos.
        if ("password".equals(merged.optString("authMethod"))) {
            merged.remove("keyId");
        } else {
            merged.remove("password");
        }
        merged.remove("privateKey");
        merged.remove("privateKeyPassphrase");
        vault.put(VAULT_PREFIX + id, merged.toString());
        Set<String> ids = new LinkedHashSet<>(preferences().getStringSet(IDS, Collections.emptySet()));
        ids.add(id);
        if (!preferences().edit().putStringSet(IDS, ids).commit()) {
            throw new IllegalStateException("No se pudo actualizar el índice de perfiles SSH");
        }
        return merged;
    }

    /** Combina un borrador con el perfil guardado; un secreto vacío conserva el valor anterior. */
    private JSONObject merge(JSONObject incoming, String id) throws Exception {
        JSONObject existing = id.isEmpty() ? null : get(id);
        JSONObject merged = existing == null ? new JSONObject() : new JSONObject(existing.toString());
        JSONArray names = incoming.names();
        if (names != null) {
            for (int index = 0; index < names.length(); index++) {
                String name = names.getString(index);
                Object value = incoming.get(name);
                if (isSecret(name) && value instanceof String && ((String) value).isEmpty() && existing != null) continue;
                merged.put(name, value);
            }
        }
        merged.put("id", id);
        return merged;
    }

    /** Configuración efectiva de un borrador de salto, para probarlo sin guardarlo. */
    JSONObject tunnelConfig(JSONObject draft) throws Exception {
        JSONObject merged = merge(draft, draft.optString("id", "").trim());
        validate(merged);
        return withProfile(new JSONObject(), merged);
    }

    /**
     * Fija la huella observada tras confirmarla en Flutter (S6, confianza en el primer
     * uso). No sobrescribe una huella ya fijada que no coincida: ese caso sigue
     * fallando como antes, sin ofrecer reemplazarla desde aquí.
     */
    JSONObject pinHostKey(String id, String fingerprint) throws Exception {
        JSONObject profile = get(id);
        if (profile == null) throw new IllegalArgumentException("El salto SSH ya no existe; vuelve a probarlo");
        validatePin(profile.optString("hostKeyFingerprint"), fingerprint);
        JSONObject updated = new JSONObject(profile.toString());
        updated.put("hostKeyFingerprint", fingerprint);
        return save(updated);
    }

    /** Lógica pura de {@link #pinHostKey}, comprobable sin la bóveda ni un Context. */
    static void validatePin(String existingFingerprint, String newFingerprint) {
        String existing = existingFingerprint == null ? "" : existingFingerprint.trim();
        String candidate = newFingerprint == null ? "" : newFingerprint.trim();
        if (candidate.isEmpty()) {
            throw new IllegalArgumentException("La huella SHA256 a fijar no puede estar vacía");
        }
        if (!existing.isEmpty() && !existing.equals(candidate)) {
            throw new IllegalArgumentException(
                    "El salto ya tiene una huella fijada distinta; edítala manualmente si estás seguro del cambio");
        }
    }

    boolean remove(String id) {
        Set<String> ids = new LinkedHashSet<>(preferences().getStringSet(IDS, Collections.emptySet()));
        boolean existed = ids.remove(id);
        vault.remove(VAULT_PREFIX + id);
        preferences().edit().putStringSet(IDS, ids).commit();
        return existed;
    }

    JSONObject applyToConnection(JSONObject connection) throws Exception {
        String id = connection.optString("sshProfileId", "").trim();
        if (id.isEmpty() || !connection.optBoolean("sshEnabled", false)) return connection;
        JSONObject profile = get(id);
        if (profile == null) throw new IllegalArgumentException("El perfil SSH guardado no existe; selecciónalo de nuevo en Ajustes");
        // La configuración efectiva existe solo durante la llamada nativa; la conexión guarda el ID del perfil.
        // Las contraseñas y claves SSH no se duplican en la conexión ni se devuelven a Flutter.
        return withProfile(new JSONObject(connection.toString()), profile);
    }

    private JSONObject withProfile(JSONObject effective, JSONObject profile) throws Exception {
        effective.put("sshEnabled", true);
        effective.put("sshHost", profile.optString("host"));
        effective.put("sshPort", profile.optInt("port", 22));
        effective.put("sshUsername", profile.optString("username"));
        effective.put("sshHostKeyFingerprint", profile.optString("hostKeyFingerprint"));
        effective.put("sshAuthMethod", profile.optString("authMethod", "password"));
        effective.put("sshPassword", profile.optString("password"));
        // Identifican el salto en un error de huella sin fijar (S6), para que Flutter
        // pueda guardarla con pinHostKey sin repetir la búsqueda del perfil.
        effective.put("sshProfileId", profile.optString("id"));
        effective.put("sshProfileName", profile.optString("name"));
        if ("private-key".equals(profile.optString("authMethod"))) {
            JSONObject key = keys.get(profile.optString("keyId"));
            if (key == null) throw new IllegalArgumentException("La clave SSH del salto no existe; selecciónala de nuevo en Ajustes");
            effective.put("sshPrivateKey", key.optString("privateKey"));
            effective.put("sshPrivateKeyPassphrase", key.optString("privateKeyPassphrase"));
        }
        return effective;
    }

    BridgeObject summary(JSONObject profile) throws Exception {
        String keyId = profile.optString("keyId");
        JSONObject key = keyId.isEmpty() ? null : keys.get(keyId);
        return new BridgeObject()
                .put("id", profile.optString("id"))
                .put("name", profile.optString("name"))
                .put("host", profile.optString("host"))
                .put("port", profile.optInt("port", 22))
                .put("username", profile.optString("username"))
                .put("hostKeyFingerprint", profile.optString("hostKeyFingerprint"))
                .put("authMethod", profile.optString("authMethod", "password"))
                .put("hasPassword", !profile.optString("password").isEmpty())
                .put("keyId", keyId)
                .put("keyName", key == null ? "" : key.optString("name"));
    }

    static void validate(JSONObject profile) {
        validateFields(
                profile.optString("name"),
                profile.optString("host"),
                profile.optInt("port", 22),
                profile.optString("username"),
                profile.optString("authMethod", "password"),
                profile.optString("password"),
                profile.optString("keyId"));
    }

    static void validateFields(String name, String host, int port, String username,
                               String method, String password, String keyId) {
        DirectJson.required(name, "Nombre del perfil SSH");
        DirectJson.required(host, "Servidor SSH");
        DirectJson.required(username, "Usuario SSH");
        if (port <= 0 || port > 65535) {
            throw new IllegalArgumentException("El puerto SSH debe estar entre 1 y 65535");
        }
        if (!method.equals("password") && !method.equals("private-key")) {
            throw new IllegalArgumentException("Método de autenticación SSH no admitido");
        }
        if (method.equals("password") && password.isEmpty()) {
            throw new IllegalArgumentException("La autenticación por contraseña requiere una contraseña SSH");
        }
        if (method.equals("private-key") && keyId.isEmpty()) {
            throw new IllegalArgumentException("La autenticación por clave privada requiere una clave SSH");
        }
    }

    String firstProfileUsingKey(String keyId) throws Exception {
        for (JSONObject profile : all()) {
            if (keyId.equals(profile.optString("keyId"))) return profile.optString("name");
        }
        return null;
    }

    int countProfilesUsingKey(String keyId) throws Exception {
        int count = 0;
        for (JSONObject profile : all()) {
            if (keyId.equals(profile.optString("keyId"))) count++;
        }
        return count;
    }

    private static boolean isSecret(String name) {
        return name.equals("password") || name.equals("privateKey") || name.equals("privateKeyPassphrase");
    }
}
