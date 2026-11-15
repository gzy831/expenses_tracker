import 'package:shared_preferences/shared_preferences.dart';

/// Small typed wrapper around [SharedPreferences] for app settings.
class SettingsStore {
  SettingsStore._();

  static const _kAutoCapture = 'auto_capture';
  static const _kSupportedPkgs = 'supported_pkgs';
  static const _kDefaultPayer = 'default_payer';
  static const _kDefaultCurrency = 'default_currency';
  static const _kAskBeforeAdd = 'ask_before_add';
  static const _kIgnoreKeywords = 'ignore_keywords';

  /// Which app 导航 should use: 'ask' (system Open-with picker, where Android
  /// remembers the default), 'google' or 'waze'.
  static const _kMapApp = 'map_app';

  /// Keywords that always mean "not an expense" (verification codes, promos).
  static const List<String> defaultIgnoreKeywords = [
    'otp',
    '验证码',
    'verification code',
    'do not share',
    'promotion',
    'promo',
    'cashback campaign',
  ];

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

  /// When true, a notification that no template rules on is queued and the
  /// user is asked 记账 / 忽略 instead of being recorded silently.
  /// Optional Google Places API key. Empty => the app keeps using the free
  /// OpenStreetMap stack. Google's free tier covers ~5,000 text searches a
  /// month, far beyond personal use.
  static const _kPlacesKey = 'google_places_key';

  static Future<String> getPlacesKey() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kPlacesKey) ?? '';
  }

  static Future<void> setPlacesKey(String value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kPlacesKey, value.trim());
  }

  static Future<String> getMapApp() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kMapApp) ?? 'ask';
  }

  static Future<void> setMapApp(String value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kMapApp, value);
  }

  static Future<bool> isAskBeforeAdd() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kAskBeforeAdd) ?? true;
  }

  static Future<void> setAskBeforeAdd(bool value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kAskBeforeAdd, value);
  }

  static Future<List<String>> getIgnoreKeywords() async {
    final sp = await SharedPreferences.getInstance();
    final list = sp.getStringList(_kIgnoreKeywords);
    return list ?? List.of(defaultIgnoreKeywords);
  }

  static Future<void> setIgnoreKeywords(List<String> value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList(_kIgnoreKeywords, value);
  }
}
