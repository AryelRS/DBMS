package dev.aryel.dbms.database;

import android.os.Handler;
import android.os.Looper;
import io.flutter.plugin.common.MethodChannel;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Iterator;
import java.util.concurrent.atomic.AtomicBoolean;

/** Traduce Map/List de Flutter a JSON y devuelve exactamente una respuesta. */
final class DatabaseCall {
    private final String method;
    private final JSONObject arguments;
    private final MethodChannel.Result result;
    private final AtomicBoolean completed = new AtomicBoolean(false);
    private final Handler main = new Handler(Looper.getMainLooper());

    DatabaseCall(String method, Object arguments, MethodChannel.Result result) {
        this.method = method;
        this.arguments = arguments instanceof Map ? new JSONObject((Map<?, ?>) arguments) : new JSONObject();
        this.result = result;
    }
    boolean usesStorageQueue() {
        return method.startsWith("list") || method.startsWith("get") || method.startsWith("save")
                || method.startsWith("delete") || method.equals("loadWorkspace") || method.equals("importSshKeyFile")
                || method.equals("generateSshKey") || method.equals("pinSshHostKey");
    }
    String getString(String name) { return getString(name, null); }
    String getString(String name, String fallback) {
        return arguments.isNull(name) ? fallback : arguments.optString(name, fallback);
    }
    int getInt(String name, int fallback) { return arguments.optInt(name, fallback); }
    boolean getBoolean(String name, boolean fallback) { return arguments.optBoolean(name, fallback); }
    BridgeObject getObject(String name) {
        JSONObject value = arguments.optJSONObject(name);
        try { return value == null ? null : new BridgeObject(value); }
        catch (JSONException error) { throw new IllegalArgumentException("Objeto JSON no válido", error); }
    }
    BridgeArray getArray(String name) {
        JSONArray value = arguments.optJSONArray(name);
        try { return value == null ? null : new BridgeArray(value); }
        catch (JSONException error) { throw new IllegalArgumentException("Lista JSON no válida", error); }
    }
    void resolve(JSONObject value) {
        Object converted = toFlutter(value);
        if (completed.compareAndSet(false, true)) main.post(() -> result.success(converted));
    }
    void reject(String message) { reject(message, null); }
    void reject(String message, Exception cause) {
        // No devolver trazas ni objetos Throwable: pueden incluir credenciales del controlador.
        if (completed.compareAndSet(false, true)) main.post(() -> result.error("database_error", message, null));
    }

    /**
     * Código propio {@code ssh_unknown_host_key} con huella y salto en {@code details}:
     * a diferencia de {@link #reject}, aquí sí es seguro exponer datos estructurados
     * porque la huella SHA256 y el nombre del salto no son secretos (S6).
     */
    void rejectSshUnknownHostKey(DirectSshUnknownHostKeyException error) {
        if (!completed.compareAndSet(false, true)) return;
        Map<String, Object> details = new LinkedHashMap<>();
        details.put("fingerprint", error.fingerprint);
        details.put("profileId", error.profileId);
        details.put("profileName", error.profileName);
        main.post(() -> result.error("ssh_unknown_host_key", error.getMessage(), details));
    }

    private static Object toFlutter(Object value) {
        if (value == null || value == JSONObject.NULL) return null;
        if (value instanceof JSONObject) {
            Map<String, Object> map = new LinkedHashMap<>();
            JSONObject object = (JSONObject) value;
            Iterator<String> keys = object.keys();
            while (keys.hasNext()) { String key = keys.next(); map.put(key, toFlutter(object.opt(key))); }
            return map;
        }
        if (value instanceof JSONArray) {
            List<Object> list = new ArrayList<>();
            JSONArray array = (JSONArray) value;
            for (int i = 0; i < array.length(); i++) list.add(toFlutter(array.opt(i)));
            return list;
        }
        if (value instanceof String || value instanceof Boolean || value instanceof Integer || value instanceof Long || value instanceof Double) return value;
        if (value instanceof Number) return ((Number) value).doubleValue();
        return value.toString();
    }
}
