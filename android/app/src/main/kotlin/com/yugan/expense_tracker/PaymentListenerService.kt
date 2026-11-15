package com.yugan.expense_tracker

import android.app.Notification
import android.content.Context
import android.content.Intent
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import io.flutter.plugin.common.EventChannel
import org.json.JSONArray
import org.json.JSONObject

/**
 * Listens for payment notifications and forwards the raw notification text to
 * Flutter via the "expense/notifications" event channel.
 *
 * Which apps are captured is NOT hard-coded any more: the user picks them in
 * the app's settings, the list is persisted here in native SharedPreferences
 * (so the service still works when Flutter is not running) and read on each
 * notification.
 *
 * Amount/merchant parsing and persistence happen on the Dart side so the rules
 * (including user-defined regex templates) stay editable without native work.
 */
class PaymentListenerService : NotificationListenerService() {

    companion object {
        private const val PREFS = "capture_prefs"
        private const val KEY_PKGS = "pkgs"
        private const val KEY_QUEUE = "pending_queue"

        /** True only while the OS actually has this listener bound. */
        private const val KEY_CONNECTED = "listener_connected"

        fun isConnected(context: Context): Boolean =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_CONNECTED, false)

        private fun setConnected(context: Context, value: Boolean) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_CONNECTED, value)
                .apply()
        }

        /** How many notifications to keep while Flutter is not attached. */
        private const val QUEUE_MAX = 50

        /** Used only before the user ever saves a selection. */
        val DEFAULT_PACKAGES: Set<String> = setOf(
            "com.touchngo.tngwallet",   // Touch 'n Go eWallet
            "my.com.boost.myboostapp",  // Boost eWallet
        )

        @Volatile
        private var eventSink: EventChannel.EventSink? = null

        @Volatile
        private var cachedPackages: Set<String>? = null

        /** Live instance, used to read notifications that are already posted. */
        @Volatile
        private var connected: PaymentListenerService? = null

        /** Snapshot of the status-bar notifications posted by the captured apps. */
        fun activeNotifications(context: Context): List<Map<String, Any?>> {
            val svc = connected ?: return emptyList()
            val pkgs = capturePackages(context)
            val out = ArrayList<Map<String, Any?>>()
            try {
                for (sbn in svc.activeNotifications ?: emptyArray()) {
                    val pkg = sbn.packageName ?: continue
                    if (pkg !in pkgs) continue
                    val extras = sbn.notification?.extras ?: continue
                    val title =
                        extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
                    val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
                        ?: extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
                        ?: ""
                    if (text.isBlank() && title.isBlank()) continue
                    out.add(
                        mapOf(
                            "package" to pkg,
                            "title" to title,
                            "text" to text,
                            "time" to sbn.postTime
                        )
                    )
                }
            } catch (_: Throwable) {
            }
            return out
        }

        fun setEventSink(sink: EventChannel.EventSink?) {
            eventSink = sink
        }

        /** Packages selected by the user; persisted so the service survives restarts. */
        fun capturePackages(context: Context): Set<String> {
            cachedPackages?.let { return it }
            val stored = context
                .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getStringSet(KEY_PKGS, null)
            val resolved = if (stored.isNullOrEmpty()) DEFAULT_PACKAGES else stored
            cachedPackages = resolved
            return resolved
        }

        /**
         * Stores a payload when no Dart side is attached (app swiped away or
         * still starting up). It is replayed on the next listen, so payments
         * are not lost while the recorder app is closed.
         */
        fun enqueue(context: Context, payload: Map<String, Any?>) {
            try {
                val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                val arr = JSONArray(prefs.getString(KEY_QUEUE, "[]") ?: "[]")
                arr.put(
                    JSONObject()
                        .put("package", payload["package"].toString())
                        .put("title", payload["title"].toString())
                        .put("text", payload["text"].toString())
                        .put("time", (payload["time"] as? Long) ?: System.currentTimeMillis())
                )
                val trimmed = JSONArray()
                val start = maxOf(0, arr.length() - QUEUE_MAX)
                for (i in start until arr.length()) trimmed.put(arr.get(i))
                prefs.edit().putString(KEY_QUEUE, trimmed.toString()).apply()
            } catch (_: Throwable) {
            }
        }

        /** Returns (and clears) the notifications buffered while detached. */
        fun drainQueue(context: Context): List<Map<String, Any?>> {
            val out = ArrayList<Map<String, Any?>>()
            try {
                val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                val raw = prefs.getString(KEY_QUEUE, null) ?: return out
                prefs.edit().putString(KEY_QUEUE, "[]").apply()
                val arr = JSONArray(raw)
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    out.add(
                        mapOf(
                            "package" to o.optString("package"),
                            "title" to o.optString("title"),
                            "text" to o.optString("text"),
                            "time" to o.optLong("time", System.currentTimeMillis())
                        )
                    )
                }
            } catch (_: Throwable) {
            }
            return out
        }

        fun saveCapturePackages(context: Context, pkgs: List<String>) {
            val set = pkgs.toSet()
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putStringSet(KEY_PKGS, set)
                .apply()
            cachedPackages = set
        }
    }

    override fun onListenerConnected() {
        connected = this
        setConnected(this, true)
    }

    override fun onListenerDisconnected() {
        if (connected === this) connected = null
        setConnected(this, false)
    }

    override fun onUnbind(intent: Intent?): Boolean {
        // The OS unbinds us after an app update even though the permission still
        // reads "allowed" in Settings; that is why recording only resumed after
        // the user toggled the switch. Track it so the UI can prompt.
        connected = null
        setConnected(this, false)
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        if (connected === this) connected = null
        setConnected(this, false)
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val pkg = sbn.packageName ?: return
        if (pkg !in capturePackages(this)) return

        val notification = sbn.notification ?: return
        val extras = notification.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
            ?: extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString() ?: ""

        if (text.isBlank()) return

        val payload = mapOf(
            "package" to pkg,
            "title" to title,
            "text" to text,
            "time" to sbn.postTime
        )
        val sink = eventSink
        if (sink != null) {
            sink.success(payload)
        } else {
            // Flutter is not attached (app closed / starting): buffer it so the
            // record is created the next time the app opens.
            enqueue(this, payload)
        }
    }
}
