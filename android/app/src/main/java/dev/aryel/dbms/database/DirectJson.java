/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;


import org.json.JSONObject;

import java.util.List;

final class DirectJson {
    private DirectJson() {}

    static JSONObject requiredObject(DatabaseCall call, String name) {
        BridgeObject value = call.getObject(name);
        if (value == null) throw new IllegalArgumentException(name + " es obligatorio");
        return value;
    }

    static String required(String value, String name) {
        if (value == null || value.trim().isEmpty()) throw new IllegalArgumentException(name + " no puede estar vacío");
        return value;
    }

    static String optionalDatabase(JSONObject config) {
        if (config == null || !config.has("database") || config.isNull("database")) return "";
        return config.optString("database", "");
    }

    static String databaseOrNull(String database) {
        return database == null || database.isEmpty() ? null : database;
    }

    static String emptyToNull(String value) {
        return value == null || value.isEmpty() ? null : value;
    }

    static Object nullable(String value) {
        return value == null || value.isEmpty() ? JSONObject.NULL : value;
    }

    static BridgeArray stringArray(List<String> values) {
        BridgeArray result = new BridgeArray();
        for (String value : values) result.put(value);
        return result;
    }
}
