import 'package:shared_preferences/shared_preferences.dart';

/// Small typed wrapper around [SharedPreferences] for app settings.
class SettingsStore {
  SettingsStore._();

  static const _kAutoCapture = 'auto_capture';
  static const _kSupportedPkgs = 'supported_pkgs';
  static const _kDefaultPayer = 'default_payer';
  static const _kDefaultCurrency = 'default_currency';

  static const List<String> defaultPackages = [
    'com.touchngo.tngwallet', // Touch 'n Go eWallet
    'my.com.boost.myboostapp', // Boost eWallet
  ];

  static Future<bool> isAutoCapture() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kAutoCapture) ?? true;
  }

  static Future<void> setAutoCapture(bool value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kAutoCapture, value);
  }

  static Future<List<String>> getSupportedPackages() async {
    final sp = await SharedPreferences.getInstance();
    final list = sp.getStringList(_kSupportedPkgs);
    return list ?? List.of(defaultPackages);
  }

  static Future<void> setSupportedPackages(List<String> value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList(_kSupportedPkgs, value);
  }

  static Future<String> getDefaultPayer() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kDefaultPayer) ?? '';
  }

  static Future<void> setDefaultPayer(String value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kDefaultPayer, value);
  }

  static Future<String> getDefaultCurrency() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kDefaultCurrency) ?? 'RM';
  }

  static Future<void> setDefaultCurrency(String value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kDefaultCurrency, value);
  }
}
