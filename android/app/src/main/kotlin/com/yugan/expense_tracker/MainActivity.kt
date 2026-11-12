package com.yugan.expense_tracker

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Event channel: native -> Dart, push captured payment notifications.
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "expense/notifications")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    PaymentListenerService.setEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    PaymentListenerService.setEventSink(null)
                }
            })

        // Method channel: Dart -> native, permission state + app selection + parsing.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "expense/state")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listenerEnabled" -> {
                        val cn = ComponentName(this, PaymentListenerService::class.java)
                        val flat = Settings.Secure.getString(
                            contentResolver,
                            "enabled_notification_listeners"
                        )
                        val enabled = flat?.split(':')?.any {
                            ComponentName.unflattenFromString(it) == cn
                        } == true
                        result.success(enabled)
                    }
                    "openListenerSettings" -> {
                        val intent = Intent(
                            "android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS"
                        )
                        startActivity(intent)
                        result.success(null)
                    }
                    // Returns every launchable app so the user can pick which
                    // payment/bank apps should be captured.
                    "listLauncherApps" -> {
                        Thread {
                            val list = queryLauncherApps()
                            runOnUiThread { result.success(list) }
                        }.start()
                    }
                    "setCapturePackages" -> {
                        val pkgs = call.argument<List<String>>("packages") ?: emptyList()
                        PaymentListenerService.saveCapturePackages(this, pkgs)
                        result.success(true)
                    }
                    "getCapturePackages" -> {
                        val pkgs = PaymentListenerService.capturePackages(this)
                        result.success(pkgs.toList())
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun queryLauncherApps(): List<Map<String, Any?>> {
        val pm = packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val resolved = pm.queryIntentActivities(intent, PackageManager.MATCH_ALL)
        val seen = HashSet<String>()
        val out = ArrayList<Map<String, Any?>>()
        for (info in resolved) {
            val pkg = info.activityInfo?.packageName ?: continue
            if (pkg == this.packageName) continue      // skip ourselves
            if (!seen.add(pkg)) continue               // one entry per package
            val label = info.loadLabel(pm)?.toString() ?: pkg
            out.add(mapOf("package" to pkg, "label" to label))
        }
        out.sortWith(compareBy({ (it["label"] as String).lowercase() }))
        return out
    }
}
