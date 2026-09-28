package dev.aryel.dbms

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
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

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        database = DatabaseBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        NotificationsBridge.register(this, flutterEngine.dartExecutor.binaryMessenger)
        files = ResultFilesBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        // Versión real del paquete instalado (la de pubspec.yaml que usó Gradle).
        app = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.aryel.dbms/app").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "info") return@setMethodCallHandler result.notImplemented()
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
