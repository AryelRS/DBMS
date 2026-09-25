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

/**
 * Guarda perfiles de conexión completos cifrados mediante Android Keystore.
 * Las preferencias sin cifrar contienen únicamente identificadores, nunca credenciales.
 */
final class DirectConnectionStore {
    private static final String PREFERENCES = "dbx_direct_connections";
    private static final String IDS = "connection_ids";
    private static final String VAULT_PREFIX = "direct.connection.";

    private final Context context;
    private final SecureVaultStore vault;

    DirectConnectionStore(Context context) {
        this.context = context.getApplicationContext();
        this.vault = new SecureVaultStore(this.context);
    }

    private SharedPreferences preferences() {
        return context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE);
    }

    List<String> ids() {
        return new ArrayList<>(preferences().getStringSet(IDS, Collections.emptySet()));
    }

    List<JSONObject> all() throws Exception {
        List<JSONObject> values = new ArrayList<>();
        for (String id : ids()) {
            JSONObject value = get(id);
            if (value != null) values.add(value);
        }
        return values;
    }

    JSONObject get(String id) throws Exception {
        String raw = vault.get(VAULT_PREFIX + id);
        return raw == null ? null : new JSONObject(raw);
    }

    JSONObject save(JSONObject incoming) throws Exception {
        String id = incoming.optString("id", "").trim();
        if (id.isEmpty()) id = java.util.UUID.randomUUID().toString();
        JSONObject existing = get(id);
        JSONObject merged = existing == null ? new JSONObject() : new JSONObject(existing.toString());
        JSONArray names = incoming.names();
        if (names != null) {
            for (int index = 0; index < names.length(); index++) {
                String name = names.getString(index);
                Object value = incoming.get(name);
                if (isWriteOnlySecret(name) && value instanceof String && ((String) value).isEmpty() && existing != null) {
                    continue;
                }
                merged.put(name, value);
            }
        }
        merged.put("id", id);
        stripInlineSshFieldsWhenProfileSelected(merged);
        vault.put(VAULT_PREFIX + id, merged.toString());
        Set<String> ids = new LinkedHashSet<>(preferences().getStringSet(IDS, Collections.emptySet()));
        ids.add(id);
        if (!preferences().edit().putStringSet(IDS, ids).commit()) {
            throw new IllegalStateException("No se pudo actualizar el índice de conexiones");
        }
        return merged;
    }

    boolean remove(String id) {
        Set<String> ids = new LinkedHashSet<>(preferences().getStringSet(IDS, Collections.emptySet()));
        boolean existed = ids.remove(id);
        vault.remove(VAULT_PREFIX + id);
        preferences().edit().putStringSet(IDS, ids).commit();
        return existed;
    }

    private boolean isWriteOnlySecret(String name) {
        return name.equals("password")
                || name.equals("proxyPassword")
                || name.equals("sshPassword")
                || name.equals("sshPrivateKey")
                || name.equals("sshPrivateKeyPassphrase")
                || name.equals("connectionString");
    }

    private static void stripInlineSshFieldsWhenProfileSelected(JSONObject connection) {
        if (connection.optString("sshProfileId", "").trim().isEmpty()) return;
        // El perfil reutilizable es la única fuente SSH. Limpiar los campos heredados de la conexión
        // evita duplicar credenciales y deja una sola fuente de configuración.
        for (String name : new String[]{
                "sshHost", "sshPort", "sshUsername", "sshHostKeyFingerprint",
                "sshPassword", "sshAuthMethod", "sshPrivateKey", "sshPrivateKeyPassphrase"}) {
            connection.remove(name);
        }
    }
}
