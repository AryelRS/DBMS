package dev.aryel.dbms.files;

import android.app.Activity;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.provider.OpenableColumns;
import androidx.core.content.FileProvider;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Exportaciones e importaciones iniciadas por el usuario mediante los selectores del sistema. */
public final class ResultFilesBridge {
    private static final int SAVE_REQUEST = 4702;
    private static final int OPEN_TEXT_REQUEST = 4703;
    private static final int MAX_OPEN_BYTES = 1024 * 1024;
    private final Activity activity;
    private final MethodChannel channel;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private MethodChannel.Result pending;
    private byte[] bytes;
    private String pendingMime;

    public ResultFilesBridge(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        channel = new MethodChannel(messenger, "dev.aryel.dbms/files");
        channel.setMethodCallHandler((call, result) -> {
            if (call.method.equals("openText")) { openText(result); return; }
            if (!call.method.equals("save") && !call.method.equals("share")) { result.notImplemented(); return; }
            if (pending != null) { result.error("busy", "Ya hay una exportación en curso.", null); return; }
            String content = call.argument("content");
            String name = call.argument("fileName");
            String mime = call.argument("mimeType");
            boolean mimeAllowed = "text/csv".equals(mime) || "application/json".equals(mime)
                    || ("application/sql".equals(mime) && name != null
                            && name.toLowerCase(Locale.ROOT).endsWith(".sql"));
            if (content == null || name == null || !name.matches("[A-Za-z0-9_.-]{1,100}") || !mimeAllowed) {
                result.error("invalid", "Exportación no válida.", null); return;
            }
            byte[] data = content.getBytes(StandardCharsets.UTF_8);
            if (data.length > 4 * 1024 * 1024) { result.error("limit", "Máximo 4 MB por exportación.", null); return; }
            pending = result;
            if (call.method.equals("save")) {
                bytes = data;
                pendingMime = mime;
                Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(mime).putExtra(Intent.EXTRA_TITLE, name);
                try { activity.startActivityForResult(intent, SAVE_REQUEST); }
                catch (Exception failure) { finish(false, "No se pudo abrir el selector de archivos."); }
            } else {
                worker.execute(() -> share(data, name, mime));
            }
        });
    }

