package dev.aryel.dbms.database;

import org.json.JSONArray;
import org.json.JSONException;

/** Array JSON interno; se convierte a una lista al cruzar el canal Flutter. */
final class BridgeArray extends JSONArray {
    BridgeArray() { super(); }
    BridgeArray(JSONArray source) throws JSONException { super(source.toString()); }
}
