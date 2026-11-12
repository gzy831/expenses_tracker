package com.yugan.expense_tracker

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import io.flutter.plugin.common.EventChannel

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

        /** Used only before the user ever saves a selection. */
        val DEFAULT_PACKAGES: Set<String> = setOf(
            "com.touchngo.tngwallet",   // Touch 'n Go eWallet
            "my.com.boost.myboostapp",  // Boost eWallet
        )

        @Volatile
        private var eventSink: EventChannel.EventSink? = null

        @Volatile
        private var cachedPackages: Set<String>? = null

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

        fun saveCapturePackages(context: Context, pkgs: List<String>) {
            val set = pkgs.toSet()
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putStringSet(KEY_PKGS, set)
                .apply()
            cachedPackages = set
        }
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
        eventSink?.success(payload)
    }
}
