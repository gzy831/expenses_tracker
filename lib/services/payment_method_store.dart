import 'package:shared_preferences/shared_preferences.dart';

import '../models/expense.dart';

/// Runtime-editable list of payment methods.
///
/// Built-ins from [PaymentMethods.all] stay as the seed; anything the user
/// adds ("Maybank Visa 2607", "CIMB 转账", "现金") is persisted and merged on
/// top, so several cards can be tracked separately and the statistics can be
/// grouped per payment method.
class PaymentMethodStore {
  PaymentMethodStore._();

  static const _kCustom = 'catalog_payment_methods';

  /// Every selectable payment method: built-in first, then user additions.
  static Future<List<String>> getMethods() async {
    final sp = await SharedPreferences.getInstance();
    final custom = sp.getStringList(_kCustom) ?? const <String>[];
    final out = <String>[...PaymentMethods.all];
    for (final m in custom) {
      final t = m.trim();
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }
    return out;
  }

  static Future<bool> isCustom(String name) async {
    final sp = await SharedPreferences.getInstance();
    final custom = sp.getStringList(_kCustom) ?? const <String>[];
    return custom.contains(name.trim());
  }

  static Future<void> add(String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    final sp = await SharedPreferences.getInstance();
    final custom = sp.getStringList(_kCustom) ?? <String>[];
    if (!custom.contains(n)) custom.add(n);
    await sp.setStringList(_kCustom, custom);
  }

  /// Removes a user-added method. Built-ins are never deleted from
  /// [PaymentMethods.all] (existing records may still reference them).
  static Future<void> remove(String name) async {
    final sp = await SharedPreferences.getInstance();
    final custom = sp.getStringList(_kCustom) ?? <String>[];
    custom.removeWhere((e) => e == name.trim());
    await sp.setStringList(_kCustom, custom);
  }
}
