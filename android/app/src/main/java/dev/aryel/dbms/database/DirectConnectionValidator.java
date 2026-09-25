/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;


import org.json.JSONException;
import org.json.JSONObject;

import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

final class DirectConnectionValidator {
    private static final Set<String> SUPPORTED_DATABASES = new HashSet<>(Arrays.asList(
            "postgres", "mysql", "sqlserver", "redis", "mongodb", "etcd"));

    private DirectConnectionValidator() {}

    static BridgeObject summary(JSONObject config) {
        return new BridgeObject()
                .put("id", config.optString("id"))
                .put("name", config.optString("name"))
                .put("note", config.optString("note"))
                .put("dbType", config.optString("dbType"))
                .put("host", config.optString("host"))
                .put("port", config.optInt("port"))
                .put("database", DirectJson.nullable(DirectJson.optionalDatabase(config)))
                .put("color", DirectJson.nullable(config.optString("color", null)))
                .put("ssl", config.optBoolean("ssl"))
                .put("sshEnabled", config.optBoolean("sshEnabled", false))
                .put("proxyEnabled", config.optBoolean("proxyEnabled", false))
                .put("connectionMode", connectionMode(config))
                .put("sslMode", config.optString("sslMode", "verify-full"))
                .put("readOnly", config.optBoolean("readOnly"))
                .put("isProduction", config.optBoolean("isProduction"))
                .put("connectTimeoutSecs", config.optInt("connectTimeoutSecs", 10))
                .put("queryTimeoutSecs", config.optInt("queryTimeoutSecs", 60));
    }

    static String connectionMode(JSONObject config) {
        return config.optBoolean("sshEnabled", false) ? "ssh"
                : config.optBoolean("proxyEnabled", false) ? "proxy" : "direct";
    }

    /**
     * Traduce el método de conexión explícito a los indicadores del transporte.
     * «ssh» conserva {@code proxyEnabled} para alcanzar el servidor SSH mediante proxy HTTP.
     */
    static JSONObject normalizeTransport(JSONObject draft) throws JSONException {
        if (!draft.has("connectionMode") || draft.isNull("connectionMode")) return draft;
        String mode = draft.optString("connectionMode");
        switch (mode) {
            case "direct":
                draft.put("sshEnabled", false).put("proxyEnabled", false);
                break;
            case "ssh":
                draft.put("sshEnabled", true);
                break;
            case "proxy":
                draft.put("sshEnabled", false).put("proxyEnabled", true);
                break;
            default:
                throw new IllegalArgumentException("Método de conexión no admitido: " + mode);
        }
        return draft;
    }

    static void validateDraft(JSONObject draft) {
        DirectJson.required(draft.optString("name"), "Nombre de conexión");
        if (draft.optString("host").trim().isEmpty() && draft.optString("connectionString").trim().isEmpty()) {
            throw new IllegalArgumentException("Indica un servidor o una cadena de conexión");
        }
        if (draft.optInt("port") <= 0 || draft.optInt("port") > 65535) throw new IllegalArgumentException("El puerto debe estar entre 1 y 65535");
        String type = draft.optString("dbType");
        if (!SUPPORTED_DATABASES.contains(type)) {
            throw new IllegalArgumentException("Se admiten PostgreSQL, MySQL/MariaDB, SQL Server, Redis, MongoDB y etcd");
        }
        if (draft.has("connectTimeoutSecs")
                && (draft.optInt("connectTimeoutSecs") < 1 || draft.optInt("connectTimeoutSecs") > 300)) {
            throw new IllegalArgumentException("El tiempo de espera de conexión debe estar entre 1 y 300 segundos");
        }
        if (type.equals("postgres") || type.equals("mysql")) {
            DirectJdbcConnectionFactory.effectiveSslMode(
                    type, draft.optBoolean("ssl", false), draft.optString("sslMode", "verify-full"));
        }
        String rootCert = draft.optString("sslRootCert").trim();
        if (!rootCert.isEmpty() && (!rootCert.startsWith("-----BEGIN CERTIFICATE-----")
                || rootCert.length() > 64 * 1024)) {
            throw new IllegalArgumentException("El certificado CA debe estar en formato PEM y ocupar como máximo 64 KB");
        }
        if (type.equals("redis")) {
            String database = DirectJson.optionalDatabase(draft).trim();
            if (!database.isEmpty()) {
                try {
                    if (Integer.parseInt(database) < 0) throw new NumberFormatException();
                } catch (NumberFormatException error) {
                    throw new IllegalArgumentException("La base Redis debe ser un entero no negativo");
                }
            }
        }
        if (type.equals("mongodb")
                && !draft.optString("connectionString").trim().isEmpty()
                && (draft.optBoolean("sshEnabled", false) || draft.optBoolean("proxyEnabled", false))) {
            throw new IllegalArgumentException("La URI MongoDB no admite túneles SSH/HTTP de Android; indica servidor, puerto y usuario");
        }
        if (draft.optBoolean("proxyEnabled", false)) {
            DirectJson.required(draft.optString("proxyHost"), "Servidor del proxy HTTP");
            if (draft.optInt("proxyPort") <= 0) throw new IllegalArgumentException("El puerto del proxy HTTP debe ser mayor que 0");
        }
        if (draft.optBoolean("sshEnabled", false)) {
            DirectJson.required(draft.optString("sshHost"), "Servidor SSH");
            DirectJson.required(draft.optString("sshUsername"), "Usuario SSH");
            if (draft.optInt("sshPort", 22) <= 0) throw new IllegalArgumentException("El puerto SSH debe ser mayor que 0");
        }
    }
}
