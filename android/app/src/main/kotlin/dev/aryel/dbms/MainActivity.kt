package dev.aryel.dbms

import android.content.Intent
import dev.aryel.dbms.files.ResultFilesBridge
import dev.aryel.dbms.database.DatabaseBridge
import dev.aryel.dbms.notifications.NotificationsBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var database: DatabaseBridge? = null
    private var files: ResultFilesBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        database = DatabaseBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        NotificationsBridge.register(this, flutterEngine.dartExecutor.binaryMessenger)
        files = ResultFilesBridge(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (files?.onActivityResult(requestCode, resultCode, data) == true) return
        if (database?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        files?.close()
        files = null
        database?.close()
        database = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
