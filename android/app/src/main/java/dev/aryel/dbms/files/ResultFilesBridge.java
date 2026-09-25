package dev.aryel.dbms.files;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import androidx.core.content.FileProvider;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Exportaciones iniciadas por el usuario mediante los selectores del sistema. */
public final class ResultFilesBridge {
    private static final int SAVE_REQUEST = 4702;
    private final Activity activity;
    private final MethodChannel channel;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private MethodChannel.Result pending;
    private byte[] bytes;

    public ResultFilesBridge(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        channel = new MethodChannel(messenger, "dev.aryel.dbms/files");
        channel.setMethodCallHandler((call, result) -> {
            if (!call.method.equals("save") && !call.method.equals("share")) { result.notImplemented(); return; }
            if (pending != null) { result.error("busy", "Ya hay una exportación en curso.", null); return; }
            String content = call.argument("content");
            String name = call.argument("fileName");
            String mime = call.argument("mimeType");
            if (content == null || name == null || !name.matches("[A-Za-z0-9_.-]{1,100}")
                    || !("text/csv".equals(mime) || "application/json".equals(mime))) {
                result.error("invalid", "Exportación no válida.", null); return;
            }
            byte[] data = content.getBytes(StandardCharsets.UTF_8);
            if (data.length > 4 * 1024 * 1024) { result.error("limit", "Máximo 4 MB por exportación.", null); return; }
            pending = result;
            if (call.method.equals("save")) {
                bytes = data;
                Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(mime).putExtra(Intent.EXTRA_TITLE, name);
                try { activity.startActivityForResult(intent, SAVE_REQUEST); }
                catch (Exception failure) { finish(false, "No se pudo abrir el selector de archivos."); }
            } else {
                worker.execute(() -> share(data, name, mime));
            }
        });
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
        if (request != SAVE_REQUEST) return false;
        if (pending == null) return true;
        if (code != Activity.RESULT_OK || intent == null || intent.getData() == null) {
            finish(true, "Exportación cancelada."); return true;
        }
        byte[] data = bytes;
        bytes = null;
        Uri uri = intent.getData();
        worker.execute(() -> {
            try {
                try (OutputStream output = activity.getContentResolver().openOutputStream(uri, "wt")) {
                    if (output == null) throw new IllegalStateException();
                    output.write(data);
                }
                activity.runOnUiThread(() -> finish(true, "Página de resultados guardada."));
            } catch (Exception error) { activity.runOnUiThread(() -> finish(false, "No se pudo guardar el archivo.")); }
        });
        return true;
    }
    private void finish(boolean ok, String message) {
        MethodChannel.Result result = pending;
        pending = null; bytes = null;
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
