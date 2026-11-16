package com.yugan.expense_tracker

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Geocoder
import android.os.Build
import android.provider.Settings
import android.service.notification.NotificationListenerService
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
                    // Whether the OS currently keeps our listener bound.
                    "listenerConnected" -> {
                        result.success(PaymentListenerService.isConnected(this))
                    }
                    // Best-effort rebind: works when the permission is still
                    // granted but the service was unbound (happens after an
                    // app update). Never grants anything by itself.
                    "requestRebindListener" -> {
                        try {
                            NotificationListenerService.requestRebind(
                                ComponentName(this, PaymentListenerService::class.java)
                            )
                        } catch (_: Exception) {
                        }
                        result.success(true)
                    }
                    // Jumps straight to THIS app's notification-access page
                    // (Android 11+ has a per-app screen); older versions fall
                    // back to the list of apps that can read notifications.
                    "openListenerSettings" -> {
                        // Everything here is best-effort: a Settings screen the
                        // OEM does not implement must never take the app down.
                        var ok = false
                        try {
                            val component =
                                ComponentName(this, PaymentListenerService::class.java)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                try {
                                    val detail = Intent(
                                        Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS
                                    ).apply {
                                        putExtra(
                                            Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                                            component.flattenToString()
                                        )
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    if (packageManager.resolveActivity(detail, 0) != null) {
                                        startActivity(detail)
                                        ok = true
                                    }
                                } catch (_: Throwable) {
                                    ok = false
                                }
                            }
                            if (!ok) {
                                val list = Intent(
                                    Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS
                                ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                                startActivity(list)
                                ok = true
                            }
                        } catch (_: Throwable) {
                            ok = false
                        }
                        result.success(ok)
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
                    // SHA-1 of the signing certificate, used for the
                    // X-Android-Cert header so a Places key restricted to this
                    // Android app still works from a plain HTTPS call.
                    "signingSha1" -> {
                        try {
                            val pm = packageManager
                            val info = if (android.os.Build.VERSION.SDK_INT >= 28) {
                                pm.getPackageInfo(
                                    packageName,
                                    android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                pm.getPackageInfo(
                                    packageName,
                                    android.content.pm.PackageManager.GET_SIGNATURES
                                )
                            }
                            val sigs = if (android.os.Build.VERSION.SDK_INT >= 28) {
                                info.signingInfo?.apkContentsSigners
                            } else {
                                @Suppress("DEPRECATION")
                                info.signatures
                            }
                            val bytes = sigs?.firstOrNull()?.toByteArray()
                            if (bytes == null) {
                                result.success("")
                            } else {
                                val md = java.security.MessageDigest.getInstance("SHA-1")
                                val hex = md.digest(bytes).joinToString("") {
                                    String.format("%02X", it)
                                }
                                result.success(hex)
                            }
                        } catch (e: Exception) {
                            result.success("")
                        }
                    }
                    // Opens the picked place in a navigation app. Google Maps and
                    // Waze both accept a plain search/navigate URL, so no SDK or
                    // API key is needed for "click to navigate".
                    // Opens the picked place in a navigation app.
                    //   app = "ask"    -> plain geo: intent, Android shows the
                    //                     Open-with sheet and remembers the
                    //                     default once the user taps 始终.
                    //   app = "google" -> Google Maps only.
                    //   app = "waze"   -> Waze only.
                    "openMap" -> {
                        val query = call.argument<String>("query") ?: ""
                        val lat = call.argument<Double>("lat")
                        val lng = call.argument<Double>("lng")
                        val app = call.argument<String>("app") ?: "ask"
                        val label = java.net.URLEncoder.encode(query, "UTF-8")
                        val hasPoint = lat != null && lng != null
                        if (!hasPoint && query.isBlank()) {
                            result.error("empty", "没有可导航的地址", null)
                            return@setMethodCallHandler
                        }
                        fun geoIntent(): Intent {
                            val q = if (query.isBlank()) "$lat,$lng" else query
                            val suffix = if (label.isEmpty()) "" else "?q=$label"
                            return Intent(
                                Intent.ACTION_VIEW,
                                android.net.Uri.parse("geo:$lat,$lng$suffix")
                            )
                        }
                        val intent: Intent = when (app) {
                            "google" -> {
                                if (!hasPoint) {
                                    Intent(
                                        Intent.ACTION_VIEW,
                                        android.net.Uri.parse(
                                            "https://www.google.com/maps/search/?api=1&query=$label"
                                        )
                                    )
                                } else {
                                    geoIntent().setPackage("com.google.android.apps.maps")
                                }
                            }
                            "waze" -> {
                                if (hasPoint) {
                                    Intent(
                                        Intent.ACTION_VIEW,
                                        android.net.Uri.parse(
                                            "waze://?ll=$lat,$lng&navigate=yes"
                                        )
                                    ).setPackage("com.waze")
                                } else {
                                    Intent(
                                        Intent.ACTION_VIEW,
                                        android.net.Uri.parse(
                                            "https://waze.com/ul?q=$label&navigate=yes"
                                        )
                                    )
                                }
                            }
                            else -> {
                                if (!hasPoint) {
                                    Intent(
                                        Intent.ACTION_VIEW,
                                        android.net.Uri.parse(
                                            "https://www.google.com/maps/search/?api=1&query=$label"
                                        )
                                    )
                                } else {
                                    geoIntent()
                                }
                            }
                        }
                        try {
                            // "ask" carries no package filter, so Android shows
                            // the Open-with sheet and offers 始终 for geo: links.
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            // Package-specific app missing: fall back to the
                            // generic Open-with sheet instead of failing.
                            try {
                                val fallback = if (hasPoint) geoIntent() else Intent(
                                    Intent.ACTION_VIEW,
                                    android.net.Uri.parse(
                                        "https://www.google.com/maps/search/?api=1&query=$label"
                                    )
                                )
                                startActivity(fallback)
                                result.success(true)
                            } catch (e2: Exception) {
                                result.error("no_app", e2.message, null)
                            }
                        }
                    }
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
