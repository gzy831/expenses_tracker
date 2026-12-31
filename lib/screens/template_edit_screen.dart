import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/expense.dart';
import '../services/expense_parser.dart';
import '../services/catalog_store.dart';
import '../services/location_service.dart';
import '../services/parse_template_store.dart';
import '../services/payment_accounts.dart';
import '../widgets/payment_account_dialog.dart';

/// Editor for one app's rules. Per app there are exactly two templates:
///
///   * **记账** — the notification *structure* the user defines by tapping one
///     real notification (amount / currency / shop / place / card), plus lists
///     that keep growing: shops (with real name, address, category) and
///     card-text → account.
///   * **忽略** — only two keyword lists (body / title). Nothing else.
class TemplateEditScreen extends StatefulWidget {
  const TemplateEditScreen({
    super.key,
    this.existing,
    this.apps,
    this.initialSample,
    this.initialPackage,
    this.initialIgnore = false,
    this.existingIgnore,
    this.initialTitle,
  });

  final ParseTemplate? existing;

  /// The same app's template of the other kind, so switching 记账/忽略 edits
  /// that app's own rule instead of overwriting the one already taught.
  final ParseTemplate? existingIgnore;

  /// Title of the notification the editor was opened from (kept apart from the
  /// body so ignore keywords can be filed under the right list).
  final String? initialTitle;
  final List<Map<String, String>>? apps;
  final String? initialSample;
  final String? initialPackage;

  /// Opens straight into the ignore editor when the user picked 忽略模板.
  final bool initialIgnore;

  @override
  State<TemplateEditScreen> createState() => _TemplateEditScreenState();
}

class _TemplateEditScreenState extends State<TemplateEditScreen> {
  late final TextEditingController _sampleCtrl;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _ignoreBodyCtrl;
  late final TextEditingController _ignoreTitleCtrl;
  late final TextEditingController _shopFromCtrl;
  late final TextEditingController _placeFromCtrl;
  late final TextEditingController _paymentFromCtrl;
  late final TextEditingController _counterpartyCtrl;

  String _pkg = '';
  bool _ignore = false;

  /// What the recording template creates: 支出 / 收入 / 还款. Ignore rules do
  /// not use it.
  String _recKind = RecordKind.expense;

  /// This app's two templates. Only the one matching [_ignore] is edited; the
  /// other is carried through untouched so a save can never erase it.
  ParseTemplate? _recTpl;
  ParseTemplate? _ignTpl;
  List<StructureVariant> _variants = [];

  /// A layout being taught right now; while set, the structure fields and the
  /// token canvas describe that new layout instead of the primary one.
  StructureVariant? _draft;
  late final TextEditingController _variantLabelCtrl;
  String _bakSample = '';
  String _bakShopFrom = '';
  String _bakPlaceFrom = '';
  String _bakPayFrom = '';
  String _bakAmount = 'firstNumber';
  String _bakCurrency = 'marker';
  bool _bakLocked = false;
  Map<int, TextSpanRange> _bakSpans = {};
  int _bakMode = 2;

  /// Whether this app's notifications carry a place at all. Off = the record
  /// keeps no address and the parser does not look one up.
  bool _usePlace = true;

  List<ShopEntry> _shops = [];
  List<PaymentRule> _accounts = [];
  List<PaymentAccount> _allAccounts = [];

  /// Which field the next tap annotates.
  /// 0 = amount, 1 = currency, 2 = shop, 3 = place, 4 = card.
  int _mode = 2;
  final Map<int, TextSpanRange> _spans = {};

  /// Words tapped while building an ignore keyword, by their start offset.
  /// Several taps form one phrase instead of one keyword per word.
  final Set<int> _ignSelTitle = {};
  final Set<int> _ignSelBody = {};

  String _amountFrom = 'firstNumber';
  String _currencyFrom = 'marker';

