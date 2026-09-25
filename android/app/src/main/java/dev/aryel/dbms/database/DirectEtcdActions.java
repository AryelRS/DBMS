/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;


import org.json.JSONObject;

import java.util.Arrays;
import java.util.HashSet;

final class DirectEtcdActions {
    private DirectEtcdActions() {}

    static Object execute(JSONObject config, String action, DatabaseCall call) throws Exception {
        switch (action) {
            case "overview": {
                JSONObject status = DirectEtcdConnection.status(config);
                JSONObject count = DirectEtcdConnection.count(config);
                return new BridgeObject()
                        .put("version", status.optString("version", "—"))
                        .put("dbSize", status.optString("dbSize", status.optString("db_size", "0")))
                        .put("keyCount", count.optString("count", "0"));
            }
            case "list":
                return range(config, call.getString("prefix", ""), call.getInt("limit", 200));
            case "detail":
                return detail(config, DirectJson.required(call.getString("key"), "key"));
            case "put":
                return DirectEtcdConnection.put(
                        config,
                        DirectJson.required(call.getString("key"), "key"),
                        call.getString("value", ""),
                        call.getString("lease", "0"));
            case "delete":
                return DirectEtcdConnection.delete(
                        config,
                        DirectJson.required(call.getString("key"), "key"));
            default:
                throw new IllegalArgumentException("Operación etcd no admitida: " + action);
        }
    }

    static boolean isWriteAction(String action) {
        return new HashSet<>(Arrays.asList("put", "delete")).contains(action);
    }

    static void assertWriteAllowed(JSONObject config, DatabaseCall call) {
        if (config.optBoolean("readOnly", false)) {
            throw new IllegalArgumentException("La conexión es de solo lectura; no permite modificar datos etcd");
        }
        if (!call.getBoolean("confirmedWrite", false)) {
            throw new IllegalArgumentException("Confirma explícitamente la escritura en etcd");
        }
        if (config.optBoolean("isProduction", false)
                && !config.optString("name").equals(call.getString("productionConfirmation", ""))) {
            throw new IllegalArgumentException("Escribe el nombre completo de la conexión de producción antes de modificar datos");
        }
    }

    private static BridgeObject range(JSONObject config, String prefix, int limit) throws Exception {
        JSONObject response = DirectEtcdConnection.range(config, prefix, limit);
        BridgeArray entries = new BridgeArray();
        org.json.JSONArray values = response.optJSONArray("kvs");
        if (values != null) {
            for (int index = 0; index < values.length(); index++) {
                JSONObject item = values.getJSONObject(index);
                entries.put(entry(item));
            }
        }
        return new BridgeObject()
                .put("entries", entries)
                .put("count", response.optString("count", String.valueOf(entries.length())))
                .put("more", response.optBoolean("more", false));
    }

    private static BridgeObject detail(JSONObject config, String key) throws Exception {
        JSONObject response = DirectEtcdConnection.get(config, key);
        org.json.JSONArray values = response.optJSONArray("kvs");
        if (values == null || values.length() == 0) {
            throw new IllegalArgumentException("La clave etcd no existe o fue eliminada");
        }
        return entry(values.getJSONObject(0));
    }

    private static BridgeObject entry(JSONObject item) throws Exception {
        return new BridgeObject()
                .put("key", DirectEtcdConnection.decode(item.optString("key")))
                .put("value", DirectEtcdConnection.decode(item.optString("value")))
                .put("createRevision", item.optString("create_revision", item.optString("createRevision", "0")))
                .put("modRevision", item.optString("mod_revision", item.optString("modRevision", "0")))
                .put("version", item.optString("version", "0"))
                .put("lease", item.optString("lease", "0"));
    }
}
