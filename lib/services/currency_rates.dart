import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Converts a notification's own currency into RM so every record can be
/// summed in one column.
///
/// A rate is only a number the user can change: the defaults below are seeded
/// once and every edit is stored in SharedPreferences, so an old rate can never
/// silently come back.
class CurrencyRates {
  CurrencyRates._();

  static const _key = 'currency_rates';

  /// Seed values (approximate; the user can overwrite any of them).
  static const Map<String, double> defaults = {
    'RM': 1.0,
    'MYR': 1.0,
    'USD': 4.70,
    'SGD': 3.45,
    'EUR': 5.10,
    'GBP': 5.95,
    'AUD': 3.05,
    'CNY': 0.65,
    'JPY': 0.030,
    'THB': 0.13,
    'INR': 0.055,
    'IDR': 0.00029,
    'PHP': 0.082,
    'HKD': 0.60,
    'VND': 0.00019,
  };

  /// Rates as currently configured (defaults merged with user edits).
  static Future<Map<String, double>> all() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    final map = Map<String, double>.from(defaults);
    if (raw != null && raw.isNotEmpty) {
      try {
        final stored = jsonDecode(raw) as Map;
        stored.forEach((k, v) {
          final n = (v as num?)?.toDouble();
          if (n != null && n > 0) map[k.toString().toUpperCase()] = n;
        });
      } catch (_) {
        // keep the seeds
      }
    }
    return map;
  }

  /// How many RM one unit of [code] is worth. RM is always 1; an unknown code
  /// returns null so the caller can keep the original amount visible instead
  /// of inventing a rate.
  static Future<double?> rateToMyr(String code) async {
    final c = code.trim().toUpperCase();
    if (c.isEmpty || c == 'RM' || c == 'MYR') return 1.0;
    final rates = await all();
    return rates[c];
  }

  static Future<void> setRate(String code, double rate) async {
    final c = code.trim().toUpperCase();
    if (c.isEmpty || rate <= 0) return;
    final sp = await SharedPreferences.getInstance();
    final stored = <String, double>{};
    final raw = sp.getString(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        (jsonDecode(raw) as Map).forEach((k, v) {
          final n = (v as num?)?.toDouble();
          if (n != null) stored[k.toString()] = n;
        });
      } catch (_) {
        // start over from an empty override map
      }
    }
    stored[c] = rate;
    await sp.setString(_key, jsonEncode(stored));
  }
}
