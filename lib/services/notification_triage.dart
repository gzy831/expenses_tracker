import '../models/expense.dart';
import 'expense_parser.dart';
import 'parse_template_store.dart';
import 'settings_store.dart';

/// What a single notification would do if it were imported right now.
enum TriageKind {
  /// A usable amount was found — the user only needs to confirm.
  recordable,

  /// A rule says this notification must not become an expense (an app filter
  /// word, an ignore template, or a global keyword such as OTP / promo).
  ignored,

  /// Nothing rules it out, but no amount can be extracted yet.
  unparsable,
}

class TriageResult {
  final TriageKind kind;

  /// Why, in words the user can act on ("过滤词「promo」" / "模板「TNB」取不到金额").
  final String reason;

  /// Amount found, only for [TriageKind.recordable].
  final double? amount;

  /// What the template already pinned for this notification, so the scan card
  /// can show it before the record exists. Empty when nothing was resolved.
  final String shop;
  final String payment;
  final String category;

  /// What the matching template makes of it: 支出 / 收入 / 还款.
  final String recordKind;

  const TriageResult(
    this.kind, {
    this.reason = '',
    this.amount,
    this.shop = '',
    this.payment = '',
    this.category = '',
    this.recordKind = RecordKind.expense,
  });

  /// The resolved fields as one line, empty when none of them is known.
  String get preview => [
        if (recordKind != RecordKind.expense) RecordKind.label(recordKind),
        if (shop.trim().isNotEmpty) shop.trim(),
        if (payment.trim().isNotEmpty) '付款 ${payment.trim()}',
        if (category.trim().isNotEmpty) category.trim(),
      ].join(' · ');
}

/// Decides whether a notification is worth showing on 扫描当前通知.
///
/// Mirrors the live listener step by step, so a notification hidden here is
/// exactly one that would have been skipped silently:
///   1. an ignore rule for this app (key words or an old regex rule) wins;
///   2. the global "not an expense" key words (OTP / promo / …) when no
///      template spoke for the app;
///   3. an amount has to come out of the text.
class NotificationTriage {
  NotificationTriage._();

  static Future<TriageResult> inspect({
    required String pkg,
    required String title,
    required String text,
  }) async {
    final decision = await ParseTemplateStore.decide(pkg, title, text);
    final label = decision?.label.trim() ?? '';
    if (decision != null) {
      // Name the word that hit when there is one — "过滤词「promo」" is
      // actionable, the rule's label alone is not.
      final word = decision.ignoreHitWord(title, text);
      if (word != null) {
        return TriageResult(TriageKind.ignored, reason: '过滤词「$word」');
      }
      if (decision.ignore) {
        return TriageResult(TriageKind.ignored,
            reason: '忽略模板「${label.isEmpty ? pkg : label}」');
      }
    } else {
      final keywords = await SettingsStore.getIgnoreKeywords();
      final combined = '$title $text';
      for (final k in keywords) {
        final word = k.trim();
        if (word.isEmpty) continue;
        if (ParseTemplateStore.keywordHit(combined, word)) {
          return TriageResult(TriageKind.ignored, reason: '通用过滤词「$word」');
        }
      }
    }

    final parsed = await ExpenseParser.parseAsync(title, text, pkg: pkg, quick: true);
    if (parsed.amount == null) {
      if (decision != null) {
        return TriageResult(TriageKind.unparsable,
            reason: '模板「${label.isEmpty ? pkg : label}」取不到金额');
      }
      // A template exists for the app but did not match this wording — say so,
      // otherwise the user cannot tell "no rule" from "rule missed the text".
      final pair = await ParseTemplateStore.pairFor(pkg);
      final own = pair.$1;
      if (own != null) {
        return TriageResult(TriageKind.unparsable,
            reason: '模板「${own.label.trim().isEmpty ? pkg : own.label.trim()}」'
                '没命中这条通知，也找不到金额');
      }
      return TriageResult(TriageKind.unparsable,
          reason: '没有模板能解析这条通知，也找不到金额');
    }
    // The scan screen runs the same parse the importer will, only with the
    // expensive lookups off (network place search, merchant classification),
    // so the template's shop / card / category are already known here.
    return TriageResult(
      TriageKind.recordable,
      amount: parsed.amount,
      shop: parsed.shop,
      payment: parsed.paymentMethod,
      category: parsed.category == '其他' ? '' : parsed.category,
      recordKind: parsed.kind,
    );
  }
}
