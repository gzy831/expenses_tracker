import '../db/expense_repository.dart';
import '../models/expense.dart';
import 'currency_rates.dart';
import 'expense_parser.dart';
import 'parse_template_store.dart';
import 'place_store.dart';
import 'settings_store.dart';

/// Turns one raw notification into an [Expense] and stores it.
///
/// Shared by the live listener, the "待确认通知" screen and the
/// "扫描当前通知" screen so all three produce identical records.
class CaptureImporter {
  CaptureImporter._();

  /// Returns the stored expense, or null when no amount could be extracted.
  static Future<Expense?> import({
    required String pkg,
    required String title,
    required String text,
    int? time,
    bool openAsNew = false,
    bool force = false,
  }) async {
    // An ignore rule is a rule: 补录 / 扫描 must not slip past it either —
    // unless the user explicitly asks to record the notification anyway.
    final decision = await ParseTemplateStore.decide(pkg, title, text);
    if (!force &&
        decision != null &&
        (decision.ignore || decision.hitsIgnoreKeyword(title, text))) {
      return null;
    }
    final parsed = await ExpenseParser.parseAsync(title, text, pkg: pkg);
    if (parsed.amount == null) return null;

    final payer = await SettingsStore.getDefaultPayer();
    final stamp = time ?? DateTime.now().millisecondsSinceEpoch;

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

    var amount = parsed.amount!;
    double? fxRate;
    double? currencyAmount;
    if (parsed.currency != 'RM') {
      currencyAmount = parsed.amount;
      final rate = await CurrencyRates.rateToMyr(parsed.currency);
      if (rate != null) {
        fxRate = rate;
        amount = parsed.amount! * rate;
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
      note: title.trim().isEmpty ? text : '${title.trim()} · $text',
      sourcePkg: pkg,
      rawText: '$title $text'.trim(),
      createdAt: stamp,
      payer: payer,
      currency: parsed.currency,
      location: address,
      locationLat: lat,
      locationLng: lng,
      currencyAmount: currencyAmount,
      fxRate: fxRate,
      placeEnabled: parsed.placeAllowed,
    );
    final stored = await ExpenseRepository.instance.add(expense);
    return stored;
  }
}
