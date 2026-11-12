import 'dart:async';

import 'package:flutter/services.dart';

import '../db/database_helper.dart';
import '../models/expense.dart';
import 'expense_parser.dart';
import 'settings_store.dart';

/// Bridges native notification capture with the Dart side.
///
///  * Event channel `expense/notifications` — native pushes raw notification
///    payloads ({package, title, text, time}) for the apps the user selected.
///  * Method channel `expense/state` — permission state, the installed-app
///    list, and pushing the capture selection down to native storage.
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
  /// inserted so the caller can refresh its UI.
  static void start(DatabaseHelper db, {VoidCallback? onNew}) {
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

        final parsed = await ExpenseParser.parseAsync(title, text, pkg: pkg);
        if (parsed.amount == null) return;

        // Payer defaults to the one configured in Settings.
        final defaultPayer = await SettingsStore.getDefaultPayer();
        final isForeign = parsed.currency != 'RM';

        final expense = Expense(
          amount: parsed.amount!,
          merchant: parsed.merchant,
          category: parsed.category,
          subCategory: parsed.subCategory,
          paymentMethod: parsed.paymentMethod,
          note: text,
          sourcePkg: pkg,
          rawText: text,
          createdAt: time,
          payer: defaultPayer,
          currency: parsed.currency,
          // Foreign-currency captures keep the original amount; the user can
          // fill in the FX rate afterwards from the edit form.
          currencyAmount: isForeign ? parsed.amount : null,
          fxRate: null,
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
