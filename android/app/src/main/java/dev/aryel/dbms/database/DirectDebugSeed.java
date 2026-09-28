package dev.aryel.dbms.database;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * Precarga de conexiones de prueba, solo en compilaciones depurables.
 *
 * <p>{@code scripts/pruebas_datos.py} entrega {@value #FILE_NAME} en el almacenamiento
 * privado de la app con {@code run-as} (que solo funciona con apps depurables). El
 * archivo se borra al leerlo, también si no es válido o si la compilación no es
 * depurable, y las conexiones se guardan con el almacén cifrado normal. Una conexión
 * con el mismo nombre se actualiza en lugar de duplicarse: las bases desechables
 * cambian de contraseña cada vez que se recrean.
 */
final class DirectDebugSeed {
    static final String FILE_NAME = "conexiones_precargadas.json";
    private static final long MAX_BYTES = 64 * 1024;
    private static final int MAX_CONNECTIONS = 10;

    private DirectDebugSeed() {}

    /** Importa y borra el archivo si existe; devuelve cuántas conexiones guardó. */
    static int importIfPresent(File directory, boolean debuggable, DirectConnectionStore store)
            throws Exception {
        String raw = consume(new File(directory, FILE_NAME), debuggable);
        if (raw == null) return 0;
        List<JSONObject> drafts = prepare(raw, store.all());
        for (JSONObject draft : drafts) store.save(draft);
        return drafts.size();
    }

    /**
     * Lee el archivo y lo borra siempre; {@code null} si no existe o si la compilación no
     * es depurable (en ese caso ni siquiera se lee).
     */
    static String consume(File file, boolean debuggable) throws Exception {
        if (!file.exists()) return null;
        try {
            if (!debuggable) return null;
            if (file.length() > MAX_BYTES) {
                throw new IllegalArgumentException("El archivo de precarga supera 64 KB");
            }
            return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
        } finally {
            if (!file.delete() && file.exists()) {
                throw new IllegalStateException("No se pudo borrar el archivo de precarga");
            }
        }
    }

    /** Valida cada conexión y reutiliza el id de una existente con el mismo nombre. */
    static List<JSONObject> prepare(String raw, List<JSONObject> existing) throws Exception {
        JSONArray list;
        try {
            list = new JSONObject(raw).optJSONArray("conexiones");
        } catch (JSONException error) {
            // El mensaje de org.json puede citar el texto, que lleva contraseñas.
            throw new IllegalArgumentException("El archivo de precarga no es JSON válido");
        }
        if (list == null) {
            throw new IllegalArgumentException("El archivo de precarga no contiene «conexiones»");
        }
        if (list.length() > MAX_CONNECTIONS) {
            throw new IllegalArgumentException("El archivo de precarga admite como máximo 10 conexiones");
        }
        List<JSONObject> drafts = new ArrayList<>();
        for (int index = 0; index < list.length(); index++) {
            JSONObject item = list.optJSONObject(index);
            if (item == null) {
                throw new IllegalArgumentException("Cada conexión precargada debe ser un objeto");
            }
            JSONObject draft = DirectConnectionValidator.normalizeTransport(
                    new JSONObject(item.toString()));
            draft.remove("id");
            String name = draft.optString("name", "").trim();
            for (JSONObject current : existing) {
                if (name.equals(current.optString("name", "").trim())) {
                    draft.put("id", current.optString("id"));
                    break;
                }
            }
            DirectConnectionValidator.validateDraft(draft);
            drafts.add(draft);
        }
        return drafts;
    }
}
