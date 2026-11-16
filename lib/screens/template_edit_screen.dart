import 'package:flutter/material.dart';

import '../models/expense.dart';
import '../services/expense_parser.dart';
import '../services/location_service.dart';
import '../services/parse_template_store.dart';
import '../services/payment_accounts.dart';
import '../widgets/payment_account_dialog.dart';

/// Editor for one app's rules. Per app there are exactly two templates:
///
///   * **记账** — the app's *structure* is defined once by tapping a real
///     notification (shop / branch / card), so every notification written the
///     same way reuses it. Shop names, addresses, categories and accounts are
///     lists that keep growing.
///   * **忽略** — only two keyword lists (body / title). Nothing else.
class TemplateEditScreen extends StatefulWidget {
  const TemplateEditScreen({
    super.key,
    this.existing,
    this.apps,
    this.initialSample,
    this.initialPackage,
  });

  final ParseTemplate? existing;
  final List<Map<String, String>>? apps;
  final String? initialSample;
  final String? initialPackage;

  @override
  State<TemplateEditScreen> createState() => _TemplateEditScreenState();
}

class _TemplateEditScreenState extends State<TemplateEditScreen> {
  late final TextEditingController _sampleCtrl;
  late final TextEditingController _subCtrl;
  late final TextEditingController _ignoreBodyCtrl;
  late final TextEditingController _ignoreTitleCtrl;
  late final TextEditingController _shopFromCtrl;
  late final TextEditingController _placeFromCtrl;
  late final TextEditingController _paymentFromCtrl;

  String _pkg = '';
  bool _ignore = false;
  String _category = '';
  String _currency = 'RM';
  List<ShopEntry> _shops = [];
  List<PaymentRule> _accounts = [];
  List<PaymentAccount> _allAccounts = [];

