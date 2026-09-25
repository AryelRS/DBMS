/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;


import org.json.JSONObject;

import java.util.Arrays;
import java.util.HashSet;

final class DirectMongoActions {
    private DirectMongoActions() {}

    static Object execute(JSONObject config, String action, DatabaseCall call) throws Exception {
        switch (action) {
            case "databases":
                return DirectJson.stringArray(DirectMongoConnection.databases(config));
            case "collections":
                return DirectJson.stringArray(DirectMongoConnection.collections(
                        config,
                        DirectJson.required(call.getString("database"), "database")));
            case "documents": {
                DirectMongoConnection.Page page = DirectMongoConnection.documents(
                        config,
                        DirectJson.required(call.getString("database"), "database"),
                        DirectJson.required(call.getString("collection"), "collection"),
                        call.getString("filter", "{}"),
                        call.getInt("offset", 0),
                        call.getInt("limit", 25));
                return new BridgeObject()
                        .put("documents", DirectJson.stringArray(page.documents))
                        .put("offset", page.offset)
                        .put("limit", page.limit)
                        .put("hasMore", page.hasMore);
            }
            case "insert":
                return new BridgeObject().put("document", DirectMongoConnection.insert(
                        config,
                        DirectJson.required(call.getString("database"), "database"),
                        DirectJson.required(call.getString("collection"), "collection"),
                        DirectJson.required(call.getString("document"), "document")));
            case "replace":
                return new BridgeObject().put("modifiedCount", DirectMongoConnection.replace(
                        config,
                        DirectJson.required(call.getString("database"), "database"),
                        DirectJson.required(call.getString("collection"), "collection"),
                        DirectJson.required(call.getString("original"), "original"),
                        DirectJson.required(call.getString("document"), "document")));
            case "delete":
                return new BridgeObject().put("deletedCount", DirectMongoConnection.delete(
                        config,
                        DirectJson.required(call.getString("database"), "database"),
                        DirectJson.required(call.getString("collection"), "collection"),
                        DirectJson.required(call.getString("original"), "original")));
            default:
                throw new IllegalArgumentException("Operación MongoDB no admitida: " + action);
        }
    }

    static boolean isWriteAction(String action) {
        return new HashSet<>(Arrays.asList("insert", "replace", "delete")).contains(action);
    }

    static void assertWriteAllowed(JSONObject config, DatabaseCall call) {
        if (config.optBoolean("readOnly", false)) {
            throw new IllegalArgumentException("La conexión es de solo lectura; no permite modificar documentos MongoDB");
        }
        if (!call.getBoolean("confirmedWrite", false)) {
            throw new IllegalArgumentException("Confirma explícitamente la escritura en MongoDB");
        }
        if (config.optBoolean("isProduction", false)
                && !config.optString("name").equals(call.getString("productionConfirmation", ""))) {
            throw new IllegalArgumentException("Escribe el nombre completo de la conexión de producción antes de modificar datos");
        }
    }
}
