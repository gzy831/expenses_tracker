package com.yugan.expense_tracker

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Geocoder
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Event channel: native -> Dart, push captured payment notifications.
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "expense/notifications")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    PaymentListenerService.setEventSink(events)
                    // Replay payments captured while the app was closed.
                    for (queued in PaymentListenerService.drainQueue(this@MainActivity)) {
                        events?.success(queued)
                    }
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
                    // Notifications already sitting in the status bar. Lets the
                    // user backfill payments that were missed while the app was
                    // not running / before the app was whitelisted.
                    "activeNotifications" -> {
                        Thread {
                            val list = PaymentListenerService.activeNotifications(this)
                            runOnUiThread { result.success(list) }
                        }.start()
                    }
                    "getCapturePackages" -> {
                        val pkgs = PaymentListenerService.capturePackages(this)
                        result.success(pkgs.toList())
                    }
                    // Coordinates -> readable address, using the platform geocoder
                    // (works without OSM reachability; the Dart side falls back to
                    // Nominatim only when this returns nothing).
                    "reverseGeocode" -> {
                        val lat = call.argument<Double>("lat")
                        val lng = call.argument<Double>("lng")
                        if (lat == null || lng == null) {
                            result.success("")
                        } else {
                            Thread {
                                val address = try {
                                    if (!Geocoder.isPresent()) {
                                        ""
                                    } else {
                                        val g = Geocoder(this, Locale.getDefault())
                                        val list = g.getFromLocation(lat, lng, 1)
                                        if (list.isNullOrEmpty()) {
                                            ""
                                        } else {
                                            list[0].getAddressLine(0) ?: ""
                                        }
                                    }
                                } catch (e: Exception) {
                                    ""
                                }
                                runOnUiThread { result.success(address) }
                            }.start()
                        }
                    }
                    // Shop name -> candidate places near the current position.
                    "geocodeSearch" -> {
                        val q = call.argument<String>("query") ?: ""
                        val lat = call.argument<Double>("lat")
                        val lng = call.argument<Double>("lng")
                        if (q.isBlank()) {
                            result.success(emptyList<Map<String, Any?>>())
                        } else {
                            Thread {
                                val out = ArrayList<Map<String, Any?>>()
                                try {
                                    if (Geocoder.isPresent()) {
                                        val g = Geocoder(this, Locale.getDefault())
                                        val list = if (lat != null && lng != null) {
                                            val span = 0.3
                                            g.getFromLocationName(
                                                q, 8,
                                                lat - span, lng - span, lat + span, lng + span
                                            )
                                        } else {
                                            g.getFromLocationName(q, 8)
                                        }
                                        list?.forEach { a ->
                                            val line = a.getAddressLine(0) ?: ""
                                            val name = (a.featureName ?: "").ifBlank {
                                                line.split(",").firstOrNull()?.trim() ?: q
                                            }
                                            out.add(
                                                mapOf(
                                                    "name" to name,
                                                    "address" to line,
                                                    "lat" to a.latitude,
                                                    "lng" to a.longitude
                                                )
                                            )
                                        }
                                    }
                                } catch (e: Exception) {
                                    // Instrumentation geocoder throws in emulators; Dart
                                    // falls back to the OSM endpoint.
                                }
                                runOnUiThread { result.success(out) }
                            }.start()
                        }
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