  /// Which field the next tap annotates: 2 = shop, 3 = branch, 4 = card.
  int _mode = 2;
  final Map<int, TextSpanRange> _spans = {};

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _sampleCtrl =
        TextEditingController(text: e?.sampleText ?? widget.initialSample ?? '');
    _subCtrl = TextEditingController(text: e?.subCategory ?? '');
    _ignoreBodyCtrl = TextEditingController(
        text: (e?.ignoreBodyKeywords ?? const []).join(', '));
    _ignoreTitleCtrl = TextEditingController(
        text: (e?.ignoreTitleKeywords ?? const []).join(', '));
    _shopFromCtrl = TextEditingController(
        text: e?.shopFrom ?? 'amountBefore');
    _placeFromCtrl = TextEditingController(text: e?.placeFrom ?? 'dash');
    _paymentFromCtrl =
        TextEditingController(text: e?.paymentFrom ?? 'after:with');
    _pkg = e?.package ?? widget.initialPackage ?? '';
    _ignore = e?.ignore ?? false;
    _category = _ignore ? '' : (e?.category ?? '');
    _currency = (e?.currency.isNotEmpty ?? false) ? e!.currency : 'RM';
    _shops = List.of(e?.shops ?? const <ShopEntry>[]);
    _accounts = List.of(e?.paymentRules ?? const <PaymentRule>[]);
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
      _subCtrl,
      _ignoreBodyCtrl,
      _ignoreTitleCtrl,
      _shopFromCtrl,
      _placeFromCtrl,
      _paymentFromCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> _splitCsv(String raw) => raw
      .split(RegExp(r'[,，]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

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

  /// The word right before [start] — "with", "to", "paid" ... That word is what
  /// makes a structure reusable: it is the anchor another notification of the
  /// same app will also carry.
  String? _wordBefore(int start) {
    final head = _sampleCtrl.text.substring(0, start);
    final m = RegExp(r'[A-Za-z][A-Za-z ]{0,14}?\s*[:=]?\s*$').firstMatch(head);
    final w = (m?.group(0) ?? '').trim();
    if (w.isEmpty) return null;
    if (double.tryParse(w) != null) return null;
    return w;
  }

  /// Turns the tapped fragments into a per-app structure. Tapping is the only
  /// input: the code reads the surroundings of what was tapped.
  void _recomputeAnchors() {
    final sample = _sampleCtrl.text;
    final shop = _spans[2];
    final place = _spans[3];
    final pay = _spans[4];

    if (shop != null) {
      final w = _wordBefore(shop.start);
      _shopFromCtrl.text = (w != null && w.length <= 20) ? 'after:$w' : 'amountBefore';
    }
    if (place != null) {
      final between = shop != null && shop.end <= place.start
          ? sample.substring(shop.end, place.start)
          : sample.substring(0, place.start);
      if (between.contains('-') || between.contains('–')) {
        _placeFromCtrl.text = 'dash';
      } else {
        final w = _wordBefore(place.start);
        _placeFromCtrl.text = (w != null && w.length <= 20 && w != 'dash')
            ? 'after:$w'
            : 'dash';
      }
    }
    if (pay != null) {
      final w = _wordBefore(pay.start);
      if (w != null && w.length <= 20) _paymentFromCtrl.text = 'after:$w';
    }
    setState(() {});
  }

  void _onTapToken(TemplateToken t) {
    if (_ignore) {
      _toggleKeyword(_ignoreBodyCtrl, t.text);
      return;
    }
    if (_mode < 2) return; // amount / currency are detected automatically
    setState(() {
      final cur = _spans[_mode];
      if (cur != null && cur.containsToken(t)) {
        _spans.remove(_mode);
      } else {
        _spans[_mode] = TextSpanRange(t.start, t.end);
      }
    });
    _recomputeAnchors();
  }

  ParsedExpense? _preview() => ExpenseParser.parseStructured(
        '',
        _sampleCtrl.text,
        shopFrom: _shopFromCtrl.text.trim(),
        placeFrom: _placeFromCtrl.text.trim(),
        paymentFrom: _paymentFromCtrl.text.trim(),
      );

  Future<void> _addShop({String prefill = ''}) async {
    final guess = _preview();
    // The branch the structure just extracted is the best hint for the search:
    // "SUSHIRO" + "1U" finds the real shop name far better than either alone.
    final query0 = [prefill, guess?.address ?? '', guess?.shop == prefill ? '' : '']
        .where((e) => e.trim().isNotEmpty)
        .join(' ')
        .trim();

    final result = await showDialog<ShopEntry>(
      context: context,
      builder: (ctx) {
        final match = TextEditingController(text: prefill);
        final name = TextEditingController();
        final address = TextEditingController();
        final sub = TextEditingController();
        final search = TextEditingController(text: query0);
        var found = <PlaceCandidate>[];
        var stats = '';
        var busy = false;
        var cat = '';
        double? lat;
        double? lng;

        Future<void> runSearch(StateSetter setLocal) async {
          final q = search.text.trim();
          if (q.isEmpty) return;
          setLocal(() {
            busy = true;
            found = [];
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
          setLocal(() => busy = false);
        }

        return StatefulBuilder(
          builder: (ctx2, setLocal) => AlertDialog(
            title: const Text('这个店名记成什么'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: match,
                      decoration: const InputDecoration(
                        labelText: '通知里的写法（匹配用）',
                        hintText: 'SUSHIRO',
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
                              labelText: '按店名 + 地点搜真实店名',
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
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final p in found)
                              ListTile(
                                dense: true,
                                leading: const Icon(Icons.place,
                                    size: 18, color: Colors.teal),
                                title: Text(p.name,
                                    style: const TextStyle(fontSize: 13)),
                                subtitle: Text(
                                  [
                                    if (p.address.isNotEmpty) p.address,
                                    if (p.distanceKm != null)
                                      '${p.distanceKm!.toStringAsFixed(1)} km',
                                  ].join(' · '),
                                  style: const TextStyle(fontSize: 10),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () => setLocal(() {
                                  name.text = p.name;
                                  address.text = p.address.isNotEmpty
                                      ? p.address
                                      : p.name;
                                  lat = p.lat;
                                  lng = p.lng;
                                }),
                              ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: name,
                      decoration: const InputDecoration(
                        labelText: '记录里的店名',
                        hintText: 'Sushiro 1 Utama',
                        helperText: '留空就用上面的写法',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: address,
                      decoration: const InputDecoration(
                        labelText: '地址（可留空，之后点搜索补上）',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: cat.isEmpty ? null : cat,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: '分类',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        for (final c in ExpenseCategory.all)
                          DropdownMenuItem(value: c, child: Text(c)),
                      ],
                      onChanged: (v) => setLocal(() => cat = v ?? ''),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: sub,
                      decoration: const InputDecoration(
                        labelText: '子分类（可选）',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(
                onPressed: () => Navigator.pop(
                  ctx,
                  ShopEntry(
                    match: match.text.trim(),
                    name: name.text.trim(),
                    address: address.text.trim(),
                    category: cat,
                    subCategory: sub.text.trim(),
                    lat: lat,
                    lng: lng,
                  ),
                ),
                child: const Text('保存'),
              ),
            ],
          ),
        );
      },
    );
    if (result == null || result.match.isEmpty) return;
    setState(() {
      _shops = [
        ..._shops
            .where((s) => s.match.toLowerCase() != result.match.toLowerCase()),
        result,
      ];
    });
  }

  Future<void> _addPayment({String prefill = ''}) async {
    if (_allAccounts.isEmpty) {
      await _addAccount();
      if (!mounted || _allAccounts.isEmpty) return;
    }
    final result = await showDialog<PaymentRule>(
      context: context,
      builder: (ctx) {
        final trigger = TextEditingController(
            text: prefill.isEmpty ? (_preview()?.paymentMethod ?? '') : prefill);
        var accountId = _allAccounts.first.id;
        return StatefulBuilder(
          builder: (ctx2, setLocal) => AlertDialog(
            title: const Text('这句付款信息记到哪个账户'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: trigger,
                  decoration: const InputDecoration(
                    labelText: '通知里的写法（匹配用）',
                    hintText: 'Maybank Visa 2 Gold Card ••2607',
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
                  ],
                  onChanged: (v) => setLocal(() => accountId = v ?? ''),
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
                child: const Text('保存'),
              ),
            ],
          ),
        );
      },
    );
    if (result == null || result.trigger.isEmpty) return;
    setState(() {
      _accounts = [
        ..._accounts.where(
            (a) => a.trigger.toLowerCase() != result.trigger.toLowerCase()),
        result,
      ];
    });
  }

  Future<void> _addAccount() async {
    final draft = await showPaymentAccountDialog(context);
    if (draft == null) return;
    final acct = await savePaymentAccount(draft);
    if (!mounted) return;
    setState(() => _allAccounts = [..._allAccounts, acct]);
  }

  void _save() {
    if (_pkg.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先选一个 App')));
      return;
    }
    Navigator.of(context).pop(
      ParseTemplate(
        id: widget.existing?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        label: _pkg,
        package: _pkg,
        sampleText: _sampleCtrl.text,
        category: _ignore ? '' : _category,
        subCategory: _ignore ? '' : _subCtrl.text.trim(),
        currency: _currency,
        ignore: _ignore,
        generic: !_ignore,
        shops: _ignore ? const [] : _shops,
        paymentRules: _ignore ? const [] : _accounts,
        shopFrom: _shopFromCtrl.text.trim(),
        placeFrom: _placeFromCtrl.text.trim(),
        paymentFrom: _paymentFromCtrl.text.trim(),
        ignoreBodyKeywords: _splitCsv(_ignoreBodyCtrl.text),
        ignoreTitleKeywords: _splitCsv(_ignoreTitleCtrl.text),
      ),
    );
  }

  // ---- UI -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final apps = widget.apps ?? const <Map<String, String>>[];
    final tokens = ParseTemplateStore.tokenize(_sampleCtrl.text);
    return Scaffold(
      appBar: AppBar(title: Text(_ignore ? '忽略模板' : '记账模板')),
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
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment<bool>(
                  value: false,
                  icon: Icon(Icons.playlist_add_check),
                  label: Text('记账')),
              ButtonSegment<bool>(
                  value: true, icon: Icon(Icons.block), label: Text('忽略')),
            ],
            selected: {_ignore},
            onSelectionChanged: (v) => setState(() => _ignore = v.first),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _sampleCtrl,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: '示例通知原文',
              hintText: '把收到的那条通知整段粘贴进来',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
            onChanged: (_) {
              _spans.clear();
              setState(() {});
            },
          ),
          if (!_ignore) ...[
            const SizedBox(height: 10),
            _modeChips(),
          ],
          const SizedBox(height: 8),
          _tokenCanvas(tokens),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _ignore
                  ? '点一下词就加入「正文关键词」，再点一次移除。'
                  : '先选下面一个字段，再点原文里属于它的那段词；地点/付款会自动取它前面的关键词。',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ),
          const SizedBox(height: 16),
          if (_ignore) ...[
            _keywordSection('正文关键词', _ignoreBodyCtrl,
                hint: 'promo, cashback, OTP'),
            const SizedBox(height: 16),
            _keywordSection('标题关键词', _ignoreTitleCtrl,
                hint: 'Promotion', titleOnly: true),
          ] else ...[
            _structureCard(),
            const SizedBox(height: 12),
            _shopSection(),
            const SizedBox(height: 12),
            _paymentSection(),
            const SizedBox(height: 16),
            TextField(
              controller: _subCtrl,
              decoration: const InputDecoration(
                labelText: '默认子分类（可选）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _category.isEmpty ? null : _category,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '默认分类（没匹配到店名时用）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: [
                for (final c in ExpenseCategory.all)
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => _category = v ?? ''),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _currency,
              decoration: const InputDecoration(
                labelText: '默认货币',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: Currencies.options.keys
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (v) => setState(() => _currency = v ?? 'RM'),
            ),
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

  Widget _modeChips() {
    Widget chip(int mode, String label, Color color, IconData icon) {
      final on = _mode == mode;
      final span = _spans[mode];
      final picked = span?.slice(_sampleCtrl.text) ?? '';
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
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        chip(2, '店名', Colors.orange, Icons.storefront),
        chip(3, '地点', Colors.teal, Icons.place),
        chip(4, '付款方式', Colors.purple, Icons.credit_card),
      ],
    );
  }

  Widget _tokenCanvas(List<TemplateToken> tokens) {
    if (tokens.isEmpty) {
      return const Text('粘贴一条通知后，这里会显示可点的词。',
          style: TextStyle(fontSize: 11, color: Colors.grey));
    }
    Color colorOf(TemplateToken t) {
      if (_ignore) return Colors.teal;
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
              children: const [
                Icon(Icons.auto_awesome, size: 16, color: Colors.teal),
                SizedBox(width: 6),
                Text('这个 App 的解析结构',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              '金额和货币自动识别（货币 + 数字）。下面三行说明其余字段怎么取，'
              '点原文的词会自动填好，也可以手改。',
              style: TextStyle(fontSize: 11, height: 1.4),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _shopFromCtrl,
              decoration: InputDecoration(
                labelText: '店名从哪取',
                helperText: 'amountBefore = 金额前面那段；after:to = 「to」后面',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.undo, size: 16),
                  tooltip: '恢复默认',
                  onPressed: () => setState(
                      () => _shopFromCtrl.text = 'amountBefore'),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _placeFromCtrl,
              decoration: InputDecoration(
                labelText: '地点从哪取',
                helperText: 'dash = 店名里「-」后面；after:at = 「at」后面；留空=没有地点',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.undo, size: 16),
                  tooltip: '恢复默认',
                  onPressed: () => setState(() => _placeFromCtrl.text = 'dash'),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _paymentFromCtrl,
              decoration: InputDecoration(
                labelText: '付款方式从哪取',
                helperText: 'after:with = 「with」后面；after:using = 「using」后面',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.undo, size: 16),
                  tooltip: '恢复默认',
                  onPressed: () =>
                      setState(() => _paymentFromCtrl.text = 'after:with'),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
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
                  const Text('用这条通知试解析：',
                      style: TextStyle(fontSize: 11, color: Colors.grey)),
                  const SizedBox(height: 4),
                  Text(
                    rows.isEmpty ? '解析不出金额，检查一下示例文本。' : rows.join('\n'),
                    style: const TextStyle(fontSize: 12, height: 1.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shopSection() {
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
            trailing: IconButton(
              icon: const Icon(Icons.add),
              tooltip: '新增店名',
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
                  if (s.address.isNotEmpty) s.address,
                  if (s.category.isNotEmpty) s.category,
                  if (s.subCategory.isNotEmpty) s.subCategory,
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => setState(() => _shops = [..._shops]
                  ..removeWhere((e) => e.match == s.match)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _paymentSection() {
    String label(String id) {
      for (final a in _allAccounts) {
        if (a.id == id) return '${a.category} · ${a.display}';
      }
      return '（账户已删除）';
    }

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
            trailing: IconButton(
              icon: const Icon(Icons.add),
              tooltip: '新增匹配',
              onPressed: () => _addPayment(),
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
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => setState(() => _accounts = [..._accounts]
                  ..removeWhere((e) => e.trigger == a.trigger)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _keywordSection(String title, TextEditingController ctrl,
      {String hint = '', bool titleOnly = false}) {
    final words = _splitCsv(ctrl.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(
          titleOnly ? '只看标题；命中就整条丢掉。' : '正文或标题里出现就整条丢掉，不进账本。',
          style: const TextStyle(fontSize: 11, color: Colors.grey),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final w in words)
              InputChip(
                label: Text(w),
                onDeleted: () => _toggleKeyword(ctrl, w),
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 14),
              label: const Text('手动加'),
              onPressed: () async {
                final c = TextEditingController();
                final v = await showDialog<String>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('新增关键词'),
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
                if (v != null && v.isNotEmpty) _toggleKeyword(ctrl, v);
              },
            ),
          ],
        ),
        if (words.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('还没有关键词，点上面的原文词即可加入。',
                style: TextStyle(fontSize: 11, color: Colors.grey)),
          ),
      ],
    );
  }
}
