import '../models/expense.dart';
import 'merchant_classifier.dart';
import 'payment_accounts.dart';
import 'location_service.dart';
import 'parse_template_store.dart';
import 'shop_rules.dart';
import 'place_store.dart';

/// Result of parsing a captured payment notification.
class ParsedExpense {
  final double? amount;
  final String merchant;
  final String category;
  final String subCategory;
  final String paymentMethod;
  final String currency;

  /// Shop / store name, either extracted by a template or left for the user.
  final String shop;
  final String address;
  final double? lat;
  final double? lng;

  /// False when the matching template says "this app's notifications carry no
  /// place": the importer then leaves the address empty instead of looking the
  /// shop up and inventing one.
  final bool placeAllowed;

  /// What kind of record this notification makes: a payment, money coming in,
  /// or a repayment. The template decides; everything defaults to 支出.
  final String kind;

  /// For a 还款 template: who the money went back to.
  final String counterparty;

  const ParsedExpense({
    this.amount,
    required this.merchant,
    required this.category,
    this.subCategory = '',
    this.paymentMethod = '',
    this.currency = 'RM',
    this.shop = '',
    this.address = '',
    this.lat,
    this.lng,
    this.placeAllowed = true,
    this.kind = RecordKind.expense,
    this.counterparty = '',
  });
}

/// Extracts amount / merchant / category / payment method from a raw payment
/// notification.
///
/// Order of resolution:
///   1. A user-defined [ParseTemplate] bound to the posting package (or a
///      generic template). Templates may pin the category / sub-category /
///      currency so a bank notification lands straight in 日常·电费.
///   2. The built-in generic regexes below + the merchant knowledge base.
class ExpenseParser {
  ExpenseParser._();

  /// Amount prefixed with a currency marker — the safest form.
  static final RegExp _currencyAmount = RegExp(
    r'(?:RM|MYR|S\$|SGD|USD|US\$|HKD|THB|IDR|PHP|VND|CNY|RMB|¥|€|£|\$)\s*'
    r'([0-9]{1,3}(?:,[0-9]{3})*(?:[.,][0-9]{1,2})?|[0-9]+(?:[.,][0-9]{1,2})?)',
    caseSensitive: false,
  );

  /// Bare number with 2 decimals (e.g. "5.50"), used when no currency marker
  /// is present. Requires decimals so timestamps like "04:16" are not caught.
  static final RegExp _bareDecimal = RegExp(
    r'([0-9]{1,3}(?:,[0-9]{3})*[.,][0-9]{2}|[0-9]+[.,][0-9]{2})',
  );

  /// Currency marker at the start of a match, used to detect the currency.
  static final RegExp _currencyMarker = RegExp(
    r'(RM|MYR|S\$|SGD|US\$|USD|HKD|THB|IDR|PHP|VND|CNY|RMB|¥|€|£|\$)',
    caseSensitive: false,
  );

  /// Infers the payment method from the posting package, then falls back to
  /// the notification text.
  static String paymentMethodFrom(String pkg, String text) {
    final lower = '$pkg $text'.toLowerCase();
    if (lower.contains('boost')) return 'Boost';
    if (lower.contains('touchngo') ||
        lower.contains('tng') ||
        lower.contains('touch n go')) {
      return 'Touch n Go';
    }
    if (lower.contains('grab')) return 'GrabPay';
    if (lower.contains('google pay') || lower.contains('googlepay')) {
      return 'Google Pay';
    }
    if (lower.contains('apple pay') || lower.contains('applepay')) {
      return 'Apple Pay';
    }
    if (lower.contains('duitnow') ||
        lower.contains('bank') ||
        lower.contains('transfer') ||
        lower.contains('debit') ||
        lower.contains('credit card') ||
        lower.contains('transaction')) {
      return '转账';
    }
    // Nothing recognisable: leave it empty so the form shows "not chosen"
    // instead of a fake 「其他」 that matches no account.
    return '';
  }

  /// Reads a notification by the app's own structure. The structure is not
  /// universal: each app's template says where the shop, the branch and the
  /// card live ("before the amount", "after '-'", "after 'with'"), because one
  /// app writes "SHOP-BRANCH 12.00 with CARD" and another writes
  /// "RM 12.00 paid to SHOP using CARD".
  /// Scores one taught layout against a notification: a layout whose anchor
  /// words actually appear in the text beats one that only happens to find a
  /// number.
  static int layoutScore(StructureVariant v, String hay, ParsedExpense? st) {
    // What a layout actually pulls out of *this* notification comes first.
    // Anchor words only break ties: two notifications of the same app share
    // most of their words, so a layout taught for a different wording can have
    // all of its anchors present here while resolving nothing — and it used to
    // win on anchor count alone, leaving the editor with empty rules and the
    // card with only an amount.
    var score = 0;
    if (st != null) {
      if (st.shop.trim().isNotEmpty) score += 40;
      if (st.paymentMethod.trim().isNotEmpty) score += 30;
      if (st.address.trim().isNotEmpty) score += 10;
    }
    for (final spec in [v.shopFrom, v.placeFrom, v.paymentFrom]) {
      for (final w in anchorWords(spec)) {
        if (RegExp(RegExp.escape(w), caseSensitive: false).hasMatch(hay)) {
          score += 2;
        }
      }
    }
    return score;
  }