  /// A template that already has a structure is not re-asked: the second
  /// notification of the same app only needs list entries.
  bool _structureLocked = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    // When the editor is opened from a fresh notification (scan page / record),
    // that notification is the sample — otherwise the old one would be shown
    // and the new shop / card could never be added to the lists.
    if (e != null && e.ignore) {
      _ignTpl = e;
      _recTpl = widget.existingIgnore;
    } else {
      _recTpl = e;
      _ignTpl = widget.existingIgnore;
    }
    final incoming = widget.initialSample?.trim() ?? '';
    final sample = incoming.isNotEmpty ? incoming : (e?.sampleText ?? '');
    _sampleCtrl = TextEditingController(text: sample);
    // A freshly opened notification wins over the stored sample: its title
    // belongs to the text now in the box, not to the rule taught earlier.
    final incomingTitle = widget.initialTitle?.trim() ?? '';
    _titleCtrl = TextEditingController(
        text: incomingTitle.isNotEmpty
            ? incomingTitle
            : (e?.sampleTitle ?? '').trim());
    _ignoreBodyCtrl = TextEditingController(
        text: (e?.ignoreBodyKeywords ?? const []).join(', '));
    _ignoreTitleCtrl = TextEditingController(
        text: (e?.ignoreTitleKeywords ?? const []).join(', '));
    // Nothing is guessed: until the user taps words for a field it stays
    // empty, so the preview does not invent a shop / place out of position.
    _shopFromCtrl = TextEditingController(text: e?.shopFrom ?? '');
    _placeFromCtrl = TextEditingController(text: e?.placeFrom ?? '');
    _paymentFromCtrl = TextEditingController(text: e?.paymentFrom ?? '');
    _counterpartyCtrl = TextEditingController(text: e?.counterparty ?? '');
    _variants = _dedupeVariants(e?.variants ?? const <StructureVariant>[]);
    _variantLabelCtrl = TextEditingController();
    _pkg = e?.package ?? widget.initialPackage ?? '';
    _ignore = e?.ignore ?? widget.initialIgnore;
    _recKind = e != null && !e.ignore ? e.recordKind : RecordKind.expense;
    _usePlace = e?.usePlace ?? true;
    _shops = _dedupeShops(e?.shops ?? const <ShopEntry>[]);
    _accounts = _dedupeAccounts(e?.paymentRules ?? const <PaymentRule>[]);
    _amountFrom = (e?.amountFrom ?? 'firstNumber');
    _currencyFrom = (e?.currencyFrom ?? 'marker');
    _structureLocked =
        e != null && !e.ignore && e.sampleText.trim().isNotEmpty;
    // Re-opening a taught template must show the words it was taught with:
    // otherwise the chips look untouched and the saved rules look invented.
    if (e != null && !e.ignore && _sampleCtrl.text.trim().isNotEmpty) {
      _adoptTaughtLayout();
      _applySelectionFromSpecs(_primaryAsVariant);
    }
    _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    final list = await PaymentAccountStore.getAll();
    if (!mounted) return;
    setState(() => _allAccounts = list);
  }

  @override
  void dispose() {
    for (final c in [
      _sampleCtrl,
      _titleCtrl,
      _ignoreBodyCtrl,
      _ignoreTitleCtrl,
      _shopFromCtrl,
      _placeFromCtrl,
      _paymentFromCtrl,
      _counterpartyCtrl,
      _variantLabelCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The template of the kind currently shown.
  ParseTemplate? get _currentTpl => _ignore ? _ignTpl : _recTpl;

  /// Switching 记账/忽略 loads the other kind's rule (or starts empty) — the
  /// one being left behind is never rewritten.
  void _switchKind(bool ignore) {
    if (_ignore == ignore) return;
    setState(() => _ignore = ignore);
    final t = ignore ? _ignTpl : _recTpl;
    _ignoreBodyCtrl.text = (t?.ignoreBodyKeywords ?? const []).join(', ');
    _ignoreTitleCtrl.text = (t?.ignoreTitleKeywords ?? const []).join(', ');
    _recKind = t != null && !t.ignore ? t.recordKind : RecordKind.expense;
    _usePlace = t?.usePlace ?? true;
    _shops = _dedupeShops(t?.shops ?? const <ShopEntry>[]);
    _accounts = _dedupeAccounts(t?.paymentRules ?? const <PaymentRule>[]);
    _shopFromCtrl.text = t?.shopFrom ?? '';
    _placeFromCtrl.text = t?.placeFrom ?? '';
    _paymentFromCtrl.text = t?.paymentFrom ?? '';
    _counterpartyCtrl.text = t?.counterparty ?? '';
    _amountFrom = t?.amountFrom ?? 'firstNumber';
    _currencyFrom = t?.currencyFrom ?? 'marker';
    _spans.clear();
    _ignSelTitle.clear();
    _ignSelBody.clear();
    _structureLocked =
        t != null && !t.ignore && t.sampleText.trim().isNotEmpty;
    if (t != null && !t.ignore && _sampleCtrl.text.trim().isNotEmpty) {
      _adoptTaughtLayout();
      _applySelectionFromSpecs(_primaryAsVariant);
    }
    setState(() {});
  }

  List<String> _splitCsv(String raw) => raw
      .split(RegExp(r'[,，]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  /// Every place each keyword appears in [text], so the word chips can show
  /// which part of the notification a phrase already covers.
  List<TextSpanRange> _keywordRanges(String text, List<String> words) =>
      ParseTemplateStore.keywordRanges(text, words);

  /// The phrase built from the tapped words, in the order they appear.
  String _phraseFrom(String text, Set<int> sel) {
    if (sel.isEmpty) return '';
    final toks = ParseTemplateStore.tokenize(text)
        .where((t) => sel.contains(t.start))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    if (toks.isEmpty) return '';
    return text
        .substring(toks.first.start, toks.last.end)
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[\s:,;\-–—]+'), '')
        .replaceAll(RegExp(r'[\s:,;\-–—]+$'), '')
        .trim();
  }

  void _toggleKeyword(TextEditingController ctrl, String word) {
    final w = word.trim();
    if (w.isEmpty) return;
    final list = _splitCsv(ctrl.text);
    final exists = list.any((e) => e.toLowerCase() == w.toLowerCase());
    setState(() {
      ctrl.text = (exists
              ? list.where((e) => e.toLowerCase() != w.toLowerCase())
              : [...list, w])
          .join(', ');
    });
  }

  // ---- Annotation ------------------------------------------------------

  List<TemplateToken> get _tokens =>
      ParseTemplateStore.tokenize(_sampleCtrl.text);

  /// Tokens currently covered by [mode]'s span.
  List<TemplateToken> _tokensIn(int mode) {
    final span = _spans[mode];
    if (span == null) return const [];
    return _tokens.where(span.containsToken).toList();
  }

  /// Selection as text, with the separators between the tapped words removed:
  /// tapping "SUSHIRO" and "1U" yields "SUSHIRO 1U", not "SUSHIRO - 1U".
  String _spanText(int mode, {bool keepSeparators = false}) {
    final span = _spans[mode];
    if (span == null) return '';
    var raw = span.slice(_sampleCtrl.text).trim();
    if (!keepSeparators) {
      raw = raw.replaceAll(RegExp(r'\s*[-–—@]\s*'), ' ');
    }
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// First number-looking token covered by the span (used for the amount).
  TemplateToken? _numericIn(int mode) {
    for (final t in _tokensIn(mode)) {
      if (RegExp(r'^[0-9]').hasMatch(t.text)) return t;
    }
    return null;
  }

  bool _isFirstNumber(TemplateToken t) {
    for (final x in _tokens) {
      if (RegExp(r'^[0-9]').hasMatch(x.text)) return x.start == t.start;
    }
    return false;
  }

  // ---- De-duplication ---------------------------------------------------
  //
  // A list that silently grows a second copy of the same row is worse than a
  // list that refuses the add: the parser then has two identical rules and the
  // user cannot tell which one is live. Every list is normalised on load and
  // again on save, so old duplicates heal as well.

  static String _variantKey(StructureVariant v) => [
        v.shopFrom.trim().toLowerCase(),
        v.placeFrom.trim().toLowerCase(),
        v.paymentFrom.trim().toLowerCase(),
        v.amountFrom.trim().toLowerCase(),
        v.currencyFrom.trim().toLowerCase(),
        v.sampleText.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase(),
      ].join('|');

  static List<StructureVariant> _dedupeVariants(
      Iterable<StructureVariant> list) {
    final seen = <String>{};
    final out = <StructureVariant>[];
    for (final v in list) {
      if (seen.add(_variantKey(v))) out.add(v);
    }
    return out;
  }

  static List<ShopEntry> _dedupeShops(Iterable<ShopEntry> list) {
    final seen = <String>{};
    final out = <ShopEntry>[];
    for (final s in list) {
      final k = s.normalizedKey;
      if (k.isEmpty || seen.add(k)) out.add(s);
    }
    return out;
  }

  static List<PaymentRule> _dedupeAccounts(Iterable<PaymentRule> list) {
    final seen = <String>{};
    final out = <PaymentRule>[];
    for (final a in list) {
      final k = a.trigger.trim().toLowerCase();
      if (k.isEmpty || seen.add(k)) out.add(a);
    }
    return out;
  }

  /// True when [v] duplicates a layout already in the list (other than the one
  /// being edited).
  bool _variantExists(StructureVariant v) => _variants.any((e) =>
      e.id != v.id && _variantKey(e) == _variantKey(v));

  /// The single word right before [start] — the "left side" of the two words
  /// that clamp a value. Only one token, so "with your" never turns into
  /// "PETALING JAYA with your" and pushes the anchor to the wrong place.
  String? _wordBefore(int start) {
    final head = _sampleCtrl.text.substring(0, start);
    final toks = ParseTemplateStore.tokenize(head);
    if (toks.isEmpty) return null;
    final t = toks.last;
    if (!RegExp(r'^[A-Za-z][A-Za-z]*$').hasMatch(t.text)) return null;
    if (t.text.length > 20) return null;
    return t.text;
  }

  /// Stop marker for a selection ending at [end]: `currency` when the amount
  /// (or the "RM" in front of it) starts right after, the punctuation that
  /// comes first ("." after "Touch 'n Go Card"), otherwise the next word.
  ///
  /// This is what keeps a value from swallowing the rest of the sentence.
  String _endFor(int end) {
    final raw = _sampleCtrl.text;
    if (end >= raw.length) return '';
    final punct = RegExp(r'^\s*([.!?,;:|])').firstMatch(raw.substring(end));
    if (punct != null) return punct.group(1)!;
    final next = _tokens.where((t) => t.start >= end).toList();
    if (next.isEmpty) return '';
    final t = next.first;
    if (RegExp(r'^[0-9]').hasMatch(t.text)) return 'currency';
    if (RegExp(
            r'^(RM|MYR|SGD|USD|EUR|GBP|CNY|RMB|THB|JPY|AUD|INR|¥|€|£|\$)$',
            caseSensitive: false)
        .hasMatch(t.text)) {
      return 'currency';
    }
    return t.text;
  }

  /// Tapping defines the structure: the words around the tapped value become
  /// the anchors another notification of the same app will also carry.
  void _recomputeAnchors() {
    if (_structureLocked) return;
    final sample = _sampleCtrl.text;
    final shop = _spans[2];
    final place = _spans[3];
    final pay = _spans[4];

    // Amount
    final amt = _numericIn(0);
    if (amt != null) {
      if (_isFirstNumber(amt)) {
        _amountFrom = 'firstNumber';
      } else {
        final w = _wordBefore(_spans[0]?.start ?? amt.start);
        _amountFrom = (w != null) ? 'after:$w' : 'firstNumber';
      }
    }

    // Currency: "跟随通知" unless the user picked a symbol that differs from RM.
    final cur = _tappedCurrency();
    if (cur.isNotEmpty) {
      _currencyFrom = Currencies.fromMarker(cur) == 'RM' ? 'marker' : cur;
    }

    if (shop != null) {
      final w = _wordBefore(shop.start);
      final end = _endFor(shop.end);
      if (w != null && w.length <= 20) {
        _shopFromCtrl.text = 'between:$w|$end';
      } else {
        // Nothing in front of it: the amount still ends the value.
        _shopFromCtrl.text = end == 'currency' ? 'amountBefore' : 'between:|$end';
      }
    }
    if (place != null && _usePlace) {
      final end = _endFor(place.end);
      // "…MALL - 1 UTAMA": the separator right before the branch is the
      // start marker, so the place stops at the tapped words instead of
      // swallowing the address that follows.
      final sep = RegExp(r'([-–—@])\s*$')
          .firstMatch(sample.substring(0, place.start));
      if (sep != null) {
        _placeFromCtrl.text = 'between:${sep.group(1)}|$end';
      } else {
        final w = _wordBefore(place.start);
        _placeFromCtrl.text = (w != null && w.length <= 20)
            ? 'between:$w|$end'
            : 'between:|$end';
      }
    }
    if (pay != null) {
      final w = _wordBefore(pay.start);
      final end = _endFor(pay.end);
      _paymentFromCtrl.text = 'between:${w != null && w.length <= 20 ? w : ''}|$end';
    }
    setState(() {});
  }

  String _tappedCurrency() {
    final span = _spans[1];
    if (span == null) return '';
    final raw = span.slice(_sampleCtrl.text).trim();
    if (raw.isEmpty) return '';
    // A tapped currency word is only a marker when it looks like one.
    return RegExp(r'^(RM|MYR|SGD|USD|EUR|GBP|CNY|RMB|THB|JPY|AUD|INR|¥|€|£|\$)$',
            caseSensitive: false)
        .hasMatch(raw)
        ? raw
        : '';
  }

  void _onTapToken(TemplateToken t) {
    if (_ignore) {
      _toggleKeyword(_ignoreBodyCtrl, t.text);
      return;
    }
    final cur = _spans[_mode];
    setState(() {
      if (cur == null) {
        _spans[_mode] = TextSpanRange(t.start, t.end);
      } else if (cur.containsToken(t)) {
        // Tap one of the selected words again to drop it; the rest keeps its
        // first-to-last span so many-word values stay selectable.
        final rest = _tokensIn(_mode)
            .where((x) => !(x.start == t.start && x.end == t.end))
            .toList();
        if (rest.isEmpty) {
          _spans.remove(_mode);
        } else {
          _spans[_mode] = TextSpanRange(rest.first.start, rest.last.end);
        }
      } else {
        // Tap a word before/after the selection to cover the whole value.
        _spans[_mode] =
            TextSpanRange(math.min(cur.start, t.start), math.max(cur.end, t.end));
      }
    });
    _recomputeAnchors();
  }

  /// The primary structure expressed as a variant, so it competes with the
  /// listing on equal terms.
  StructureVariant get _primaryAsVariant => StructureVariant(
        id: 'primary',
        label: '主结构',
        sampleText: _sampleCtrl.text,
        shopFrom: _shopFromCtrl.text.trim(),
        placeFrom: _placeFromCtrl.text.trim(),
        paymentFrom: _paymentFromCtrl.text.trim(),
        amountFrom: _amountFrom,
        currencyFrom: _currencyFrom,
      );

  /// Which taught layout this notification actually resolves with, and the
  /// result. While a new layout is being drafted only that draft is tried.
  (int, ParsedExpense?) _previewPick() {
    if (_draft != null) {
      return (
        0,
        ExpenseParser.parseStructured(
          '',
          _sampleCtrl.text,
          shopFrom: _shopFromCtrl.text.trim(),
          placeFrom: _placeFromCtrl.text.trim(),
          paymentFrom: _paymentFromCtrl.text.trim(),
          amountFrom: _amountFrom,
          currencyFrom: _currencyFrom,
        )
      );
    }
    return ExpenseParser.pickLayout(
        [_primaryAsVariant, ..._variants], '', _sampleCtrl.text);
  }

  ParsedExpense? _preview() => _previewPick().$2;

  String _previewLayoutLabel() {
    final (index, _) = _previewPick();
    if (_draft != null) return '这种结构（正在教）';
    if (index <= 0) return '主结构';
    return _variants[index - 1].label.isEmpty
        ? '结构 ${index + 1}'
        : _variants[index - 1].label;
  }

  // ---- Shop list -------------------------------------------------------

  /// The shop the structure (or the current selection) says this notification is
  /// about: the tapped words win, so a two-word name can be corrected.
  String _shopGuess() {
    final picked = _spanText(2);
    if (picked.isNotEmpty) return picked;
    return _preview()?.shop.trim() ?? '';
  }

  String _placeGuess() {
    final picked = _spanText(3);
    if (picked.isNotEmpty) return picked;
    return _preview()?.address.trim() ?? '';
  }

  static const _kNewCategory = '__new_category__';
  static const _kNewAccount = '__new_account__';

  /// Small one-field dialog used by the lists ("新增分类 / 新增子分类").
  Future<String?> _promptText(BuildContext context, String title) async {
    final ctrl = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入名称'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('确定')),
        ],
      ),
    );
    ctrl.dispose();
    return r;
  }

  Future<void> _addShop({ShopEntry? editing}) async {
    final catalog = await CatalogStore.getCategories();
    final prefSubs = await CatalogStore.subsFor(editing?.category ?? '');
    if (!mounted) return;
    final shop = _shopGuess();
    final place = _placeGuess();
    final initialQuery =
        [shop, place].where((e) => e.trim().isNotEmpty).join(' ').trim();

    final result = await showDialog<ShopEntry>(
      context: context,
      builder: (ctx) {
        final match = TextEditingController(text: editing?.match ?? shop);
        final name = TextEditingController(text: editing?.name ?? '');
        final address = TextEditingController(text: editing?.address ?? '');
        final sub = TextEditingController(text: editing?.subCategory ?? '');
        final search = TextEditingController(text: initialQuery);
        var found = <PlaceCandidate>[];
        var stats = '';
        var busy = false;
        var searched = false;
        var cat = editing?.category ?? '';
        var cats = catalog;
        var subs = prefSubs;
        double? lat = editing?.lat;
        double? lng = editing?.lng;
        var shopPlace = editing?.usePlace ?? true;
        int? pickedIndex;
        var autoStarted = false;

        Future<void> runSearch(StateSetter setLocal) async {
          final q = search.text.trim();
          if (q.isEmpty) {
            setLocal(() => stats = '先填店名或地点再搜');
            return;
          }
          setLocal(() {
            busy = true;
            found = [];
            pickedIndex = null;
            stats = '搜索中…';
          });
          await LocationService.searchPlaces(
            q,
            onPartial: (p) {
              if (!ctx.mounted) return;
              setLocal(() {
                found = p.places;
                stats = p.stats.isNotEmpty ? p.stats : p.error;
              });
            },
          );
          if (!ctx.mounted) return;
          setLocal(() {
            busy = false;
            searched = true;
          });
        }

        // A shop + place is already known, so the search starts on its own —
        // the user only has to pick the right one. Scheduled once, after the
        // dialog is on screen.
        bool startAuto(StateSetter setLocal2) {
          if (autoStarted || initialQuery.isEmpty) return false;
          autoStarted = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (ctx.mounted) runSearch(setLocal2);
          });
          return true;
        }

        return StatefulBuilder(
          builder: (ctx2, setLocal) {
            startAuto(setLocal);
            return AlertDialog(
            title: Text(editing == null ? '加入店名清单' : '编辑店名条列'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: match,
                      decoration: const InputDecoration(
                        labelText: '通知里的写法（用来匹配）',
                        hintText: 'SUSHIRO 1U',
                        helperText: '大小写、空格和「-」不影响匹配',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: search,
                            decoration: const InputDecoration(
                              labelText: '搜索（店名 + 地点）',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            onSubmitted: (_) => runSearch(setLocal),
                          ),
                        ),
                        IconButton(
                          tooltip: '搜索',
                          icon: busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2))
                              : const Icon(Icons.search),
                          onPressed: busy ? null : () => runSearch(setLocal),
                        ),
                      ],
                    ),
                    if (stats.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(stats,
                            style: const TextStyle(
                                fontSize: 10, color: Colors.grey)),
                      ),
                    if (found.isNotEmpty)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 240),
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              for (var i = 0; i < found.length; i++)
                                ListTile(
                                  dense: true,
                                  selected: pickedIndex == i,
                                  leading: Icon(
                                    pickedIndex == i
                                        ? Icons.check_circle
                                        : Icons.place,
                                    size: 18,
                                    color: Colors.teal,
                                  ),
                                  title: Text(found[i].name,
                                      style: const TextStyle(fontSize: 13)),
                                  subtitle: Text(
                                    [
                                      if (found[i].address.isNotEmpty)
                                        found[i].address,
                                      if (found[i].distanceKm != null)
                                        '${found[i].distanceKm!.toStringAsFixed(1)} km',
                                    ].join(' · '),
                                    style: const TextStyle(fontSize: 10),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () => setLocal(() {
                                    pickedIndex = i;
                                    name.text = found[i].name;
                                    // A shop marked "no address" ignores what
                                    // the search returned, otherwise the switch
                                    // would be contradicted by the saved row.
                                    if (shopPlace) {
                                      address.text =
                                          found[i].address.isNotEmpty
                                              ? found[i].address
                                              : found[i].name;
                                      lat = found[i].lat;
                                      lng = found[i].lng;
                                    }
                                  }),
                                ),
                            ],
                          ),
                        ),
                      ),
                    if (searched && found.isEmpty && !busy)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text('没有搜到，可以直接手填店名和地址。',
                            style: TextStyle(fontSize: 10, color: Colors.grey)),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: name,
                      decoration: const InputDecoration(
                        labelText: '清单里的店名（真实店名）',
                        hintText: 'Sushiro 1 Utama',
                        helperText: '选上面的结果会自动填；留空就用左侧写法',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: shopPlace,
                      onChanged: (v) => setLocal(() {
                        shopPlace = v;
                        if (!v) {
                          address.clear();
                          lat = null;
                          lng = null;
                        }
                      }),
                      title: const Text('记录地址',
                          style: TextStyle(fontSize: 13)),
                      subtitle: Text(
                        shopPlace
                            ? '这家店的记录会带地址（可在上面搜索或手填）'
                            : '这家店不记录地址：套用模板时地址直接留空',
                        style: const TextStyle(fontSize: 10, height: 1.3),
                      ),
                    ),
                    if (shopPlace) ...[
                      const SizedBox(height: 6),
                      TextField(
                        controller: address,
                        decoration: const InputDecoration(
                          labelText: '地址（选结果自动填，可手改）',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: cats.contains(cat) ? cat : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: '分类（可选，可新增）',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        for (final c in cats)
                          DropdownMenuItem(value: c, child: Text(c)),
                        const DropdownMenuItem(
                          value: _kNewCategory,
                          child: Text('＋ 新增分类'),
                        ),
                      ],
                      onChanged: (v) async {
                        if (v == _kNewCategory) {
                          final name = await _promptText(ctx2, '新增分类');
                          if (name == null || name.isEmpty) return;
                          await CatalogStore.addCategory(name);
                          final list = await CatalogStore.getCategories();
                          final subsOf = await CatalogStore.subsFor(name);
                          setLocal(() {
                            cats = list;
                            cat = name;
                            subs = subsOf;
                          });
                          return;
                        }
                        final subsOf =
                            v == null ? <String>[] : await CatalogStore.subsFor(v);
                        setLocal(() {
                          cat = v ?? '';
                          subs = subsOf;
                        });
                      },
                    ),
                    if (subs.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final x in subs)
                            ChoiceChip(
                              label: Text(x, style: const TextStyle(fontSize: 11)),
                              selected: sub.text == x,
                              onSelected: (_) => setLocal(() => sub.text = x),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: sub,
                            decoration: const InputDecoration(
                              labelText: '子分类（可选，如 午餐 / 咖啡）',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '新增子分类',
                          icon: const Icon(Icons.add_circle_outline, size: 20),
                          onPressed: () async {
                            final name = await _promptText(ctx2, '新增子分类');
                            if (name == null || name.isEmpty) return;
                            if (cat.isEmpty) {
                              // A sub-category always belongs to a category.
                              await CatalogStore.addCategory('其他');
                              final list = await CatalogStore.getCategories();
                              setLocal(() => cats = list);
                              cat = '其他';
                            }
                            await CatalogStore.addSubCategory(cat, name);
                            final subsOf = await CatalogStore.subsFor(cat);
                            setLocal(() {
                              subs = subsOf;
                              sub.text = name;
                            });
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(
                onPressed: () {
                  final m = match.text.trim();
                  if (m.isEmpty) return;
                  Navigator.pop(
                    ctx,
                    ShopEntry(
                      match: m,
                      name: name.text.trim(),
                      address: address.text.trim(),
                      category: cat,
                      subCategory: sub.text.trim(),
                      lat: lat,
                      lng: lng,
                      usePlace: shopPlace,
                    ),
                  );
                },
                child: Text(editing == null ? '加入清单' : '保存'),
              ),
            ],
          );
          },
        );
      },
    );

    if (result == null) return;
    setState(() {
      final key = result.normalizedKey;
      _shops = _shops
          .where((s) =>
              s.normalizedKey != key &&
              (editing == null || s.normalizedKey != editing.normalizedKey))
          .toList()
        ..add(result);
      _shops = _dedupeShops(_shops);
    });
  }

  // ---- Payment rules ---------------------------------------------------

  Future<void> _addPayment({PaymentRule? editing, String? prefill}) async {
    if (_allAccounts.isEmpty) {
      await _addAccount();
      if (!mounted || _allAccounts.isEmpty) return;
    }
    final result = await showDialog<PaymentRule>(
      context: context,
      builder: (ctx) {
        final trigger = TextEditingController(
            text: editing?.trigger ??
                (prefill?.trim().isNotEmpty == true
                    ? prefill!.trim()
                    : (_preview()?.paymentMethod ?? '')));
        var accountId = editing?.accountId ?? _allAccounts.first.id;
        return StatefulBuilder(
          builder: (ctx2, setLocal) => AlertDialog(
            title: Text(editing == null ? '这句话记到哪个账户' : '编辑付款匹配'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: trigger,
                  decoration: const InputDecoration(
                    labelText: '通知里的字眼（匹配用）',
                    hintText: 'Maybank Visa 2 Gold Card ••2607',
                    helperText: '只要正文出现这几个字，就记到下面这个账户',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: accountId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: '账户',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final a in _allAccounts)
                      DropdownMenuItem(
                        value: a.id,
                        child: Text('${a.category} · ${a.display}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    const DropdownMenuItem(
                      value: _kNewAccount,
                      child: Text('＋ 新建付款方式'),
                    ),
                  ],
                  onChanged: (v) async {
                    if (v == _kNewAccount) {
                      final draft = await showPaymentAccountDialog(ctx2);
                      if (draft == null) return;
                      final created = await savePaymentAccount(draft);
                      if (!mounted) return;
                      setState(() => _allAccounts = [..._allAccounts, created]);
                      setLocal(() => accountId = created.id);
                      return;
                    }
                    setLocal(() => accountId = v ?? '');
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(
                onPressed: () => Navigator.pop(
                    ctx,
                    PaymentRule(
                        trigger: trigger.text.trim(), accountId: accountId)),
                child: Text(editing == null ? '加入' : '保存'),
              ),
            ],
          ),
        );
      },
    );
    if (result == null || result.trigger.isEmpty) return;
    setState(() {
      _accounts = _accounts
          .where((a) =>
              a.trigger.toLowerCase() != result.trigger.toLowerCase() &&
              (editing == null || a.trigger != editing.trigger))
          .toList()
        ..add(result);
      _accounts = _dedupeAccounts(_accounts);
    });
  }

  Future<void> _addAccount() async {
    final draft = await showPaymentAccountDialog(context);
    if (draft == null) return;
    final acct = await savePaymentAccount(draft);
    if (!mounted) return;
    setState(() => _allAccounts = [..._allAccounts, acct]);
  }

  // ---- Save ------------------------------------------------------------

  void _save() {
    if (_pkg.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先选一个 App')));
      return;
    }
    // A recording template always needs a structure; an ignore template has
    // none (its keywords are the whole rule).
    // The id decides which stored rule is updated: keeping the other kind's
    // template out of this id is what stops 忽略 from replacing 记账.
    final base = _currentTpl;
    Navigator.of(context).pop(
      ParseTemplate(
        // A rule borrowed from another app (or a generic one) is only the
        // starting point: keeping its id would rewrite that shared rule instead
        // of teaching this app its own.
        id: base != null && base.package == _pkg
            ? base.id
            : DateTime.now().microsecondsSinceEpoch.toString(),
        label: _pkg,
        package: _pkg,
        sampleText: _sampleCtrl.text,
        sampleTitle: _titleCtrl.text.trim(),
        // Category / sub-category live in the shop list now; a template no
        // longer carries defaults for them.
        category: '',
        subCategory: '',
        // Currency follows the notification: an embedded "£" or "S$" decides,
        // and the record stores both the original amount and the RM value.
        currency: '',
        ignore: _ignore,
        recordKind: _ignore ? RecordKind.expense : _recKind,
        counterparty: _ignore || _recKind != RecordKind.transfer
            ? ''
            : _counterpartyCtrl.text.trim(),
        generic: !_ignore,
        shops: _ignore ? const [] : _dedupeShops(_shops),
        paymentRules: _ignore ? const [] : _dedupeAccounts(_accounts),
        shopFrom: _shopFromCtrl.text.trim(),
        placeFrom: _usePlace ? _placeFromCtrl.text.trim() : '',
        usePlace: _ignore ? true : _usePlace,
        paymentFrom: _paymentFromCtrl.text.trim(),
        amountFrom: _amountFrom,
        currencyFrom: _currencyFrom,
        variants: _ignore ? const [] : _dedupeVariants(_variants),
        ignoreBodyKeywords: _splitCsv(_ignoreBodyCtrl.text),
        ignoreTitleKeywords: _splitCsv(_ignoreTitleCtrl.text),
      ),
    );
  }

  // ---- UI -------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final apps = widget.apps ?? const <Map<String, String>>[];
    final tokens = _tokens;
    return Scaffold(
      appBar: AppBar(
          title: Text(_ignore
              ? '忽略模板'
              : '${RecordKind.label(_recKind)}模板')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _pkg.isEmpty ? null : _pkg,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '哪个 App 的通知',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final a in apps)
                DropdownMenuItem(
                  value: a['package'],
                  child: Text('${a['label']}（${a['package']}）',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              if (_pkg.isNotEmpty && !apps.any((a) => a['package'] == _pkg))
                DropdownMenuItem(value: _pkg, child: Text(_pkg)),
            ],
            onChanged: (v) => setState(() => _pkg = v ?? ''),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              padding:
                  WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
            ),
            segments: const [
              ButtonSegment<String>(
                  value: RecordKind.expense, label: Text('支出')),
              ButtonSegment<String>(
                  value: RecordKind.income, label: Text('收入')),
              ButtonSegment<String>(
                  value: RecordKind.transfer, label: Text('还款')),
              ButtonSegment<String>(value: 'ignore', label: Text('忽略')),
            ],
            selected: {_ignore ? 'ignore' : _recKind},
            onSelectionChanged: (v) {
              final picked = v.first;
              if (picked == 'ignore') {
                _switchKind(true);
                return;
              }
              _switchKind(false);
              setState(() => _recKind = picked);
            },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _sampleCtrl,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: '示例通知原文（正文）',
              hintText: '只放通知正文；标题单独显示在下面，不参与解析',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
            onChanged: (_) {
              _spans.clear();
              _ignSelBody.clear();
              setState(() {});
            },
          ),
          if (!_ignore && _titleCtrl.text.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.title, size: 14, color: Colors.grey.shade600),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '通知标题：${_titleCtrl.text.trim()}',
                    style:
                        TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.only(left: 18, top: 2),
              child: Text(
                '标题不参与字段解析，也不会放进示例原文；'
                '它只在切到「忽略」时作为「标题关键词」的来源。',
                style: TextStyle(fontSize: 10, color: Colors.grey, height: 1.3),
              ),
            ),
          ],
          if (_ignore) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: '标题（这一行属于「标题关键词」）',
                hintText: '这段文字出现在标题里就整条忽略',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(() => _ignSelTitle.clear()),
            ),
          ] else ...[
            const SizedBox(height: 10),
            _modeChips(),
          ],
          const SizedBox(height: 8),
          if (!_ignore) ...[
            _tokenCanvas(tokens),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '选一个字段，再点原文里的词；点和它相连的词可以把整段选上，'
                '再点一次取消那个词。',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (_ignore) ...[
            _ignorePart('标题', _titleCtrl, _ignoreTitleCtrl,
                sel: _ignSelTitle,
                hint: 'Promotion',
                help: '点一个或多个字组成短语，再点「加入关键词」；标题里出现这个短语就整条忽略'),
            const SizedBox(height: 12),
            _ignorePart('正文', _sampleCtrl, _ignoreBodyCtrl,
                sel: _ignSelBody,
                hint: 'cashback, promo, OTP',
                help: '点一个或多个字组成短语，再点「加入关键词」；正文里出现这个短语就整条忽略'),
            const SizedBox(height: 16),
          ] else ...[
            _structureCard(),
            const SizedBox(height: 12),
            _shopSection(),
            const SizedBox(height: 12),
            _paymentSection(),
          ],
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: const Text('保存'),
            style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14)),
          ),
        ],
      ),
    );
  }

  /// Drops what was selected for [mode] and the rule that came from it.
  /// Tapping the × on a chip is the fast path: no re-tapping every word.
  void _clearField(int mode) {
    setState(() {
      _spans.remove(mode);
      switch (mode) {
        case 0:
          _amountFrom = 'firstNumber';
        case 1:
          _currencyFrom = 'marker';
        case 2:
          _shopFromCtrl.text = '';
        case 3:
          _placeFromCtrl.text = '';
        case 4:
          _paymentFromCtrl.text = '';
      }
    });
  }

  Widget _modeChips() {
    Widget chip(int mode, String label, Color color, IconData icon) {
      final on = _mode == mode;
      final picked = _spanText(mode, keepSeparators: true);
      return FilterChip(
        avatar: Icon(icon, size: 14, color: on ? Colors.white : color),
        label: Text(
          picked.isEmpty ? label : '$label「$picked」',
          style: TextStyle(
            fontSize: 12,
            color: on ? Colors.white : null,
          ),
        ),
        selected: on,
        selectedColor: color,
        onSelected: (_) => setState(() => _mode = mode),
        // A selection can be undone without hunting the word in the text: the
        // × sits on the chip that shows it.
        onDeleted: picked.isEmpty ? null : () => _clearField(mode),
        deleteIcon: const Icon(Icons.close, size: 14),
        deleteButtonTooltipMessage: '删除$label的选择',
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        chip(0, '金额', Colors.green, Icons.payments),
        chip(1, '货币', Colors.blueGrey, Icons.currency_exchange),
        chip(2, '店名', Colors.orange, Icons.storefront),
        if (_usePlace) chip(3, '地点', Colors.teal, Icons.place),
        chip(4, '付款方式', Colors.purple, Icons.credit_card),
      ],
    );
  }

  /// One ignore card: the part's text is tappable, the chips below are the
  /// keywords it produced. Title and body are separate cards so it is obvious
  /// which list a word goes to.
  Widget _ignorePart(
    String label,
    TextEditingController textCtrl,
    TextEditingController kwCtrl, {
    Set<int>? sel,
    String hint = '',
    String help = '',
  }) {
    final text = textCtrl.text.trim();
    final tokens = ParseTemplateStore.tokenize(text);
    final words = _splitCsv(kwCtrl.text);
    final picked = sel ?? <int>{};
    final ranges = _keywordRanges(text, words);
    final phrase = _phraseFrom(text, picked);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(label == '标题' ? Icons.title : Icons.notes,
                    size: 16, color: Colors.teal),
                const SizedBox(width: 6),
                Text('$label（${words.length} 个关键词）',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
            if (text.isEmpty) ...[
              const SizedBox(height: 6),
              Text(label == '标题' ? '这条通知没有标题，或标题没填在上面。' : '没有正文可点。',
                  style: const TextStyle(fontSize: 11, color: Colors.grey)),
            ] else ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final t in tokens)
                    InkWell(
                      onTap: () => setState(() {
                        if (picked.contains(t.start)) {
                          picked.remove(t.start);
                        } else {
                          picked.add(t.start);
                        }
                      }),
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 3, vertical: 2),
                        decoration: BoxDecoration(
                          color: picked.contains(t.start)
                              ? Colors.teal.withValues(alpha: 0.55)
                              : ranges.any((r) => r.containsToken(t))
                                  ? Colors.teal.withValues(alpha: 0.2)
                                  : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(t.text,
                            style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                ],
              ),
              if (phrase.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text('已选：$phrase',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.teal)),
                    ),
                    TextButton(
                      onPressed: () => setState(picked.clear),
                      child: const Text('清空', style: TextStyle(fontSize: 12)),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () {
                        _toggleKeyword(kwCtrl, phrase);
                        setState(picked.clear);
                      },
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('加入关键词',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Text(help,
                  style:
                      const TextStyle(fontSize: 10, color: Colors.grey)),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final w in words)
                  InputChip(
                    label: Text(w),
                    onDeleted: () => _toggleKeyword(kwCtrl, w),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 14),
                  label: const Text('手动加'),
                  onPressed: () async {
                    final c = TextEditingController();
                    final v = await showDialog<String>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text('新增$label关键词'),
                        content: TextField(
                          controller: c,
                          autofocus: true,
                          decoration: InputDecoration(hintText: hint),
                        ),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('取消')),
                          FilledButton(
                              onPressed: () => Navigator.pop(ctx, c.text.trim()),
                              child: const Text('添加')),
                        ],
                      ),
                    );
                    if (v != null && v.isNotEmpty) _toggleKeyword(kwCtrl, v);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tokenCanvas(List<TemplateToken> tokens) {
    if (tokens.isEmpty) {
      return const Text('粘贴一条通知后，这里会显示可点的词。',
          style: TextStyle(fontSize: 11, color: Colors.grey));
    }
    Color colorOf(TemplateToken t) {
      if (_ignore) return Colors.teal;
      if (_spans[0]?.containsToken(t) ?? false) return Colors.green;
      if (_spans[1]?.containsToken(t) ?? false) return Colors.blueGrey;
      if (_spans[2]?.containsToken(t) ?? false) return Colors.orange;
      if (_spans[3]?.containsToken(t) ?? false) return Colors.teal;
      if (_spans[4]?.containsToken(t) ?? false) return Colors.purple;
      return Colors.grey;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final t in tokens)
            InkWell(
              onTap: () => _onTapToken(t),
              borderRadius: BorderRadius.circular(4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                decoration: BoxDecoration(
                  color: colorOf(t).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(t.text, style: const TextStyle(fontSize: 13)),
              ),
            ),
        ],
      ),
    );
  }

  String _specLabel(String spec) {
    final s = spec.trim();
    if (s.isEmpty) return '不取';
    if (s == 'firstNumber') return '第一个金额';
    if (s == 'marker') return '跟随金额旁的货币符号';
    if (s == 'amountBefore') return '金额前面那段';
    if (s == 'dash') return '「-」后面';
    if (s.toLowerCase().startsWith('after:')) {
      return '「${s.substring(s.indexOf(':') + 1)}」后面';
    }
    if (s.toLowerCase().startsWith('before:')) {
      return '「${s.substring(s.indexOf(':') + 1)}」前面';
    }
    if (s.toLowerCase().startsWith('between:')) {
      final parts = s.substring(s.indexOf(':') + 1).split('|');
      final a = parts.first.trim();
      final b = parts.length > 1 ? parts[1].trim() : '';
      final from = a.isEmpty ? '开头' : '「$a」后';
      final to = b.isEmpty
          ? '标点前'
          : (b == 'currency' || b == 'amount' ? '货币前' : '「$b」前');
      return '$from 到 $to';
    }
    return s;
  }

  Widget _structureCard() {
    final p = _preview();
    final rows = <String>[
      if (p?.amount != null) '金额 ${p!.currency} ${p.amount!.toStringAsFixed(2)}',
      if (p != null && p.shop.isNotEmpty) '店名 ${p.shop}',
      if (p != null && p.address.isNotEmpty) '地点 ${p.address}',
      if (p != null && p.paymentMethod.isNotEmpty) '付款方式 ${p.paymentMethod}',
    ];

    return Card(
      color: Colors.teal.withValues(alpha: 0.06),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome, size: 16, color: Colors.teal),
                const SizedBox(width: 6),
                Text(_structureLocked ? '这个 App 的结构（已定义）' : '这个 App 的解析结构',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
                const Spacer(),
                if (_structureLocked)
                  TextButton(
                    onPressed: () => setState(() {
                      _structureLocked = false;
                      _spans.clear();
                    }),
                    child: const Text('重新点选结构', style: TextStyle(fontSize: 11)),
                  ),
              ],
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _usePlace,
              onChanged: (v) => setState(() {
                _usePlace = v;
                _spans.remove(3);
                if (!v) _placeFromCtrl.text = '';
                _mode = v ? _mode : 2;
              }),
              title: const Text('记录地址', style: TextStyle(fontSize: 12)),
              subtitle: Text(
                _usePlace
                    ? '通知里没有分支名就留空，不会去网上乱找'
                    : '这个 App 的记录一律不填地址，解析也不取地点',
                style: const TextStyle(fontSize: 10, height: 1.3),
              ),
            ),
            if (_structureLocked)
              const Text(
                '同一个 App 的同类通知直接套用这份结构；下面只需要补店名和付款账户。',
                style: TextStyle(fontSize: 11, height: 1.4),
              )
            else ...[
              const Text(
                '点选就是定义：你点的位置决定每个字段从哪里取。金额和货币按默认规则'
                '（第一个金额 / 跟随符号）也能解析，想固定就点一下对应的词。',
                style: TextStyle(fontSize: 11, height: 1.4),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('金额：', style: TextStyle(fontSize: 11)),
                  Text(_specLabel(_amountFrom),
                      style: const TextStyle(fontSize: 11, color: Colors.teal)),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Text('货币：', style: TextStyle(fontSize: 11)),
                  Expanded(
                    child: Text(_specLabel(_currencyFrom),
                        style: const TextStyle(fontSize: 11, color: Colors.teal)),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _currencyFrom = 'marker'),
                    child: const Text('跟随通知', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
              _specField('店名从哪取', _shopFromCtrl,
                  hint: '留空 = 不取；点原文的店名后自动填好；也可手写 between:to|.'),
              const SizedBox(height: 8),
              if (_usePlace)
                _specField('地点从哪取', _placeFromCtrl,
                    hint: '留空 = 不取；点分支名后自动填；dash = 店名里「-」后面')
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('地点：不记录（上面的开关关着）',
                      style: TextStyle(fontSize: 11, color: Colors.grey)),
                ),
              const SizedBox(height: 8),
              _specField('付款方式从哪取', _paymentFromCtrl,
                  hint: '留空 = 不取（用付款账户匹配）；点卡名后自动填 between:into|.'),
              if (!_ignore && _recKind == RecordKind.transfer) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _counterpartyCtrl,
                  decoration: const InputDecoration(
                    labelText: '还给谁',
                    hintText: '例如 颜小B；还款要靠这个名字去冲抵欠款',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ],
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.teal.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('用这条通知试解析（命中 ${_previewLayoutLabel()}）：',
                      style: const TextStyle(fontSize: 11, color: Colors.grey)),
                  const SizedBox(height: 4),
                  Text(
                    rows.isEmpty ? '解析不出金额，检查一下示例文本。' : rows.join('\n'),
                    style: const TextStyle(fontSize: 12, height: 1.5),
                  ),
                  if (rows.isNotEmpty && p != null && p.shop.isEmpty &&
                      p.paymentMethod.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        '这套结构对不上这条通知：店名和付款方式都取不到。'
                        '点原文里的词可以另教一套（结构清单会自动加上），'
                        '或直接在下面补店名 / 付款账户。',
                        style: TextStyle(fontSize: 11, color: Colors.orange),
                      ),
                    ),
                ],
              ),
            ),
            _structureList(),
          ],
        ),
      ),
    );
  }

  /// Copies this app's stored templates plus what the page currently shows, so
  /// a rule that misbehaves can be inspected exactly instead of guessed.
  Future<void> _copyTemplateData() async {
    final all = await ParseTemplateStore.getAll();
    final mine =
        all.where((t) => t.package.trim() == _pkg.trim()).toList();
    final payload = {
      'package': _pkg,
      'page': {
        'sample': _sampleCtrl.text,
        'title': _titleCtrl.text.trim(),
        'shopFrom': _shopFromCtrl.text.trim(),
        'placeFrom': _placeFromCtrl.text.trim(),
        'paymentFrom': _paymentFromCtrl.text.trim(),
        'amountFrom': _amountFrom,
        'currencyFrom': _currencyFrom,
        'pickedLayout': _previewLayoutLabel(),
        'variants': _variants.length,
      },
      'stored': mine.map((t) => t.toJson()).toList(),
    };
    await Clipboard.setData(
        ClipboardData(text: const JsonEncoder.withIndent(' ').convert(payload)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('模板数据已复制，粘贴给豆包即可定位')),
    );
  }

  Widget _specField(String label, TextEditingController ctrl, {String hint = ''}) {
    return TextField(
      controller: ctrl,
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      style: const TextStyle(fontSize: 12),
      onChanged: (_) => setState(() {}),
    );
  }

  Widget _shopSection() {
    final guess = _shopGuess();
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            dense: true,
            leading:
                const Icon(Icons.storefront, size: 18, color: Colors.orange),
            title: Text('店名清单（${_shops.length}）',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            subtitle: guess.isEmpty
                ? null
                : Text('这次选中「$guess」，加进清单时会用它去搜真实店名',
                    style: const TextStyle(fontSize: 10)),
            trailing: IconButton(
              icon: const Icon(Icons.add),
              tooltip: guess.isEmpty ? '新增店名' : '把「$guess」加入清单',
              onPressed: () => _addShop(),
            ),
          ),
          if (_shops.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text('还没有条目：未收录的店名会按结构自动取。',
                  style: TextStyle(fontSize: 11, color: Colors.grey)),
            ),
          for (final s in _shops)
            ListTile(
              dense: true,
              title: Text(s.name.isEmpty ? s.match : s.name,
                  style: const TextStyle(fontSize: 13)),
              subtitle: Text(
                [
                  '匹配「${s.match}」',
                  if (!s.usePlace) '不记录地址',
                  if (s.usePlace && s.address.isNotEmpty) s.address,
                  if (s.category.isNotEmpty) s.category,
                  if (s.subCategory.isNotEmpty) s.subCategory,
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // One tap on the row is enough: a shop either carries a
                  // branch address or it does not.
                  Switch(
                    value: s.usePlace,
                    onChanged: (v) => setState(() {
                      final i = _shops.indexWhere((e) => e.match == s.match);
                      if (i < 0) return;
                      _shops = [..._shops]
                        ..[i] =
                            _shops[i].copyWith(usePlace: v, clearPlace: !v);
                    }),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    tooltip: '编辑',
                    onPressed: () => _addShop(editing: s),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    tooltip: '删除',
                    onPressed: () => setState(() =>
                        _shops = [..._shops]
                          ..removeWhere((e) => e.match == s.match)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ---- Structure listing ------------------------------------------------

  /// Starts teaching another layout for the same app. The fields above are
  /// backed up, then reused for the new layout, so tapping words here defines
  /// the variant and never the primary structure.
  void _startVariant([StructureVariant? editing]) {
    _bakSample = _sampleCtrl.text;
    _bakShopFrom = _shopFromCtrl.text;
    _bakPlaceFrom = _placeFromCtrl.text;
    _bakPayFrom = _paymentFromCtrl.text;
    _bakAmount = _amountFrom;
    _bakCurrency = _currencyFrom;
    _bakLocked = _structureLocked;
    _bakSpans = Map.of(_spans);
    _bakMode = _mode;
    setState(() {
      _draft = editing ??
          StructureVariant(id: DateTime.now().microsecondsSinceEpoch.toString());
      _variantLabelCtrl.text = editing?.label ?? '';
      _sampleCtrl.text = editing?.sampleText ?? _sampleCtrl.text;
      _shopFromCtrl.text = editing?.shopFrom ?? '';
      _placeFromCtrl.text = editing?.placeFrom ?? '';
      _paymentFromCtrl.text = editing?.paymentFrom ?? '';
      _amountFrom = editing?.amountFrom ?? 'firstNumber';
      _currencyFrom = editing?.currencyFrom ?? 'marker';
      _structureLocked = false;
      // Editing an existing layout re-selects the words it was taught with, so
      // the highlight always shows what that rule actually refers to.
      if (editing != null) {
        _applySelectionFromSpecs(editing);
      }
    });
    // A fresh layout starts from the words already marked in the sample: the
    // taps are the definition, so the rules below must show what they mean.
    if (editing == null) _recomputeAnchors();
  }

  /// Highlights the words a layout's rules point at, so opening the pencil
  /// shows the same selection it was saved with.
  /// The parser picks a layout by rules, and the one taught from this very
  /// notification always wins. When that is not the primary, the editor shows
  /// and saves *that* layout's rules — otherwise the boxes would describe a
  /// rule the app no longer uses, and the preview would contradict them.
  void _adoptTaughtLayout() {
    final all = <StructureVariant>[_primaryAsVariant, ..._variants];
    final (index, _) = ExpenseParser.pickLayout(
        all, _titleCtrl.text.trim(), _sampleCtrl.text.trim());
    if (index <= 0) return;
    final v = all[index];
    _shopFromCtrl.text = v.shopFrom;
    _placeFromCtrl.text = v.placeFrom;
    _paymentFromCtrl.text = v.paymentFrom;
    _amountFrom = v.amountFrom;
    _currencyFrom = v.currencyFrom;
  }

  void _applySelectionFromSpecs(StructureVariant v) {
    final p = ExpenseParser.parseStructured(
      '',
      _sampleCtrl.text,
      shopFrom: v.shopFrom,
      placeFrom: v.placeFrom,
      paymentFrom: v.paymentFrom,
      amountFrom: v.amountFrom,
      currencyFrom: v.currencyFrom,
    );
    _spans.clear();
    _spanForAmountAndCurrency(v, p?.currency ?? '');
    _spanForValue(2, p?.shop);
    if (_usePlace) _spanForValue(3, p?.address);
    _spanForValue(4, p?.paymentMethod);
  }

  /// Marks the amount and currency words a layout reads, so the 金额 / 货币
  /// chips show what was chosen when the template was taught.
  void _spanForAmountAndCurrency(StructureVariant v, String currency) {
    final raw = _sampleCtrl.text;
    if (raw.isEmpty) return;
    final lower = raw.toLowerCase();
    final nums = _tokens
        .where((t) => RegExp(r'^[0-9][0-9.,]*$').hasMatch(t.text))
        .toList();
    if (nums.isEmpty) return;
    TemplateToken? amount;
    final spec = v.amountFrom.trim().toLowerCase();
    if (spec.startsWith('after:')) {
      final w = spec.substring(6).trim();
      final at = w.isEmpty ? -1 : lower.indexOf(w);
      if (at >= 0) {
        for (final t in nums) {
          if (t.start >= at + w.length) {
            amount = t;
            break;
          }
        }
      }
    }
    amount ??= nums.first;
    _spans[0] = TextSpanRange(amount.start, amount.end);

    // Currency: a pinned literal, otherwise the symbol glued to the amount.
    final curSpec = v.currencyFrom.trim();
    String want = curSpec.isNotEmpty && curSpec != 'marker' ? curSpec : '';
    if (want.isEmpty && currency.isNotEmpty && currency != 'RM') want = currency;
    TemplateToken? cur;
    for (final t in _tokens) {
      if (t.end > amount.start) break;
      final same = want.isEmpty
          ? RegExp(r'^(RM|MYR|SGD|USD|EUR|GBP|CNY|RMB|THB|JPY|AUD|INR|¥|€|£|\$)$',
                  caseSensitive: false)
              .hasMatch(t.text)
          : t.text.toLowerCase() == want.toLowerCase();
      if (same) cur = t;
    }
    if (cur != null && amount.start - cur.end <= 2) {
      _spans[1] = TextSpanRange(cur.start, cur.end);
    }
  }

  /// Widens [value] back to the tapped words that produced it.
  void _spanForValue(int mode, String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return;
    final raw = _sampleCtrl.text;
    var i = raw.toLowerCase().indexOf(v.toLowerCase());
    if (i < 0) {
      // The value may have collapsed separators ("SUSHIRO 1U" out of
      // "SUSHIRO-1U"); fall back to its first and last word.
      final words = v.split(RegExp(r'\s+'));
      if (words.length < 2) return;
      final first = raw.toLowerCase().indexOf(words.first.toLowerCase());
      final lastWord = words.last.toLowerCase();
      final lastAt = raw.toLowerCase().indexOf(lastWord, first);
      if (first < 0 || lastAt < 0) return;
      i = first;
      final end = lastAt + lastWord.length;
      final toks = _tokens.where((t) => t.end > i && t.start < end).toList();
      if (toks.isEmpty) return;
      _spans[mode] = TextSpanRange(toks.first.start, toks.last.end);
      return;
    }
    final toks = _tokens
        .where((t) => t.end > i && t.start < i + v.length)
        .toList();
    if (toks.isEmpty) return;
    _spans[mode] = TextSpanRange(toks.first.start, toks.last.end);
  }

  void _cancelVariant() {
    setState(() {
      _sampleCtrl.text = _bakSample;
      _shopFromCtrl.text = _bakShopFrom;
      _placeFromCtrl.text = _bakPlaceFrom;
      _paymentFromCtrl.text = _bakPayFrom;
      _amountFrom = _bakAmount;
      _currencyFrom = _bakCurrency;
      _structureLocked = _bakLocked;
      _draft = null;
      _restoreSelection();
    });
  }

  void _restoreSelection() {
    _spans
      ..clear()
      ..addAll(_bakSpans);
    _mode = _bakMode;
    _bakSpans = {};
  }

  void _saveVariant() {
    final d = _draft;
    if (d == null) return;
    final saved = StructureVariant(
      id: d.id,
      label: _variantLabelCtrl.text.trim().isEmpty
          ? '结构 ${_variants.length + 2}'
          : _variantLabelCtrl.text.trim(),
      sampleText: _sampleCtrl.text,
      shopFrom: _shopFromCtrl.text.trim(),
      placeFrom: _placeFromCtrl.text.trim(),
      paymentFrom: _paymentFromCtrl.text.trim(),
      amountFrom: _amountFrom,
      currencyFrom: _currencyFrom,
    );
    if (_variantExists(saved)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('这种结构（同样的取法）已经在清单里了，没有重复添加')));
      return;
    }
    setState(() {
      final idx = _variants.indexWhere((e) => e.id == saved.id);
      if (idx >= 0) {
        _variants[idx] = saved;
      } else {
        _variants = _dedupeVariants([..._variants, saved]);
      }
      _sampleCtrl.text = _bakSample;
      _shopFromCtrl.text = _bakShopFrom;
      _placeFromCtrl.text = _bakPlaceFrom;
      _paymentFromCtrl.text = _bakPayFrom;
      _amountFrom = _bakAmount;
      _currencyFrom = _bakCurrency;
      _structureLocked = _bakLocked;
      _draft = null;
      _restoreSelection();
    });
  }

  String _variantSummary(StructureVariant v) {
    final shop = _specLabel(v.shopFrom);
    final place = v.placeFrom.trim().isEmpty ? '无地点' : _specLabel(v.placeFrom);
    final pay = _specLabel(v.paymentFrom);
    return '店名 $shop · 地点 $place · 付款 $pay';
  }

  /// The listing under the structure card: this app's primary layout plus any
  /// extra ones, each editable / removable.
  Widget _structureList() {
    final drafting = _draft != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 20),
        Row(
          children: [
            Text('结构清单（${1 + _variants.length} 种）',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600)),
            const Spacer(),
            if (!drafting)
              TextButton(
                onPressed: () => _startVariant(),
                child: const Text('＋ 再加一种结构', style: TextStyle(fontSize: 11)),
              ),
            // A support aid: the rules of a template are hard to describe in
            // words, so the page can copy its exact state for a bug report.
            IconButton(
              tooltip: '复制模板数据',
              icon: const Icon(Icons.copy_all_outlined, size: 18),
              onPressed: _copyTemplateData,
            ),
          ],
        ),
        if (!drafting) ...[
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.looks_one, size: 16, color: Colors.teal),
            title: const Text('主结构（上面这份）', style: TextStyle(fontSize: 12)),
            subtitle: Text(
                '店名 ${_specLabel(_shopFromCtrl.text)} · 地点 '
                '${_placeFromCtrl.text.trim().isEmpty ? '无地点' : _specLabel(_placeFromCtrl.text)} · '
                '付款 ${_specLabel(_paymentFromCtrl.text)}',
                style: const TextStyle(fontSize: 10)),
          ),
          for (var i = 0; i < _variants.length; i++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.layers_outlined,
                  size: 16, color: Colors.teal),
              title: Text(_variants[i].label.isEmpty
                  ? '结构 ${i + 2}'
                  : _variants[i].label,
                  style: const TextStyle(fontSize: 12)),
              subtitle: Text(_variantSummary(_variants[i]),
                  style: const TextStyle(fontSize: 10)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    tooltip: '重新点选这种结构',
                    onPressed: () => _startVariant(_variants[i]),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 16),
                    tooltip: '删除这种结构',
                    onPressed: () => setState(() =>
                        _variants = [..._variants]..removeWhere(
                            (e) => e.id == _variants[i].id)),
                  ),
                ],
              ),
            ),
          const Text(
            '同一个 App 的通知排版不一样时（例如「付款成功」和「退款到账」），'
            '在这里多教一种；来通知时哪种的锚点对得上就用哪种。',
            style: TextStyle(fontSize: 10, color: Colors.grey, height: 1.4),
          ),
        ] else ...[
          const SizedBox(height: 6),
          TextField(
            controller: _variantLabelCtrl,
            decoration: const InputDecoration(
              labelText: '这种结构的名字（可留空）',
              hintText: '例如：退款到账',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '下面点原文选词：金额 / 货币 / 店名 / 地点 / 付款方式，选完点「保存这种结构」。',
            style: TextStyle(fontSize: 10, color: Colors.grey, height: 1.4),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: _saveVariant,
                icon: const Icon(Icons.check, size: 16),
                label: const Text('保存这种结构', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _cancelVariant,
                child: const Text('取消', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _paymentSection() {
    String label(String id) {
      for (final a in _allAccounts) {
        if (a.id == id) return '${a.category} · ${a.display}';
      }
      return '（账户已删除）';
    }

    final guess = _spanText(4, keepSeparators: true);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            dense: true,
            leading:
                const Icon(Icons.credit_card, size: 18, color: Colors.purple),
            title: Text('付款账户匹配（${_accounts.length}）',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            subtitle: guess.isEmpty
                ? null
                : Text('这次选中「$guess」', style: const TextStyle(fontSize: 10)),
            trailing: IconButton(
              icon: const Icon(Icons.add),
              tooltip: '新增匹配',
              onPressed: () => _addPayment(
                  prefill: _spanText(4, keepSeparators: true)),
            ),
          ),
          if (_accounts.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text('同一个 App 可能用不同卡；加一条「卡名 → 账户」即可。',
                  style: TextStyle(fontSize: 11, color: Colors.grey)),
            ),
          for (final a in _accounts)
            ListTile(
              dense: true,
              title: Text(a.trigger, style: const TextStyle(fontSize: 13)),
              subtitle: Text('→ ${label(a.accountId)}',
                  style: const TextStyle(fontSize: 11)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    tooltip: '编辑',
                    onPressed: () => _addPayment(editing: a),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    tooltip: '删除',
                    onPressed: () => setState(() => _accounts = [..._accounts]
                      ..removeWhere((e) => e.trigger == a.trigger)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
