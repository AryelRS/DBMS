package dev.aryel.dbms.database;

import org.json.JSONException;
import org.json.JSONObject;

/** Objeto JSON interno que permite construir respuestas encadenadas. */
final class BridgeObject extends JSONObject {
    BridgeObject() { super(); }
    BridgeObject(JSONObject source) throws JSONException { super(source.toString()); }
    @Override public BridgeObject put(String key, Object value) {
        try { super.put(key, value); return this; }
        catch (JSONException error) { throw new IllegalArgumentException("Valor JSON no válido", error); }
    }
    @Override public BridgeObject put(String key, boolean value) { return put(key, (Object) value); }
    @Override public BridgeObject put(String key, int value) { return put(key, (Object) value); }
    @Override public BridgeObject put(String key, long value) { return put(key, (Object) value); }
    @Override public BridgeObject put(String key, double value) { return put(key, (Object) value); }
}