    /** Abre el selector del sistema para leer un archivo de texto (por ejemplo, un script .sql). */
    private void openText(MethodChannel.Result result) {
        if (pending != null) { result.error("busy", "Ya hay una exportación en curso.", null); return; }
        pending = result;
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("*/*")
                .putExtra(Intent.EXTRA_MIME_TYPES, new String[]{
                        "text/*", "application/sql", "application/x-sql", "application/octet-stream"});
        try {
            activity.startActivityForResult(intent, OPEN_TEXT_REQUEST);
        } catch (Exception failure) {
            MethodChannel.Result current = pending;
            pending = null;
            current.error("open", "No se pudo abrir el selector de archivos.", null);
        }
    }
    private void share(byte[] data, String name, String mime) {
        try {
            File directory = new File(activity.getCacheDir(), "exports");
            if (!directory.exists() && !directory.mkdirs()) throw new IllegalStateException();
            File[] old = directory.listFiles();
            if (old != null) for (File file : old) {
                if (file.lastModified() < System.currentTimeMillis() - 86400000L) file.delete();
            }
            File file = File.createTempFile("resultado-", "-" + name, directory);
            try (OutputStream output = new FileOutputStream(file)) { output.write(data); }
            Uri uri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".exports", file);
            Intent intent = new Intent(Intent.ACTION_SEND).setType(mime)
                .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            intent.setClipData(android.content.ClipData.newRawUri("Resultados", uri));
            activity.runOnUiThread(() -> {
                try {
                    activity.startActivity(Intent.createChooser(intent, "Compartir resultados"));
                    finish(true, "Selector para compartir abierto.");
                } catch (Exception error) { finish(false, "No se pudo abrir el selector para compartir."); }
            });
        } catch (Exception failure) { activity.runOnUiThread(() -> finish(false, "No se pudo preparar el archivo.")); }
    }
    public boolean onActivityResult(int request, int code, Intent intent) {
        if (request == OPEN_TEXT_REQUEST) { handleOpenTextResult(code, intent); return true; }
        if (request != SAVE_REQUEST) return false;
        if (pending == null) return true;
        if (code != Activity.RESULT_OK || intent == null || intent.getData() == null) {
            bytes = null;
            pendingMime = null;
            finish(true, "Exportación cancelada."); return true;
        }
        byte[] data = bytes;
        String mime = pendingMime;
        bytes = null;
        pendingMime = null;
        Uri uri = intent.getData();
        worker.execute(() -> {
            try {
                try (OutputStream output = activity.getContentResolver().openOutputStream(uri, "wt")) {
                    if (output == null) throw new IllegalStateException();
                    output.write(data);
                }
                activity.runOnUiThread(() -> finish(true, successMessage(mime)));
            } catch (Exception error) { activity.runOnUiThread(() -> finish(false, "No se pudo guardar el archivo.")); }
        });
        return true;
    }

    private static String successMessage(String mime) {
        return "application/sql".equals(mime) ? "Script SQL guardado." : "Página de resultados guardada.";
    }

    /** Procesa el resultado del selector de apertura; nunca reutiliza el flujo de guardado. */
    private void handleOpenTextResult(int code, Intent intent) {
        MethodChannel.Result result = pending;
        pending = null;
        if (result == null) return;
        if (code != Activity.RESULT_OK || intent == null || intent.getData() == null) {
            result.success(null);
            return;
        }
        Uri uri = intent.getData();
        worker.execute(() -> {
            try {
                String name = queryDisplayName(uri);
                String text = readTextStrictUtf8(uri);
                Map<String, Object> value = new HashMap<>();
                value.put("name", name);
                value.put("text", text);
                activity.runOnUiThread(() -> result.success(value));
            } catch (IllegalArgumentException validation) {
                String message = validation.getMessage();
                activity.runOnUiThread(() -> result.error("invalid", message, null));
            } catch (Exception error) {
                activity.runOnUiThread(() -> result.error("open", "No se pudo leer el archivo.", null));
            }
        });
    }

    private String queryDisplayName(Uri uri) {
        String name = null;
        try (Cursor cursor = activity.getContentResolver().query(uri, null, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                if (index >= 0) name = cursor.getString(index);
            }
        } catch (Exception ignored) {
            // El nombre visible es solo informativo; se usa un valor de reserva si falla.
        }
        if (name == null || name.trim().isEmpty()) name = uri.getLastPathSegment();
        return name == null || name.trim().isEmpty() ? "archivo.sql" : name;
    }

    /** Lee como máximo 1 MB fuera del hilo de interfaz y exige UTF-8 estricto; elimina BOM. */
    private String readTextStrictUtf8(Uri uri) throws Exception {
        byte[] data;
        try (InputStream input = activity.getContentResolver().openInputStream(uri);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            if (input == null) throw new IllegalArgumentException("No se pudo leer el archivo.");
            byte[] buffer = new byte[8192];
            int total = 0;
            int read;
            while ((read = input.read(buffer)) != -1) {
                total += read;
                if (total > MAX_OPEN_BYTES) throw new IllegalArgumentException("El archivo supera 1 MB.");
                output.write(buffer, 0, read);
            }
            data = output.toByteArray();
        }
        String text = decodeStrictUtf8(data);
        if (!text.isEmpty() && text.charAt(0) == '\uFEFF') text = text.substring(1);
        return text;
    }

    private static String decodeStrictUtf8(byte[] data) {
        try {
            return StandardCharsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(data))
                    .toString();
        } catch (CharacterCodingException error) {
            throw new IllegalArgumentException("El archivo no es un texto UTF-8 válido.");
        }
    }

    private void finish(boolean ok, String message) {
        MethodChannel.Result result = pending;
        pending = null; bytes = null; pendingMime = null;
        if (result != null) {
            if (ok) result.success(message); else result.error("export", message, null);
        }
    }
    public void close() {
        channel.setMethodCallHandler(null);
        finish(false, "Se cerró la actividad durante la exportación.");
        worker.shutdown();
    }
}
