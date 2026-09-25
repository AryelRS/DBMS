/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;


import org.json.JSONObject;

import java.util.Arrays;
import java.util.HashSet;
import java.util.List;

final class DirectRedisActions {
    private DirectRedisActions() {}

    static Object execute(JSONObject config, String database, String action, DatabaseCall call) throws Exception {
        // Las acciones se traducen a arrays parametrizados; claves y valores no forman texto ejecutable.
        switch (action) {
            case "overview": {
                List<Object> replies = DirectRedisConnection.execute(config, database, Arrays.asList(
                        new String[]{"DBSIZE"},
                        new String[]{"INFO", "keyspace"}));
                return new BridgeObject()
                        .put("keyCount", replies.get(0))
                        .put("keyspace", replies.get(1));
            }
            case "scan": {
                int count = Math.min(200, Math.max(10, call.getInt("count", 100)));
                Object reply = DirectRedisConnection.execute(config, database, new String[]{
                        "SCAN",
                        call.getString("cursor", "0"),
                        "MATCH",
                        call.getString("pattern", "*"),
                        "COUNT",
                        String.valueOf(count)
                });
                List<?> page = requireRedisList(reply, "SCAN");
                return new BridgeObject()
                        .put("cursor", String.valueOf(page.get(0)))
                        .put("keys", redisJsonValue(page.get(1)));
            }
            case "detail":
                return redisKeyDetail(config, database, DirectJson.required(call.getString("key"), "key"));
            case "delete":
                return redisMutation(config, database, "DEL", DirectJson.required(call.getString("key"), "key"));
            case "set-string":
                return redisMutation(
                        config,
                        database,
                        "SET",
                        DirectJson.required(call.getString("key"), "key"),
                        call.getString("value", ""),
                        "KEEPTTL");
            case "hset":
                return redisMutation(
                        config,
                        database,
                        "HSET",
                        DirectJson.required(call.getString("key"), "key"),
                        DirectJson.required(call.getString("field"), "field"),
                        call.getString("value", ""));
            case "hdel":
                return redisMutation(
                        config,
                        database,
                        "HDEL",
                        DirectJson.required(call.getString("key"), "key"),
                        DirectJson.required(call.getString("field"), "field"));
            case "lset":
                return redisMutation(
                        config,
                        database,
                        "LSET",
                        DirectJson.required(call.getString("key"), "key"),
                        String.valueOf(call.getInt("index", 0)),
                        call.getString("value", ""));
            case "rpush":
                return redisMutation(
                        config,
                        database,
                        "RPUSH",
                        DirectJson.required(call.getString("key"), "key"),
                        call.getString("value", ""));
            case "sadd":
                return redisMutation(
                        config,
                        database,
                        "SADD",
                        DirectJson.required(call.getString("key"), "key"),
                        DirectJson.required(call.getString("member"), "member"));
            case "srem":
                return redisMutation(
                        config,
                        database,
                        "SREM",
                        DirectJson.required(call.getString("key"), "key"),
                        DirectJson.required(call.getString("member"), "member"));
            case "zadd":
                return redisMutation(
                        config,
                        database,
                        "ZADD",
                        DirectJson.required(call.getString("key"), "key"),
                        DirectJson.required(call.getString("score"), "score"),
                        DirectJson.required(call.getString("member"), "member"));
            case "zrem":
                return redisMutation(
                        config,
                        database,
                        "ZREM",
                        DirectJson.required(call.getString("key"), "key"),
                        DirectJson.required(call.getString("member"), "member"));
            case "expire": {
                int seconds = call.getInt("seconds", -1);
                if (seconds <= 0) {
                    throw new IllegalArgumentException("TTL debe ser mayor que 0 segundos; para borrar la clave usa eliminar");
                }
                return redisMutation(
                        config,
                        database,
                        "EXPIRE",
                        DirectJson.required(call.getString("key"), "key"),
                        String.valueOf(seconds));
            }
            case "persist":
                return redisMutation(config, database, "PERSIST", DirectJson.required(call.getString("key"), "key"));
            default:
                throw new IllegalArgumentException("Operación Redis no admitida: " + action);
        }
    }

    static boolean isWriteAction(String action) {
        return new HashSet<>(Arrays.asList(
                "delete", "set-string", "hset", "hdel", "lset", "rpush",
                "sadd", "srem", "zadd", "zrem", "expire", "persist")).contains(action);
    }