  /// Runs every layout and returns the best one plus its index in [layouts].
  /// A web hit is accepted only when it is nearby and its name shares a
  /// significant word with the shop the notification mentioned; otherwise the
  /// raw text stays untouched rather than being renamed to a faraway match.
  static bool _placeConfident(String rawShop, PlaceCandidate p) {
    if (p.distanceKm != null && p.distanceKm! > 15) return false;
    final raw = ShopEntry.normalizeMatch(rawShop)
        .split(' ')
        .where((w) => w.length > 2)
        .toSet();
    if (raw.isEmpty) return p.address.trim().isNotEmpty;
    final name = ShopEntry.normalizeMatch(p.name).split(' ').toSet();
    return raw.any(name.contains);
  }

  static String _normText(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Ties go to the earlier entry, so the primary structure keeps its priority.
  ///
  /// A layout taught from *this very text* wins outright: the notification was
  /// annotated word by word, so its rules are the truth for it. Without that,
  /// an older layout whose stop word happens to appear earlier in the sentence
  /// could outscore the one the user just taught (e.g. "for your My50 Pass"
  /// read as shop = "your My50 Pass" instead of "My50 Pass").
  static (int, ParsedExpense?) pickLayout(
      List<StructureVariant> layouts, String title, String text) {
    final hay = '$title $text';
    final keyBody = _normText(text);
    final keyFull = _normText(hay);
    var bestIndex = -1;
    ParsedExpense? best;
    var bestScore = -1;
    for (var i = 0; i < layouts.length; i++) {
      final v = layouts[i];
      final st = parseStructured(
        title,
        text,
        shopFrom: v.shopFrom,
        placeFrom: v.placeFrom,
        paymentFrom: v.paymentFrom,
        amountFrom: v.amountFrom,
        currencyFrom: v.currencyFrom,
      );
      if (st == null || st.amount == null) continue;
      var score = layoutScore(v, hay, st);
      final taught = _normText(v.sampleText);
      // The primary structure carries the text it was just edited on, so an
      // unqualified bonus here would make it unbeatable even when it resolves
      // nothing — the editor then showed empty rules although another stored
      // structure of the same app reads this notification fine.
      final resolves = st.shop.trim().isNotEmpty ||
          st.paymentMethod.trim().isNotEmpty ||
          st.address.trim().isNotEmpty;
      if (resolves &&
          taught.isNotEmpty &&
          (taught == keyBody || taught == keyFull)) {
        score += 100;
      }
      if (score > bestScore) {
        best = st;
        bestIndex = i;
        bestScore = score;
      }
    }
    return (bestIndex, best);
  }

  /// The template's primary structure as a variant, so it can be scored next to
  /// the extra ones in the same list.
  static StructureVariant primaryVariant(ParseTemplate t) => StructureVariant(
        id: 'primary',
        label: '主结构',
        sampleText: t.sampleText,
        shopFrom: t.shopFrom,
        placeFrom: t.placeFrom,
        paymentFrom: t.paymentFrom,
        amountFrom: t.amountFrom,
        currencyFrom: t.currencyFrom,
      );

  /// Picks the taught layout that fits best out of the template's primary
  /// structure and its extra variants. Returns null when no layout finds an
  /// amount.
  static ParsedExpense? structureWithVariants(
      ParseTemplate tpl, String title, String text) {
    final layouts = [primaryVariant(tpl), ...tpl.variants];
    return pickLayout(layouts, title, text).$2;
  }

  static ParsedExpense? parseStructured(
    String title,
    String text, {
    String shopFrom = 'amountBefore',
    String placeFrom = 'dash',
    String paymentFrom = 'after:with',
    String amountFrom = 'firstNumber',
    String currencyFrom = 'marker',
  }) {
    final body = text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    // The title is usually the app name ("Wallet"); only fall back to it when
    // the body itself carries no amount.
    final fromBody = _structureFrom(
        body, shopFrom, placeFrom, paymentFrom, amountFrom, currencyFrom);
    if (fromBody != null) return fromBody;
    return _structureFrom('$title $body'.trim(), shopFrom, placeFrom,
        paymentFrom, amountFrom, currencyFrom);
  }

  /// `after:<word>` / `before:<word>` -> word, anything else -> null.
  static String? anchorWord(String spec) {
    final s = spec.trim().toLowerCase();
    if (_isBetween(s)) {
      final parts = s.substring(s.indexOf(':') + 1).split('|');
      final w = parts.first.trim();
      return w.isEmpty ? null : w;
    }
    if (!s.startsWith('after:') && !s.startsWith('before:')) return null;
    final w = s.substring(s.indexOf(':') + 1).trim();
    return w.isEmpty ? null : w;
  }

  /// Index of [word] in [hay] that is a standalone word, not part of a longer
  /// one ("to" must not match inside "Touch").
  static int indexOfWord(String hay, String word, [int from = 0]) {
    if (word.isEmpty) return -1;
    var i = hay.indexOf(word, from);
    while (i >= 0) {
      final before = i == 0 ? '' : hay[i - 1];
      final after = i + word.length < hay.length ? hay[i + word.length] : '';
      final okBefore = !RegExp(r'[a-z0-9]').hasMatch(before);
      final okAfter = !RegExp(r'[a-z0-9]').hasMatch(after);
      if (okBefore && okAfter) return i;
      i = hay.indexOf(word, i + 1);
    }
    return -1;
  }

  /// `between:<start>|<end>: the value sits right after [start] and stops at
  /// [end]. [end] may be `currency` / `amount` (the amount already located),
  /// a word ("View"), or punctuation (".", ",").
  static bool _isBetween(String spec) =>
      spec.trim().toLowerCase().startsWith('between:');

  /// All word anchors a spec carries, for scoring which layout fits.
  static List<String> anchorWords(String spec) {
    final s = spec.trim().toLowerCase();
    if (!_isBetween(s)) {
      final w = anchorWord(s);
      return w == null ? const [] : [w];
    }
    final parts = s.substring(s.indexOf(':') + 1).split('|');
    final out = <String>[];
    for (final p in parts) {
      final w = p.trim();
      if (w.isEmpty || w == 'currency' || w == 'amount') continue;
      if (RegExp(r'^[.!?,;:|]$').hasMatch(w)) continue;
      out.add(w);
    }
    return out;
  }

  /// The text between [start] and the stop marker. Returns null when the start
  /// word is missing from [raw].
  static String? _betweenValue(String raw, String spec, int amountStart) {
    final s = spec.trim();
    final body = s.substring(s.indexOf(':') + 1);
    final parts = body.split('|');
    final startWord = parts.first.trim().toLowerCase();
    final endWord = (parts.length > 1 ? parts[1] : '').trim().toLowerCase();
    final lower = raw.toLowerCase();
    // A single punctuation mark ("-" "@" ".") is not a word: it can be glued
    // to the text ("GRAND-1 UTAMA"), so it is searched literally.
    final marker = RegExp(r'^[^a-z0-9]$');
    var from = 0;
    if (startWord.isNotEmpty) {
      final i = marker.hasMatch(startWord)
          ? lower.indexOf(startWord)
          : indexOfWord(lower, startWord);
      if (i < 0) return null;
      from = i + startWord.length;
    }
    if (from >= raw.length) return null;
    var to = raw.length;
    if (endWord == 'currency' || endWord == 'amount') {
      if (amountStart > from) to = amountStart;
    } else if (RegExp(r'^[.!?,;:|]$').hasMatch(endWord)) {
      // Punctuation is not a word: a plain search is the right one ("." right
      // after "Card" has a letter in front of it).
      final i = raw.indexOf(endWord, from);
      if (i >= 0) to = i;
    } else if (endWord.isNotEmpty) {
      final i = marker.hasMatch(endWord)
          ? lower.indexOf(endWord, from)
          : indexOfWord(lower, endWord, from);
      // A named end word that is missing here means this layout does not fit
      // this notification: keeping the rest of the sentence would turn "toll"
      // into "toll payment on 27-Dec-2026 20:34" and hide the miss.
      if (i < 0) return null;
      to = i;
    } else {
      // No end marker: stop at the first punctuation so the tail sentence
      // ("View more details now!") does not get swallowed.
      final p = RegExp(r'[.!?,;:|]').firstMatch(raw.substring(from));
      if (p != null) to = from + p.start;
    }
    if (to <= from) return null;
    return raw.substring(from, to);
  }

  /// Which side the anchor is on.
  static bool _isAfter(String spec) => spec.trim().toLowerCase().startsWith('after:');

  /// The number the user pointed at, not necessarily the first one: when the
  /// tapped amount sits after a keyword ("Total: 12.00"), that keyword is the
  /// anchor, so a different amount elsewhere in the notification cannot win.
  static RegExpMatch? _amountMatch(String raw, String amountFrom) {
    final spec = amountFrom.trim();
    final word = anchorWord(spec);
    if (word == null) {
      // Default: the first number written as an amount.
      return _currencyAmount.firstMatch(raw) ?? _bareDecimal.firstMatch(raw);
    }
    final lower = raw.toLowerCase();
    var from = 0;
    var to = raw.length;
    if (_isAfter(spec)) {
      final i = indexOfWord(lower, word);
      if (i >= 0) from = i + word.length;
    } else {
      final i = indexOfWord(lower, word);
      if (i >= 0) to = i;
    }
    for (final re in [_currencyAmount, _bareDecimal]) {
      for (final m in re.allMatches(raw)) {
        if (m.start < from || m.end > to) continue;
        return m;
      }
    }
    return _currencyAmount.firstMatch(raw) ?? _bareDecimal.firstMatch(raw);
  }

  static ParsedExpense? _structureFrom(String raw, String shopFrom,
      String placeFrom, String paymentFrom,
      [String amountFrom = 'firstNumber', String currencyFrom = 'marker']) {
    if (raw.isEmpty) return null;
    final m = _amountMatch(raw, amountFrom);
    if (m == null) return null;
    final numText = m.group(m.groupCount) ?? '';
    final amount = double.tryParse(numText.replaceAll(',', ''));
    if (amount == null) return null;

    // Currency: the symbol written next to the amount, unless the user pinned a
    // literal one ("£" stays £ even when the amount has no symbol).
    final marker = _currencyMarker.firstMatch(m.group(0) ?? '');
    final pinned = currencyFrom.trim();
    final currency = (pinned.isNotEmpty && pinned != 'marker')
        ? (Currencies.fromMarker(pinned) ?? pinned)
        : _currencyCode(marker?.group(1) ?? _currencyMarker.firstMatch(raw)?.group(1) ?? '');
    final lower = raw.toLowerCase();

    // Card: everything after its anchor word.
    var payment = '';
    var payStart = -1;
    final paymentWord = anchorWord(paymentFrom);
    if (_isBetween(paymentFrom)) {
      final v = _betweenValue(raw, paymentFrom, m.start);
      if (v != null) {
        payStart = lower.indexOf(anchorWord(paymentFrom) ?? '');
        payment = v.replaceAll(RegExp(r'^[\s:\-–—]+'), '').trim();
      }
    } else if (paymentWord != null) {
      final i = indexOfWord(lower, paymentWord.toLowerCase(), m.end);
      if (i >= 0) {
        payStart = i;
        payment = raw.substring(i + paymentWord.length);
        payment = payment.replaceAll(RegExp(r'^[\s:\-–—]+'), '');
        payment = payment.split(RegExp(r'[.!?;|,]')).first.trim();
      }
    }

    final placeWord = anchorWord(placeFrom);
    final shopWord = anchorWord(shopFrom);

    var segStart = 0;
    var segEnd = raw.length;
    String? betweenShop;
    final shopIsBetween = _isBetween(shopFrom);
    if (shopIsBetween) {
      betweenShop = _betweenValue(raw, shopFrom, m.start);
      // "between for|payment" with no "payment" after "for" means this text has
      // no shop for this layout — falling back to the words after "for" would
      // hand back the rest of the sentence as a shop name.
      if (betweenShop == null) return null;
    }
    if (betweenShop != null) {
      segStart = 0;
      segEnd = raw.length;
    } else if (shopWord != null) {
      // The shop sits after a keyword ("paid to ..."), so the segment starts
      // there and stops where the branch or the card begins.
      final i = indexOfWord(lower, shopWord.toLowerCase());
      if (i >= 0) segStart = i + shopWord.length;
      // Only an anchor that actually comes later can end the segment: the card
      // word of a mismatched layout may sit earlier in this text.
      if (payStart > segStart) segEnd = payStart;
    } else {
      // The shop sits before the amount; the currency marker ends it.
      segEnd = m.start;
    }

    // An empty spec means the user has not said where the shop lives, so
    // nothing is guessed from position.
    var shopSeg = betweenShop ??
        (shopFrom.trim().isEmpty ? '' : raw.substring(segStart, segEnd));
    shopSeg = shopSeg
        .replaceAll(RegExp(r'^[\s:\-–—]+'), '')
        .replaceAll(RegExp(
            r'(RM|MYR|S\$|SGD|US\$|USD|HKD|THB|IDR|PHP|VND|CNY|RMB|¥|€|£|\$)\s*$',
            caseSensitive: false),
            '')
        .trim();
    shopSeg = shopSeg.replaceAll(RegExp(r'[\s\-–—:|•,*]+$'), '').trim();
    shopSeg = shopSeg.split(RegExp(r'[.!?]')).first.trim();

    var shop = shopSeg;
    var place = '';
    if (_isBetween(placeFrom)) {
      final v = _betweenValue(raw, placeFrom, m.start);
      if (v != null && betweenShop != null) {
        // The branch is its own selection: peel it out of the shop segment so
        // the two do not overwrite each other.
        place = v.trim();
        final seg = shopSeg.toLowerCase();
        final at = seg.indexOf(v.trim().toLowerCase());
        if (at >= 0) {
          shop = (shopSeg.substring(0, at) + shopSeg.substring(at + v.trim().length))
              .replaceAll(RegExp(r'[\s\-–—:|•,]+$'), '')
              .replaceAll(RegExp(r'^[\s:\-–—]+'), '')
              .trim();
        }
      }
    } else if (placeWord != null) {
      final j = shopSeg.toLowerCase().lastIndexOf(placeWord.toLowerCase());
      if (j >= 0) {
        shop = shopSeg.substring(0, j).trim();
        place = shopSeg.substring(j + placeWord.length).trim();
        place = place.replaceAll(RegExp(r'^[\s:\-–—]+'), '').trim();
      }
    } else if (placeFrom.trim() == 'dash') {
      final sep = RegExp(r'\s*[-–—@]\s*').firstMatch(shopSeg);
      if (sep != null && sep.start > 0) {
        shop = shopSeg.substring(0, sep.start).trim();
        place = shopSeg.substring(sep.end).trim();
      }
    }
    shop = shop.replaceAll(RegExp(r'[\s\-–—:|•,*]+$'), '').trim();

    return ParsedExpense(
      amount: amount,
      merchant: shop,
      category: '其他',
      paymentMethod: payment,
      currency: currency,
      shop: shop,
      address: place,
    );
  }

  /// "MYR" and "RM" both mean ringgit; keep the user-facing short form.
  /// The marker written on the notification ("£", "S$", "MYR" …) becomes the
  /// currency code the rest of the app uses (GBP, SGD, RM …), so a record
  /// keeps the currency the notification showed instead of the default one.
  static String _currencyCode(String raw) {
    final u = raw.trim().toUpperCase();
    if (u.isEmpty) return 'RM';
    final known = Currencies.fromMarker(u);
    if (known != null) return known;
    const extra = {'A\$': 'AUD', 'HK\$': 'HKD', '฿': 'THB', '₹': 'INR'};
    return extra[u] ?? u;
  }

  /// Parses synchronously (amount + merchant + inferred method); category is
  /// resolved asynchronously through the [MerchantClassifier].
  static ParsedExpense parse(String title, String text, {String pkg = ''}) {
    final combined = '$title $text';
    final structured = parseStructured(title, text);
    final amount = _extractAmount(combined) ?? structured?.amount;
    final merchant = _extractMerchant(title, text);
    return ParsedExpense(
      amount: amount,
      merchant: merchant.isNotEmpty ? merchant : (structured?.shop ?? ''),
      category: '其他',
      // "with Maybank Visa 2 Gold Card ••2607" is the truthful source; the
      // package-name guess ("转账" for anything bank-like) was misleading.
      paymentMethod: structured?.paymentMethod.isNotEmpty == true
          ? structured!.paymentMethod
          : paymentMethodFrom(pkg, text),
      currency: _extractCurrency(combined),
      shop: structured?.shop ?? '',
      address: structured?.address ?? '',
    );
  }

  /// Full async parse including two-level auto-categorisation. When [pkg] is
  /// given, a matching user template takes precedence over the built-in rules.
  static Future<ParsedExpense> parseAsync(
    String title,
    String text, {
    String pkg = '',
    bool quick = false,
  }) async {
    ParsedExpense? base;
    var placeAllowed = true;
    final tpl = await ParseTemplateStore.findForNotification(pkg, title, text);
    if (tpl != null) placeAllowed = tpl.usePlace;
    if (tpl == null) {
      // No rule for this app yet: reuse the structure of a template whose
      // anchors all appear here (merchant and card lists stay with their own
      // app, only the field positions are borrowed).
      final donor = await ParseTemplateStore.structureDonor(title, text);
      if (donor != null) {
        base = parseStructured(
          title,
          text,
          shopFrom: donor.shopFrom,
          placeFrom: donor.placeFrom,
          paymentFrom: donor.paymentFrom,
          amountFrom: donor.amountFrom,
          currencyFrom: donor.currencyFrom,
        );
      }
    }
    if (tpl != null) {
      try {
        ShopEntry? hit;
        if (tpl.generic) {
          final st = tpl.variants.isEmpty
              ? parseStructured(
                  title,
                  text,
                  shopFrom: tpl.shopFrom,
                  placeFrom: tpl.placeFrom,
                  paymentFrom: tpl.paymentFrom,
                  amountFrom: tpl.amountFrom,
                  currencyFrom: tpl.currencyFrom,
                )
              : structureWithVariants(tpl, title, text);
          if (st != null) {
            // Template pins only what it should pin; the rest is positional.
            final rawAll = '$title $text';
            for (final sh in tpl.shops) {
              if (sh.hits(rawAll) &&
                  (hit == null || sh.match.length > hit.match.length)) {
                hit = sh;
              }
            }
            // The shop entry owns the address decision for this shop: a
            // subscription or online purchase says "no branch", and applying
            // the template must then leave the address empty.
            if (hit != null && !hit.usePlace) placeAllowed = false;
            base = ParsedExpense(
              amount: st.amount,
              merchant: (hit?.name.trim().isNotEmpty ?? false)
                  ? hit!.name.trim()
                  : st.merchant,
              category: (hit?.category.trim().isNotEmpty ?? false)
                  ? hit!.category
                  : (tpl.category.trim().isEmpty ? st.category : tpl.category),
              subCategory: (hit?.subCategory.trim().isNotEmpty ?? false)
                  ? hit!.subCategory
                  : tpl.subCategory.trim(),
              paymentMethod: st.paymentMethod,
              currency:
                  tpl.currency.trim().isEmpty ? st.currency : tpl.currency,
              shop: (hit?.name.trim().isNotEmpty ?? false)
                  ? hit!.name.trim()
                  : st.shop,
              address: (hit?.address.trim().isNotEmpty ?? false)
                  ? hit!.address.trim()
                  : st.address,
              lat: hit?.lat ?? st.lat,
              lng: hit?.lng ?? st.lng,
              kind: tpl.recordKind,
              counterparty: tpl.counterparty,
            );
          }
        }
        base ??= _parseWithTemplate(tpl, title, text);

        // A card the user already owns wins over the coarse "看起来像银行"
        // guess: "…Visa 2 Gold Card ••2607" must land on the 2607 account even
        // when this app has no matching rule yet.
        var payment = base.paymentMethod;
        if (tpl.paymentRules.isNotEmpty) {
          final acct =
              await PaymentAccountStore.resolve(tpl.paymentRules, '$title $text');
          if (acct.isNotEmpty) payment = acct;
        }
        if (payment.isEmpty || payment == '转账') {
          final byCard = await PaymentAccountStore.matchDisplay('$title $text');
          if (byCard.isNotEmpty) payment = byCard;
        }
        if (payment != base.paymentMethod) {
          base = ParsedExpense(
            amount: base.amount,
            merchant: base.merchant,
            category: base.category,
            subCategory: base.subCategory,
            paymentMethod: payment,
            currency: base.currency,
            shop: base.shop,
            address: base.address,
            lat: base.lat,
            lng: base.lng,
            kind: base.kind,
            counterparty: base.counterparty,
          );
        }

        // (matched above)

        // Local lists win: a matched template shop entry or a saved place
        // already carry the real name/address, so the web lookup must not
        // override them. Only when nothing local matched do we ask the
        // online sources, and only a confident nearby hit is accepted.
        final savedHere = placeAllowed
            ? await PlaceStore.forShop(base.shop.trim())
            : const <SavedPlace>[];
        final locallyMatched = hit != null || savedHere.isNotEmpty;
        final wantsPlace = placeAllowed && tpl.usePlace &&
            (tpl.placeRules.isNotEmpty ||
                tpl.placeQuery.trim().isNotEmpty ||
                tpl.generic);
        if (!quick &&
            !locallyMatched &&
            wantsPlace &&
            tpl.placeAddress.trim().isEmpty &&
            tpl.placeLat == null) {
          final hint = base.address.trim();
          final q = (tpl.placeRules.isNotEmpty || tpl.generic)
              ? '${base.shop.trim()} $hint'.trim()
              : hint;
          if (q.isNotEmpty) {
            final (lat, lng) = LocationService.lastPosition;
            try {
              final res = await LocationService.searchPlaces(q,
                      lat: lat, lng: lng, limit: 3)
                  .timeout(const Duration(seconds: 8));
              if (!res.farOnly && res.places.isNotEmpty) {
                PlaceCandidate? best;
                for (final p in res.places) {
                  if (_placeConfident(base.shop, p)) {
                    best = p;
                    break;
                  }
                }
                if (best != null) {
                  final realName = best.name.trim();
                  base = ParsedExpense(
                    amount: base.amount,
                    merchant: realName.isNotEmpty ? realName : base.merchant,
                    category: base.category,
                    subCategory: base.subCategory,
                    paymentMethod: base.paymentMethod,
                    currency: base.currency,
                    shop: realName.isNotEmpty ? realName : base.shop,
                    address: best.address.trim().isNotEmpty
                        ? best.address.trim()
                        : base.address,
                    lat: best.lat,
                    lng: best.lng,
                    kind: base.kind,
                    counterparty: base.counterparty,
                  );
                }
              }
            } catch (_) {
              // keep the hint as-is
            }
          }
        }
      } catch (_) {
        base = null; // bad user regex -> fall back to generic rules
      }
    }
    base ??= parse(title, text, pkg: pkg);
    if (tpl != null && tpl.shopName.trim().isNotEmpty) {
      base = ParsedExpense(
        amount: base.amount,
        merchant: tpl.shopName.trim(),
        category: base.category,
        subCategory: base.subCategory,
        paymentMethod: base.paymentMethod,
        currency: base.currency,
        shop: tpl.shopName.trim(),
        address: base.address,
        lat: base.lat,
        lng: base.lng,
        kind: base.kind,
        counterparty: base.counterparty,
      );
    }

    // A loose word ("Boost", "Maybank", "transfer") becomes one of the user's
    // own accounts when it matches; otherwise the field stays empty rather than
    // being filled with a value the dropdown does not contain.
    if (base.paymentMethod.isNotEmpty) {
      final matched = await PaymentAccountStore.matchDisplay(base.paymentMethod);
      if (matched.isNotEmpty && matched != base.paymentMethod) {
        base = ParsedExpense(
          amount: base.amount,
          merchant: base.merchant,
          category: base.category,
          subCategory: base.subCategory,
          paymentMethod: matched,
          currency: base.currency,
          shop: base.shop,
          address: base.address,
          lat: base.lat,
          lng: base.lng,
          kind: base.kind,
          counterparty: base.counterparty,
        );
      }
    }

    if (tpl != null && !placeAllowed) base = _withoutPlace(base);

    // A template that pins a category wins over the knowledge base.
    if (base.category.isNotEmpty && base.category != '其他') {
      return base;
    }

    final hint = '$title $text';
    // `quick` skips auto-categorisation: 扫描当前通知 only needs to know whether
    // an amount can be read, and the optional online lookup would stall it.
    final mc = quick
        ? MerchantCategory.empty
        : await MerchantClassifier.classifyFull(base.merchant, hint);
    if (tpl != null && !placeAllowed) base = _withoutPlace(base);
    return ParsedExpense(
      amount: base.amount,
      merchant: base.merchant,
      category: mc.category,
      subCategory: mc.subCategory,
      paymentMethod: base.paymentMethod,
      currency: base.currency,
      shop: base.shop,
      address: base.address,
      lat: base.lat,
      lng: base.lng,
      placeAllowed: base.placeAllowed,
      kind: base.kind,
      counterparty: base.counterparty,
    );
  }

  /// Drops the address (and its coordinates) for a template that says this
  /// app's notifications carry no place.
  static ParsedExpense _withoutPlace(ParsedExpense p) => ParsedExpense(
        amount: p.amount,
        merchant: p.merchant,
        category: p.category,
        subCategory: p.subCategory,
        paymentMethod: p.paymentMethod,
        currency: p.currency,
        shop: p.shop,
        address: '',
        placeAllowed: false,
        kind: p.kind,
        counterparty: p.counterparty,
      );

  /// Applies a user template. Empty fields fall back to the generic parser.
  static ParsedExpense _parseWithTemplate(
    ParseTemplate t,
    String title,
    String text,
  ) {
    final combined = '$title $text';

    // The words the user tapped are the rule. They used to be consulted only
    // for generic templates, so an annotated template stored its shop / place /
    // card positions but the record was filled from the app-wide guesswork —
    // the card showed up empty even though the template said "Travel Pass".
    final hasAnchors = t.shopFrom.trim().isNotEmpty ||
        t.placeFrom.trim().isNotEmpty ||
        t.paymentFrom.trim().isNotEmpty;
    final st = hasAnchors ? structureWithVariants(t, title, text) : null;

    double? amount;
    if (t.amountPattern.trim().isNotEmpty) {
      final m = _firstMatch(t.amountPattern, combined);
      if (m != null) {
        amount = _toDouble(_groupOrWhole(m));
      }
    }
    amount ??= st?.amount ?? _extractAmount(combined);

    String merchant = '';
    if (t.merchantPattern.trim().isNotEmpty) {
      final m = _firstMatch(t.merchantPattern, combined);
      if (m != null) merchant = _cleanMerchant(_groupOrWhole(m));
    }
    if (merchant.isEmpty) merchant = _extractMerchant(title, text);

    ShopEntry? shopHit;
    for (final sh in t.shops) {
      if (sh.hits(combined) &&
          (shopHit == null || sh.match.length > shopHit.match.length)) {
        shopHit = sh;
      }
    }
    final keepPlace = t.usePlace && (shopHit?.usePlace ?? true);

    String shop = '';
    if (t.shopRules.isNotEmpty) {
      shop = ShopRuleEngine.resolve(t.shopRules, combined);
    }
    if (shopHit != null && shopHit.name.trim().isNotEmpty) {
      shop = shopHit.name.trim();
    }
    // A hand-written / generated regex is the most explicit instruction, so it
    // wins over the positional layout; the layout fills in when it yields
    // nothing.
    if (shop.isEmpty && t.shopPattern.trim().isNotEmpty) {
      final m = _firstMatch(t.shopPattern, combined);
      if (m != null) shop = _cleanMerchant(_groupOrWhole(m));
    }
    if (shop.isEmpty) shop = st?.shop.trim() ?? '';
    if (shop.isEmpty && !t.ignore) shop = merchant;
    if (shop.isNotEmpty) merchant = shop;

    final method = t.paymentMethod.trim().isNotEmpty
        ? t.paymentMethod.trim()
        : (st?.paymentMethod.trim().isNotEmpty ?? false
            ? st!.paymentMethod.trim()
            : paymentMethodFrom('', combined));

    final currency = t.currency.trim().isNotEmpty
        ? t.currency.trim()
        : _extractCurrency(combined);

    // Place hint: when the template has no fixed address, the notification
    // itself may name the branch ("... 1U ..."). It is kept as the address and
    // resolved to a real place in [parseAsync].
    String placeHint = '';
    if (t.placeRules.isNotEmpty) {
      placeHint = ShopRuleEngine.resolve(t.placeRules, combined).trim();
    }
    final fixedPlace = t.placeAddress.trim();
    final fixedQuery = t.placeQuery.trim();
    // A rename only applies when the template really pins a place, otherwise
    // the hint must stay searchable.
    final alias = t.placeName.trim();
    final listPlace = shopHit?.address.trim() ?? '';
    final pinned = fixedPlace.isNotEmpty || t.placeLat != null;
    final tappedPlace = st?.address.trim() ?? '';
    final resolvedAddress = !keepPlace
        ? ''
        : (alias.isNotEmpty && pinned)
            ? alias
            : (fixedPlace.isNotEmpty
                ? fixedPlace
                : (listPlace.isNotEmpty
                    ? listPlace
                    : (tappedPlace.isNotEmpty
                        ? tappedPlace
                        : (placeHint.isNotEmpty ? placeHint : fixedQuery))));

    return ParsedExpense(
      amount: amount,
      merchant: merchant,
      category: t.category.trim().isEmpty ? '其他' : t.category.trim(),
      subCategory: t.subCategory.trim(),
      paymentMethod: method,
      currency: currency,
      shop: shop,
      address: resolvedAddress,
      lat: keepPlace ? (t.placeLat ?? shopHit?.lat) : null,
      lng: keepPlace ? (t.placeLng ?? shopHit?.lng) : null,
      placeAllowed: keepPlace,
      kind: t.recordKind,
      counterparty: t.counterparty,
    );
  }

  static RegExpMatch? _firstMatch(String pattern, String haystack) {
    final re = RegExp(pattern, caseSensitive: false, multiLine: true);
    return re.firstMatch(haystack);
  }

  static String _groupOrWhole(RegExpMatch m) =>
      (m.groupCount >= 1 && m.group(1) != null) ? m.group(1)! : m.group(0)!;

  /// Strips trailing punctuation a generated pattern may have swallowed.
  static String _cleanMerchant(String raw) => raw
      .trim()
      .replaceAll(RegExp(r'[.,;:，。；：]+$'), '')
      .replaceAll(RegExp(r'\s+via\s*\w*$'), '')
      .trim();

  static double? _toDouble(String raw) {
    var s = raw.replaceAll(RegExp(r'[^0-9.,]'), '');
    if (s.contains('.') && s.contains(',')) {
      s = s.replaceAll(',', ''); // 1,234.56 -> thousands separator
    } else if (s.contains(',')) {
      final parts = s.split(',');
      if (parts.length == 2 && parts[1].length <= 2) {
        s = '${parts[0]}.${parts[1]}'; // 5,50 -> comma as decimal
      } else {
        s = s.replaceAll(',', ''); // 1,234 -> thousands separator
      }
    }
    return double.tryParse(s);
  }

  static String _extractCurrency(String combined) {
    final m = _currencyMarker.firstMatch(combined);
    if (m == null) return 'RM';
    return Currencies.fromMarker(m.group(1)!) ?? 'RM';
  }

  static double? _extractAmount(String combined) {
    final cm = _currencyAmount.firstMatch(combined);
    if (cm != null) {
      final v = _toDouble(cm.group(1)!);
      if (v != null && v > 0) return v;
    }
    final dm = _bareDecimal.firstMatch(combined);
    if (dm != null) {
      final v = _toDouble(dm.group(1)!);
      if (v != null && v > 0) return v;
    }
    return null;
  }

  static String _extractMerchant(String title, String text) {
    // Prefer "to XXX via ..." first so Boost's "7-Eleven via Boost" keeps the
    // merchant (7-Eleven) and drops the wallet name.
    final patterns = [
      RegExp(r"(?:paid\s+to|pay\s+to|payment\s+to)\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{1,40}?)\s+via\b",
          caseSensitive: false),
      RegExp(r"\bto\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{1,40}?)\s+via\b",
          caseSensitive: false),
      RegExp(r"(?:paid\s+to|pay\s+to|payment\s+to)\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{2,40})",
          caseSensitive: false),
      RegExp(r"\bto\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{2,40})\b",
          caseSensitive: false),
      RegExp(r"\bat\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{2,40})\b",
          caseSensitive: false),
      // Bank style: "You have paid RM124.65 for myTNB_App."
      RegExp(r"\bfor\s+([A-Za-z0-9][A-Za-z0-9 &'\._\-]{2,40})",
          caseSensitive: false),
    ];
    for (final reg in patterns) {
      final m = reg.firstMatch(text) ?? reg.firstMatch(title);
      if (m != null) {
        final name = _cleanMerchant(m.group(1)!);
        if (!_looksLikeWalletApp(name)) return name;
      }
    }
    // Fallback: use the title if it reads like a merchant name.
    final t = title.trim();
    if (t.isNotEmpty && !_looksLikeWalletApp(t) && !t.contains('RM')) {
      return _cleanMerchant(t);
    }
    return '';
  }

  static bool _looksLikeWalletApp(String s) {
    final lower = s.toLowerCase();
    return lower.contains('wallet') ||
        lower.contains('touch') ||
        lower.contains('boost') ||
        lower.contains('grab') ||
        lower.contains('bank') ||
        lower.contains('payment') ||
        lower.contains('success') ||
        lower.contains('you have') ||
        lower.contains('transaction') ||
        lower.contains('tng');
  }
}
