package dev.aryel.dbms

import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import dev.aryel.dbms.files.ResultFilesBridge
import dev.aryel.dbms.database.DatabaseBridge
import dev.aryel.dbms.notifications.NotificationsBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var database: DatabaseBridge? = null
    private var files: ResultFilesBridge? = null
    private var app: MethodChannel? = null

    companion object {
        private const val SETTINGS_PREFERENCES = "dbx_app_settings"
        private const val SCREEN_PROTECTION_KEY = "screen_protection"
    }

    private fun settingsPreferences(): SharedPreferences =
        getSharedPreferences(SETTINGS_PREFERENCES, MODE_PRIVATE)

    private fun screenProtectionEnabled(): Boolean =
        settingsPreferences().getBoolean(SCREEN_PROTECTION_KEY, false)

    /** Aplica o retira FLAG_SECURE de inmediato; no requiere reiniciar la actividad. */
    private fun applyScreenProtection(enabled: Boolean) {
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    // S10: capturas y recientes no deben mostrar resultados de consultas si la
    // persona activó «Proteger pantalla» en Ajustes. Se aplica antes de dibujar,
    // sobre la preferencia guardada (desactivada por defecto).
    override fun onCreate(savedInstanceState: Bundle?) {
        applyScreenProtection(screenProtectionEnabled())
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        database = DatabaseBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        NotificationsBridge.register(this, flutterEngine.dartExecutor.binaryMessenger)
        files = ResultFilesBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        // Versión real del paquete instalado (la de pubspec.yaml que usó Gradle) y ajustes
        // nativos sencillos, como la protección de pantalla (FLAG_SECURE).
        app = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.aryel.dbms/app").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "info" -> {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            info.longVersionCode
                        } else {
                            @Suppress("DEPRECATION") info.versionCode.toLong()
                        }
                        result.success(
                            mapOf(
                                "versionName" to info.versionName,
                                "versionCode" to code,
                                "debuggable" to ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0),
                            ),
                        )
                    }
                    "getScreenProtection" -> result.success(screenProtectionEnabled())
                    "setScreenProtection" -> {
                        val enabled = call.argument<Boolean>("enabled") == true
                        if (!settingsPreferences().edit().putBoolean(SCREEN_PROTECTION_KEY, enabled).commit()) {
                            result.error("app_error", "No se pudo guardar el ajuste de pantalla.", null)
                            return@setMethodCallHandler
                        }
                        applyScreenProtection(enabled)
                        result.success(enabled)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (files?.onActivityResult(requestCode, resultCode, data) == true) return
        if (database?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        app?.setMethodCallHandler(null)
        app = null
        files?.close()
        files = null
        database?.close()
        database = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