    static void assertWriteAllowed(JSONObject config, DatabaseCall call) {
        if (config.optBoolean("readOnly", false)) {
            throw new IllegalArgumentException("La conexión es de solo lectura; no permite modificar datos Redis");
        }
        if (!call.getBoolean("confirmedWrite", false)) {
            throw new IllegalArgumentException("Confirma explícitamente la escritura en Redis");
        }
        if (config.optBoolean("isProduction", false)
                && !config.optString("name").equals(call.getString("productionConfirmation", ""))) {
            throw new IllegalArgumentException("Escribe el nombre completo de la conexión de producción antes de modificar datos");
        }
    }

    private static BridgeObject redisKeyDetail(JSONObject config, String database, String key) throws Exception {
        // Leer metadatos primero y después una vista previa limitada según el tipo.
        List<Object> header = DirectRedisConnection.execute(config, database, Arrays.asList(
                new String[]{"TYPE", key},
                new String[]{"PTTL", key},
                new String[]{"MEMORY", "USAGE", key}));
        String type = String.valueOf(header.get(0));
        BridgeObject result = new BridgeObject()
                .put("key", key)
                .put("type", type)
                .put("ttlMs", header.get(1))
                .put("memoryBytes", header.get(2));
        switch (type) {
            case "string":
                result.put("value", redisJsonValue(
                        DirectRedisConnection.execute(config, database, new String[]{"GET", key})));
                break;
            case "hash": {
                List<Object> replies = DirectRedisConnection.execute(config, database, Arrays.asList(
                        new String[]{"HLEN", key},
                        new String[]{"HSCAN", key, "0", "COUNT", "200"}));
                result.put("length", replies.get(0));
                result.put("value", redisCollectionPage(replies.get(1), "HSCAN"));
                break;
            }
            case "list": {
                List<Object> replies = DirectRedisConnection.execute(config, database, Arrays.asList(
                        new String[]{"LLEN", key},
                        new String[]{"LRANGE", key, "0", "199"}));
                result.put("length", replies.get(0));
                result.put("value", redisJsonValue(replies.get(1)));
                break;
            }
            case "set": {
                List<Object> replies = DirectRedisConnection.execute(config, database, Arrays.asList(
                        new String[]{"SCARD", key},
                        new String[]{"SSCAN", key, "0", "COUNT", "200"}));
                result.put("length", replies.get(0));
                result.put("value", redisCollectionPage(replies.get(1), "SSCAN"));
                break;
            }
            case "zset": {
                List<Object> replies = DirectRedisConnection.execute(config, database, Arrays.asList(
                        new String[]{"ZCARD", key},
                        new String[]{"ZRANGE", key, "0", "199", "WITHSCORES"}));
                result.put("length", replies.get(0));
                result.put("value", redisJsonValue(replies.get(1)));
                break;
            }
            case "stream": {
                List<Object> replies = DirectRedisConnection.execute(config, database, Arrays.asList(
                        new String[]{"XLEN", key},
                        new String[]{"XRANGE", key, "-", "+", "COUNT", "100"}));
                result.put("length", replies.get(0));
                result.put("value", redisJsonValue(replies.get(1)));
                break;
            }
            case "none":
                result.put("value", JSONObject.NULL);
                break;
            default:
                result.put("value", "Android aún no permite mostrar " + type + " tipo");
        }
        return result;
    }

    private static Object redisCollectionPage(Object reply, String command) {
        List<?> page = requireRedisList(reply, command);
        return redisJsonValue(page.size() > 1 ? page.get(1) : null);
    }

    private static BridgeObject redisMutation(JSONObject config, String database, String... command) throws Exception {
        return new BridgeObject().put(
                "result",
                redisJsonValue(DirectRedisConnection.execute(config, database, command)));
    }

    private static List<?> requireRedisList(Object value, String command) {
        if (!(value instanceof List)) {
            throw new IllegalArgumentException(command + " devolvió un resultado inesperado");
        }
        return (List<?>) value;
    }

    private static Object redisJsonValue(Object value) {
        if (value == null) return JSONObject.NULL;
        if (value instanceof List) {
            BridgeArray result = new BridgeArray();
            for (Object item : (List<?>) value) result.put(redisJsonValue(item));
            return result;
        }
        return value;
    }
}
