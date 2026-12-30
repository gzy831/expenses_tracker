import 'dart:async';

import 'package:flutter/services.dart';

import '../db/database_helper.dart';
import '../models/expense.dart';
import 'currency_rates.dart';
import 'expense_parser.dart';
import 'parse_template_store.dart';
import 'pending_store.dart';
import 'place_store.dart';
import 'settings_store.dart';

/// Bridges native notification capture with the Dart side.
///
///  * Event channel `expense/notifications` — native pushes raw notification
///    payloads ({package, title, text, time}) for the apps the user selected.
///  * Method channel `expense/state` — permission state, the installed-app
///    list, the currently posted notifications, and pushing the capture
///    selection down to native storage.
class NotificationListenerBridge {
  NotificationListenerBridge._();

  static const EventChannel _events = EventChannel('expense/notifications');
  static const MethodChannel _state = MethodChannel('expense/state');

  static StreamSubscription<dynamic>? _sub;

  /// True if this app has notification-listener permission.
  static Future<bool> listenerEnabled() async {
    try {
      final r = await _state.invokeMethod<bool>('listenerEnabled');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system notification-access page where the listener is granted.
  /// After an APK update Android sometimes drops the binding, and only the user
  /// can re-enable it (there is no programmatic grant).
  /// True only when the OS actually has our listener bound. Android unbinds it
  /// after an update even though Settings still shows the permission as on.
  static Future<bool> listenerConnected() async {
    try {
      final r = await _state.invokeMethod<bool>('listenerConnected');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Asks the system to rebind the listener (no permission prompt).
  static Future<void> requestRebind() async {
    try {
      await _state.invokeMethod('requestRebindListener');
    } catch (_) {}
  }

  static Future<void> openListenerSettings() async {
    try {
      await _state.invokeMethod('openListenerSettings');
    } catch (_) {
      // Nothing to do: the user can still open it from 设置 → 通知读取.
    }
  }

  /// Every launchable app on the device, as {package, label}. Used by the
  /// "which apps to capture" picker.
  static Future<List<Map<String, String>>> listLauncherApps() async {
    try {
      final raw = await _state.invokeMethod<List<dynamic>>('listLauncherApps');
      if (raw == null) return [];
      return raw.map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return {
          'package': (m['package'] ?? '').toString(),
          'label': (m['label'] ?? '').toString(),
        };
      }).where((e) => e['package']!.isNotEmpty).toList();
    } catch (_) {
      return [];
    }
  }

  /// Notifications currently posted in the status bar. Used by the
  /// "scan existing notifications" screen to backfill missed payments.
  static Future<List<Map<String, dynamic>>> listActiveNotifications() async {
    try {
      final raw =
          await _state.invokeMethod<List<dynamic>>('activeNotifications');
      if (raw == null) return [];
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  /// Pushes the currently selected packages to native storage so the listener
  /// service can filter notifications even when Flutter is not running.
  static Future<void> syncCapturePackages() async {
    try {
      final pkgs = await SettingsStore.getSupportedPackages();
      await _state.invokeMethod('setCapturePackages', {'packages': pkgs});
    } catch (_) {
      // Native side unavailable (e.g. unit tests) — ignore.
    }
  }

  /// Starts listening to payment notifications and persisting parsed expenses.
  /// Called once after the database is ready. [onNew] fires after a record is
  /// inserted; [onPending] fires when a notification was queued for the user
  /// to classify.
  static void start(
    DatabaseHelper db, {
    VoidCallback? onNew,
    VoidCallback? onPending,
  }) {
    if (_sub != null) return;

    // Keep native filter in sync with the user's saved selection.
    syncCapturePackages();

    _sub = _events.receiveBroadcastStream().listen((event) async {
      try {
        final map = Map<String, dynamic>.from(event as Map);
        final pkg = map['package'] as String? ?? '';
        final title = map['title'] as String? ?? '';
        final text = map['text'] as String? ?? '';
        final time = (map['time'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch;

        if (!await SettingsStore.isAutoCapture()) return;
        final supported = await SettingsStore.getSupportedPackages();
        if (!supported.contains(pkg)) return;

        final combined = '$title $text';

        // 1. An explicit ignore rule for this app wins over everything.
        final decision = await ParseTemplateStore.decide(pkg, title, text);
        if (decision != null &&
            (decision.ignore ||
                decision.hitsIgnoreKeyword(title, text))) {
          return;
        }

        // 2. Global "not an expense" keywords (OTP, promo...) are skipped
        //    unless a template explicitly says otherwise.
        if (decision == null) {
          final keywords = await SettingsStore.getIgnoreKeywords();
          if (keywords.any((k) => ParseTemplateStore.keywordHit(combined, k))) {
            return;
          }
        }

        final parsed = await ExpenseParser.parseAsync(title, text, pkg: pkg);

        if (parsed.amount == null) {
          // Nothing usable — ask the user instead of guessing.
          if (decision == null && await SettingsStore.isAskBeforeAdd()) {
            await PendingStore.add(PendingNotification(
              id: DateTime.now().microsecondsSinceEpoch.toString(),
              package: pkg,
              title: title,
              text: text,
              time: time,
            ));
            onPending?.call();
          }
          return;
        }

        // Payer defaults to the one configured in Settings.
        final defaultPayer = await SettingsStore.getDefaultPayer();
        final isForeign = parsed.currency != 'RM';

        // The notification's own currency decides the record's currency; the
        // RM value is what every total sums, so convert with the configured
        // rate and keep both numbers on the row.
        var amount = parsed.amount!;
        double? fxRate;
        double? currencyAmount;
        if (isForeign) {
          currencyAmount = parsed.amount;
          final rate = await CurrencyRates.rateToMyr(parsed.currency);
          if (rate != null) {
            fxRate = rate;
            amount = parsed.amount! * rate;
          }
        }

        // Shop / location: template values first, then the saved place that
        // matches this shop (single match => auto fill; multiple => leave the
        // address blank and let the user pick — the list flags it).
        var address = parsed.address;
        double? lat = parsed.lat;
        double? lng = parsed.lng;
        if (parsed.placeAllowed && address.isEmpty && parsed.shop.isNotEmpty) {
          final saved = await PlaceStore.forShop(parsed.shop);
          if (saved.length == 1) {
            address = saved.first.address;
            lat = saved.first.lat;
            lng = saved.first.lng;
          }
        }

        // The template decides what this notification is: 支出, 收入 or 还款.
        final kind = parsed.kind;
        final isTransfer = kind == RecordKind.transfer;
        final expense = Expense(
          amount: amount,
          kind: kind,
          merchant: parsed.merchant,
          shop: parsed.shop,
          category:
              isTransfer && parsed.category == '其他' ? '转账' : parsed.category,
          subCategory: isTransfer && parsed.subCategory.isEmpty
              ? '还款'
              : parsed.subCategory,
          counterparty: isTransfer ? parsed.counterparty : '',
          paymentMethod: parsed.paymentMethod,
          // Keep the notification headline (title) in the note, otherwise the
          // record loses context such as "Maybank2u: Card Transaction".
          note: title.trim().isEmpty ? text : '${title.trim()} · $text',
          sourcePkg: pkg,
          rawText: combined,
          createdAt: time,
          payer: defaultPayer,
          currency: parsed.currency,
          location: address,
          locationLat: lat,
          locationLng: lng,
          // Original amount + the rate actually used, so the edit form can
          // show "£10.00 @ 5.95 → RM 59.50".
          currencyAmount: currencyAmount,
          fxRate: fxRate,
          placeEnabled: parsed.placeAllowed,
        );
        await _insertIfNew(db, expense);
        onNew?.call();
      } catch (_) {
        // Ignore malformed payloads; never crash the listener.
      }
    });
  }

  static Future<void> _insertIfNew(DatabaseHelper db, Expense e) async {
    final rows = await db.query(
      'SELECT id FROM expenses WHERE amount = ? AND source_pkg = ? '
      'AND created_at = ?',
      [e.amount, e.sourcePkg, e.createdAt],
    );
    if (rows.isNotEmpty) return; // already recorded
    await db.insert(e.toMap());
  }
}
