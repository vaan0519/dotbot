package com.appdev.dotbot

import android.app.ActivityManager
import android.content.Context
import android.os.StatFs
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Phone memory and free space, so the app can recommend an on-device model.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dotbot/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> {
                    val mi = ActivityManager.MemoryInfo()
                    (getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(mi)
                    val dir = getExternalFilesDir(null) ?: filesDir
                    result.success(mapOf("ram" to mi.totalMem, "free" to StatFs(dir.path).availableBytes))
                }
                else -> result.notImplemented()
            }
        }
    }
}
