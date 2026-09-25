package dev.aryel.dbms.notifications;

import android.app.Activity;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import com.huawei.hms.api.HuaweiApiAvailability;
import com.pushwoosh.Pushwoosh;
import com.pushwoosh.notification.PushwooshNotificationSettings;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.util.concurrent.atomic.AtomicBoolean;
import android.os.Handler;
import android.os.Looper;

/** Puente HMS opcional; no recibe consultas, credenciales ni resultados de bases. */
public final class NotificationsBridge {
    private NotificationsBridge() {}

    public static void register(Activity activity, BinaryMessenger messenger) {
        new MethodChannel(messenger, "dev.aryel.dbms/notifications")
            .setMethodCallHandler((call, result) -> {
                try {
                    switch (call.method) {
                        case "status": result.success(status(activity)); break;
                        case "enable": enable(activity, result); break;
                        case "disable": disable(activity, result); break;
                        default: result.notImplemented();
                    }
                } catch (Exception | LinkageError error) {
                    // Los errores del proveedor pueden incluir identificadores; no se exponen.
                    result.error("NOTIFICATIONS", "No se pudo completar la operación de notificaciones.", null);
                }
            });
    }

    private static boolean configured(Activity activity) throws PackageManager.NameNotFoundException {
        ApplicationInfo info = activity.getPackageManager().getApplicationInfo(
            activity.getPackageName(), PackageManager.GET_META_DATA);
        Bundle meta = info.metaData;
        return meta != null && !meta.getString("com.pushwoosh.appid", "").trim().isEmpty()
            && !meta.getString("com.pushwoosh.apitoken", "").trim().isEmpty()
            && meta.getBoolean("dev.aryel.dbms.HUAWEI_CONFIGURED", false);
    }

    private static String unavailable(Activity activity) throws PackageManager.NameNotFoundException {
        if (!configured(activity)) return "Pushwoosh pendiente de configuración (AppGallery y token de dispositivo).";
        if (HuaweiApiAvailability.getInstance().isHuaweiMobileServicesAvailable(activity) != 0)
            return "HMS no está disponible. Puedes usar todas las funciones de bases de datos sin push.";
        return null;
    }

    private static String status(Activity activity) throws PackageManager.NameNotFoundException {
        String unavailable = unavailable(activity);
        if (unavailable != null) return unavailable;
        Pushwoosh push = Pushwoosh.getInstance();
        if (!push.isServerCommunicationAllowed()) return "Notificaciones desactivadas.";
        if (!PushwooshNotificationSettings.areNotificationsEnabled()) return "Permiso de notificaciones desactivado en Android.";
        return push.getPushToken() == null || push.getPushToken().isEmpty()
            ? "Registro de notificaciones pendiente."
            : "Notificaciones activadas mediante Pushwoosh y HMS.";
    }

    private static void enable(Activity activity, MethodChannel.Result result) throws PackageManager.NameNotFoundException {
        String unavailable = unavailable(activity);
        if (unavailable != null) { result.success(unavailable); return; }
        Pushwoosh push = Pushwoosh.getInstance();
        push.setLanguage("es");
        push.enableHuaweiPushNotifications();
        push.startServerCommunication();
        AtomicBoolean answered = new AtomicBoolean(false);
        Handler handler = new Handler(Looper.getMainLooper());
        Runnable timeout = () -> {
            if (answered.compareAndSet(false, true)) result.success("Registro pendiente. Revisa el permiso de Android y vuelve a consultar el estado.");
        };
        handler.postDelayed(timeout, 30000);
        push.registerForPushNotifications(registration -> activity.runOnUiThread(() -> {
            handler.removeCallbacks(timeout);
            if (answered.compareAndSet(false, true)) result.success(registration.isSuccess()
                ? "Registro completado. La recepción depende del permiso de notificaciones de Android."
                : "No se pudo registrar el dispositivo. Revisa AppGallery, la red y los permisos.");
        }));
    }

    private static void disable(Activity activity, MethodChannel.Result result) {
        Pushwoosh push = Pushwoosh.getInstance();
        if (!push.isServerCommunicationAllowed()) { result.success("Notificaciones desactivadas."); return; }
        AtomicBoolean answered = new AtomicBoolean(false);
        Handler handler = new Handler(Looper.getMainLooper());
        Runnable timeout = () -> {
            if (answered.compareAndSet(false, true)) result.success("No se pudo confirmar la baja. Reintenta con conexión o desactiva el permiso en Android.");
        };
        handler.postDelayed(timeout, 30000);
        push.unregisterForPushNotifications(unregistered -> activity.runOnUiThread(() -> {
            handler.removeCallbacks(timeout);
            if (unregistered.isSuccess()) push.stopServerCommunication();
            if (answered.compareAndSet(false, true)) result.success(unregistered.isSuccess()
                ? "Notificaciones desactivadas."
                : "No se pudo confirmar la baja. Reintenta con conexión.");
        }));
    }
}
