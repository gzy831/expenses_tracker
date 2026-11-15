import 'package:flutter/material.dart';

import '../models/expense.dart';
import '../services/catalog_store.dart';
import '../services/location_service.dart';
import '../services/parse_template_store.dart';
import '../services/payment_accounts.dart';
import '../services/shop_rules.dart';
import '../widgets/payment_account_dialog.dart';

/// Which field the next tap on the sample text assigns.
enum AnnotateMode { amount, currency, shop, place, payment }

/// Annotation-first template editor.
///
/// Paste one real notification, tap the words that matter, and the rule is
/// derived from that selection — no regex typing required:
///   * 金额 / 币种 — patterns are generated as before.
///   * 店名 — tap the shop words, then choose one of three usages.
///   * 地点 — tap the branch keyword ("1U"); capture searches "<shop> <keyword>".
///   * 付款方式 — tap the words that identify the card, then pick an account.
class TemplateEditScreen extends StatefulWidget {
  final ParseTemplate? existing;
  final List<Map<String, String>> apps;
  final String? initialSample;
  final String? initialPackage;

  const TemplateEditScreen({
    super.key,
    this.existing,
    required this.apps,
    this.initialSample,
    this.initialPackage,
  });

  @override
  State<TemplateEditScreen> createState() => _TemplateEditScreenState();
}

class _TemplateEditScreenState extends State<TemplateEditScreen> {
  late final TextEditingController _sampleCtrl;
  late final TextEditingController _amountCtrl;
  late final TextEditingController _subCtrl;
  late final TextEditingController _placeCtrl;
  late final TextEditingController _shopTriggerCtrl;
  late final TextEditingController _shopValueCtrl;
  late final TextEditingController _placeTriggerCtrl;
  late final TextEditingController _placeQueryCtrl;
  late final TextEditingController _payTriggerCtrl;
  late final TextEditingController _ignoreBodyCtrl;
  late final TextEditingController _ignoreTitleCtrl;

  String _pkg = '';
  String _category = '';
  String _currencyIso = 'RM';
  AnnotateMode _mode = AnnotateMode.amount;

  TextSpanRange? _amountSpan;
  TextSpanRange? _currencySpan;
  TextSpanRange? _shopSpan;
  TextSpanRange? _placeSpan;
  TextSpanRange? _paymentSpan;

  bool _manualAmount = false;
  bool _ignore = false;
  double? _placeLat;
  double? _placeLng;

  ShopRuleMode _shopMode = ShopRuleMode.self;
  bool _shopAfter = true;
  List<String> _stopWords = const ['with', 'on', 'using', 'via', 'from', 'for'];

  String _payAccountId = '';
  List<PaymentAccount> _accounts = [];
  Map<String, List<String>> _subMap = {};

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _sampleCtrl = TextEditingController(
        text: e?.sampleText ?? widget.initialSample ?? '');
    _amountCtrl = TextEditingController(text: e?.amountPattern ?? '');
    _subCtrl = TextEditingController(text: e?.subCategory ?? '');
    _placeCtrl = TextEditingController(text: e?.placeAddress ?? '');
    _ignore = e?.ignore ?? false;

    final shop =
        (e?.shopRules.isNotEmpty ?? false) ? e!.shopRules.first : null;
    _shopMode = shop?.mode ?? ShopRuleMode.self;
    _shopAfter = shop?.after ?? true;
    _shopTriggerCtrl =
        TextEditingController(text: shop?.triggers.join(', ') ?? '');
    _shopValueCtrl = TextEditingController(text: shop?.value ?? '');
    if (shop?.stopWords.isNotEmpty ?? false) {
      _stopWords = List.of(shop!.stopWords);
    }

    final place =
        (e?.placeRules.isNotEmpty ?? false) ? e!.placeRules.first : null;
    _placeTriggerCtrl =
        TextEditingController(text: place?.triggers.join(', ') ?? '');
    _placeQueryCtrl = TextEditingController(text: e?.placeQuery ?? '');

    final pay =
        (e?.paymentRules.isNotEmpty ?? false) ? e!.paymentRules.first : null;
    _payTriggerCtrl = TextEditingController(text: pay?.trigger ?? '');
    _payAccountId = pay?.accountId ?? '';

    _ignoreBodyCtrl = TextEditingController(
        text: (e?.ignoreBodyKeywords ?? const []).join(', '));
    _ignoreTitleCtrl = TextEditingController(
        text: (e?.ignoreTitleKeywords ?? const []).join(', '));

    _placeLat = e?.placeLat;
    _placeLng = e?.placeLng;
    _pkg = e?.package ?? widget.initialPackage ?? '';
    _category = ExpenseCategory.safe(e?.category ?? '其他');
    if (e != null && e.category.trim().isEmpty) _category = '';
    _currencyIso = (e?.currency.isNotEmpty ?? false) ? e!.currency : 'RM';
    _amountSpan = e?.amountSpan;
    _currencySpan = e?.currencySpan;
    _manualAmount = (e?.amountPattern.trim().isNotEmpty ?? false) &&
        (e?.amountSpan == null);
    _loadCatalogs();
  }

  Future<void> _loadCatalogs() async {
    final subs = await CatalogStore.getSubCategories();
    final accounts = await PaymentAccountStore.getAll();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _subMap = subs;
    });
  }

  @override
  void dispose() {
    for (final c in [
      _sampleCtrl,
      _amountCtrl,
      _subCtrl,
      _placeCtrl,
      _shopTriggerCtrl,
      _shopValueCtrl,
      _placeTriggerCtrl,
      _placeQueryCtrl,
      _payTriggerCtrl,
      _ignoreBodyCtrl,
      _ignoreTitleCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---- Annotation plumbing ------------------------------------------------

  TextSpanRange? _spanFor(AnnotateMode m) {
    switch (m) {
      case AnnotateMode.amount:
        return _amountSpan;
      case AnnotateMode.currency:
        return _currencySpan;
      case AnnotateMode.shop:
        return _shopSpan;
      case AnnotateMode.place:
        return _placeSpan;
      case AnnotateMode.payment:
        return _paymentSpan;
    }
  }

  void _setSpan(AnnotateMode m, TextSpanRange? r) {
    setState(() {
      switch (m) {
        case AnnotateMode.amount:
          _amountSpan = r;
        case AnnotateMode.currency:
          _currencySpan = r;
        case AnnotateMode.shop:
          _shopSpan = r;
          _shopTriggerCtrl.text = r?.slice(_sampleCtrl.text).trim() ?? '';
        case AnnotateMode.place:
          _placeSpan = r;
          _placeTriggerCtrl.text = r?.slice(_sampleCtrl.text).trim() ?? '';
        case AnnotateMode.payment:
          _paymentSpan = r;
          _payTriggerCtrl.text = r?.slice(_sampleCtrl.text).trim() ?? '';
      }
    });
    _regenerate();
  }

  void _tapToken(TemplateToken t) {
    final cur = _spanFor(_mode);
    if (cur != null && cur.containsToken(t)) {
      _setSpan(_mode, null);
    } else if (cur != null) {
      _setSpan(_mode, cur.union(t));
    } else {
      _setSpan(_mode, TextSpanRange(t.start, t.end));
    }
  }

  void _regenerate() {
    final g = ParseTemplateStore.generate(_buildTemplate(id: 'tmp'));
    if (!_manualAmount) {
      setState(() => _amountCtrl.text = g.amountPattern);
    }
  }

  static List<String> _splitCsv(String raw) => raw
      .split(RegExp(r'[,，]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  String _appLabel() {
    if (_pkg.isEmpty) return '通用模板';
    for (final a in widget.apps) {
      if (a['package'] == _pkg) return a['label'] ?? _pkg;
    }
    return _pkg;
  }

  List<ShopRule> _shopRule() {
    final triggers = _splitCsv(_shopTriggerCtrl.text);
    if (triggers.isEmpty) return const [];
    return [
      ShopRule(
        mode: _shopMode,
        triggers: triggers,
        value: _shopValueCtrl.text.trim(),
        stopWords:
            _shopMode == ShopRuleMode.anchor ? _stopWords : const <String>[],
        after: _shopAfter,
      ),
    ];
  }

  /// Branch keyword ("1U"); at capture time it becomes "<shop> <keyword>"
  /// and is resolved to a real place.
  List<ShopRule> _placeRule() {
    final triggers = _splitCsv(_placeTriggerCtrl.text);
    if (triggers.isEmpty) return const [];
    return [
      ShopRule(
        mode: ShopRuleMode.self,
        triggers: triggers,
        stopWords: const [],
      ),
    ];
  }

  List<PaymentRule> _paymentRule() {
    final trigger = _payTriggerCtrl.text.trim();
    if (trigger.isEmpty || _payAccountId.isEmpty) return const [];
    return [PaymentRule(trigger: trigger, accountId: _payAccountId)];
  }

  ParseTemplate _buildTemplate({required String id}) {
    final hasKeyword = _splitCsv(_placeTriggerCtrl.text).isNotEmpty;
    return ParseTemplate(
      id: id,
      label: _appLabel(),
      package: _pkg,
      sampleText: _sampleCtrl.text,
      amountSpan: _amountSpan,
      currencySpan: _currencySpan,
      amountPattern: _amountCtrl.text.trim(),
      paymentMethod: '',
      category: _category,
      subCategory: _subCtrl.text.trim(),
      currency: _currencyIso,
      ignore: _ignore,
      shopRules: _shopRule(),
      placeRules: _placeRule(),
      placeQuery: hasKeyword ? '' : _placeQueryCtrl.text.trim(),
      paymentRules: _paymentRule(),
      ignoreBodyKeywords: _splitCsv(_ignoreBodyCtrl.text),
      ignoreTitleKeywords: _splitCsv(_ignoreTitleCtrl.text),
      placeAddress: _placeCtrl.text.trim(),
      placeLat: _placeLat,
      placeLng: _placeLng,
    );
  }

  void _save() {
    final hasIgnore = _splitCsv(_ignoreBodyCtrl.text).isNotEmpty ||
        _splitCsv(_ignoreTitleCtrl.text).isNotEmpty;
    if (!_ignore && !hasIgnore && _amountCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先在示例文本里点一下金额')));
      return;
    }
    final typedSub = _subCtrl.text.trim();
    if (typedSub.isNotEmpty && _category.isNotEmpty) {
      CatalogStore.addSubCategory(_category, typedSub);
    }
    Navigator.of(context).pop(_buildTemplate(
        id: widget.existing?.id ??
            DateTime.now().microsecondsSinceEpoch.toString()));
  }

  Future<void> _addSubCategory(String category) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('为「$category」新增子分类'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '子分类名称'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('添加')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await CatalogStore.addSubCategory(category, name);
    final subs = await CatalogStore.getSubCategories();
    if (!mounted) return;
    setState(() {
      _subMap = subs;
      _subCtrl.text = name;
    });
  }

  Future<void> _addAccount() async {
    final draft = await showPaymentAccountDialog(context);
    if (draft == null) return;
    final acct = await savePaymentAccount(draft);
    if (!mounted) return;
    setState(() {
      _accounts = [..._accounts, acct];
      _payAccountId = acct.id;
    });
  }

  /// Search right now so the saved address is a real one, not the keyword.
  Future<void> _searchPlaceNow() async {
    final q = _placeQueryCtrl.text.trim().isNotEmpty
        ? _placeQueryCtrl.text.trim()
        : '${_shopTriggerCtrl.text.trim()} ${_placeTriggerCtrl.text.trim()}'
            .trim();
    if (q.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('先填一个搜索词，例如 Sushiro 1 Utama')));
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('正在搜索…')));
    final located = await LocationService.currentWithAddress();
    final res = await LocationService.searchPlaces(q,
        lat: located.lat, lng: located.lng, limit: 5);
    if (!mounted) return;
    if (res.places.isEmpty) {
      messenger.showSnackBar(
          SnackBar(content: Text(res.error.isEmpty ? '没有找到结果' : res.error)));
      return;
    }
    final chosen = await showModalBottomSheet<PlaceCandidate>(
      context: context,
      builder: (ctx) => ListView(
        children: [
          for (final p in res.places)
            ListTile(
              leading: const Icon(Icons.place),
              title: Text(p.name),
              subtitle: Text(p.address.isEmpty ? '（无地址）' : p.address),
              trailing: p.distanceLabel.isEmpty
                  ? null
                  : Text(p.distanceLabel,
                      style: const TextStyle(fontSize: 12, color: Colors.grey)),
              onTap: () => Navigator.pop(ctx, p),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(res.stats,
                style: const TextStyle(fontSize: 11, color: Colors.grey)),
          ),
        ],
      ),
    );
    if (chosen == null) return;
    setState(() {
      _placeCtrl.text = chosen.address.isNotEmpty ? chosen.address : chosen.name;
      _placeLat = chosen.lat;
      _placeLng = chosen.lng;
    });
  }

  // ---- UI -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final tokens = ParseTemplateStore.tokenize(_sampleCtrl.text);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? '新增解析模板' : '编辑解析模板'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _pkg,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '哪个 App 的通知',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              const DropdownMenuItem(
                  value: '', child: Text('通用（任意已抓取的 App）')),
              if (_pkg.isNotEmpty &&
                  !widget.apps.any((a) => a['package'] == _pkg))
                DropdownMenuItem(
                  value: _pkg,
                  child: Text(_pkg,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              for (final a in widget.apps)
                DropdownMenuItem(
                  value: a['package'],
                  child: Text(
                    '${a['label']}（${a['package']}）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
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
              setState(() {
                _amountSpan = null;
                _currencySpan = null;
                _shopSpan = null;
                _placeSpan = null;
                _paymentSpan = null;
              });
              _regenerate();
            },
          ),
          const SizedBox(height: 16),
          _modeSelector(),
          const SizedBox(height: 8),
          _tokenCanvas(tokens),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              '点一下选一个词；再点另一个词会把中间整段一起选上，不用管空格。',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ),
          const SizedBox(height: 16),
          if (_shopTriggerCtrl.text.trim().isNotEmpty ||
              _mode == AnnotateMode.shop)
            _shopCard(),
          if (_placeTriggerCtrl.text.trim().isNotEmpty ||
              _mode == AnnotateMode.place ||
              _placeQueryCtrl.text.trim().isNotEmpty)
            _placeCard(),
          if (_payTriggerCtrl.text.trim().isNotEmpty ||
              _mode == AnnotateMode.payment)
            _paymentCard(),
          const SizedBox(height: 8),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('更多设置（分类 / 地点 / 币种 / 正则）',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            children: [
              TextField(
                controller: _amountCtrl,
                decoration: const InputDecoration(
                  labelText: '金额正则（一般不用改）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => _manualAmount = true,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _category,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: '固定分类（可选）',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                            value: '', child: Text('不指定（按店名自动归类）')),
                        for (final c in ExpenseCategory.all)
                          DropdownMenuItem(value: c, child: Text(c)),
                      ],
                      onChanged: (v) => setState(() => _category = v ?? ''),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 100,
                    child: DropdownButtonFormField<String>(
                      initialValue: _currencyIso,
                      decoration: const InputDecoration(
                        labelText: '币种',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: Currencies.options.keys
                          .map((c) =>
                              DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (v) =>
                          setState(() => _currencyIso = v ?? 'RM'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _subCtrl,
                decoration: const InputDecoration(
                  labelText: '固定子分类（可选）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final s in (_subMap[_category] ?? const <String>[]))
                    ActionChip(
                      label: Text(s),
                      onPressed: () => setState(() => _subCtrl.text = s),
                    ),
                  if (_category.isNotEmpty)
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 14),
                      label: const Text('新增子分类'),
                      onPressed: () => _addSubCategory(_category),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _placeCtrl,
                decoration: const InputDecoration(
                  labelText: '固定地点（可选，抓到就用这个）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.search, size: 16),
                    label: const Text('搜索并选地点'),
                    onPressed: _searchPlaceNow,
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.my_location, size: 16),
                    label: const Text('用我当前地址'),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final r = await LocationService.currentWithAddress();
                      if (!mounted) return;
                      if (r.address.isEmpty) {
                        messenger.showSnackBar(const SnackBar(
                            content: Text('取地址失败，请手动填写')));
                        return;
                      }
                      setState(() {
                        _placeCtrl.text = r.address;
                        _placeLat = r.lat;
                        _placeLng = r.lng;
                      });
                    },
                  ),
                ],
              ),
            ],
          ),
          if (_ignore)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('忽略规则',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  const Text('正文或标题里出现这些词，这条通知直接丢掉不记账。',
                      style: TextStyle(fontSize: 11, color: Colors.grey)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _ignoreBodyCtrl,
                    decoration: const InputDecoration(
                      labelText: '正文关键词（逗号分隔）',
                      hintText: 'OTP, verification, cashback',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _ignoreTitleCtrl,
                    decoration: const InputDecoration(
                      labelText: '标题关键词（逗号分隔）',
                      hintText: 'Promotion',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: const Text('保存规则'),
            style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14)),
          ),
          const SizedBox(height: 8),
          const Text(
            '金额、币种、店名、地点、付款方式都可以直接在原文里点选，不用写正则。',
            style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _modeSelector() {
    Widget chip(AnnotateMode m, String label, Color color) {
      return ChoiceChip(
        label: Text(label),
        selected: _mode == m,
        selectedColor: color.withValues(alpha: 0.25),
        onSelected: (_) => setState(() => _mode = m),
      );
    }

    return Wrap(
      spacing: 8,
      children: [
        chip(AnnotateMode.amount, '点金额', Colors.green),
        chip(AnnotateMode.currency, '点币种', Colors.blue),
        chip(AnnotateMode.shop, '点店名', Colors.orange),
        chip(AnnotateMode.place, '点地点', Colors.teal),
        chip(AnnotateMode.payment, '点付款方式', Colors.purple),
      ],
    );
  }

  Widget _tokenCanvas(List<TemplateToken> tokens) {
    if (tokens.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Text('先在上面粘贴一条示例通知',
            style: TextStyle(color: Colors.grey, fontSize: 12)),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Wrap(
        spacing: 2,
        runSpacing: 2,
        children: tokens.map((t) {
          Color? bg;
          Color fg = Colors.black87;
          if (_amountSpan?.containsToken(t) ?? false) {
            bg = Colors.green.withValues(alpha: 0.2);
            fg = Colors.green.shade800;
          } else if (_currencySpan?.containsToken(t) ?? false) {
            bg = Colors.blue.withValues(alpha: 0.2);
            fg = Colors.blue.shade800;
          } else if (_shopSpan?.containsToken(t) ?? false) {
            bg = Colors.orange.withValues(alpha: 0.25);
            fg = Colors.orange.shade900;
          } else if (_placeSpan?.containsToken(t) ?? false) {
            bg = Colors.teal.withValues(alpha: 0.22);
            fg = Colors.teal.shade800;
          } else if (_paymentSpan?.containsToken(t) ?? false) {
            bg = Colors.purple.withValues(alpha: 0.22);
            fg = Colors.purple.shade800;
          }
          return InkWell(
            onTap: () => _tapToken(t),
            borderRadius: BorderRadius.circular(4),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(t.text, style: TextStyle(fontSize: 13, color: fg)),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// What to do with the tapped shop words.
  Widget _shopCard() {
    final picked = _shopTriggerCtrl.text.trim();
    return Card(
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.storefront, size: 18, color: Colors.orange),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    picked.isEmpty ? '店名：还没点选' : '店名：选中「$picked」',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text('要怎么用这几个字：',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: const Text('就用它当店名'),
                  selected: _shopMode == ShopRuleMode.self,
                  onSelected: (_) =>
                      setState(() => _shopMode = ShopRuleMode.self),
                ),
                ChoiceChip(
                  label: const Text('固定写成别的名字'),
                  selected: _shopMode == ShopRuleMode.literal,
                  onSelected: (_) =>
                      setState(() => _shopMode = ShopRuleMode.literal),
                ),
                ChoiceChip(
                  label: const Text('取它前后的一段'),
                  selected: _shopMode == ShopRuleMode.anchor,
                  onSelected: (_) =>
                      setState(() => _shopMode = ShopRuleMode.anchor),
                ),
              ],
            ),
            if (_shopMode == ShopRuleMode.literal) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _shopValueCtrl,
                decoration: const InputDecoration(
                  labelText: '命中后写成',
                  hintText: 'trip 旅行社',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
            if (_shopMode == ShopRuleMode.anchor) ...[
              const SizedBox(height: 10),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('往后取')),
                  ButtonSegment(value: false, label: Text('往前取')),
                ],
                selected: {_shopAfter},
                onSelectionChanged: (v) =>
                    setState(() => _shopAfter = v.first),
              ),
              const SizedBox(height: 10),
              const Text('遇到这些词就停：',
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final w in const [
                    'with',
                    'on',
                    'using',
                    'via',
                    'from',
                    'for',
                    '-'
                  ])
                    FilterChip(
                      label: Text(w),
                      selected: _stopWords.contains(w),
                      onSelected: (on) => setState(() {
                        _stopWords = on
                            ? [..._stopWords, w]
                            : _stopWords.where((e) => e != w).toList();
                      }),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 14),
                    label: const Text('加词'),
                    onPressed: () async {
                      final ctrl = TextEditingController();
                      final v = await showDialog<String>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('新增停止词'),
                          content: TextField(
                            controller: ctrl,
                            autofocus: true,
                            decoration: const InputDecoration(labelText: '词'),
                          ),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(ctx),
                                child: const Text('取消')),
                            FilledButton(
                                onPressed: () =>
                                    Navigator.pop(ctx, ctrl.text.trim()),
                                child: const Text('添加')),
                          ],
                        ),
                      );
                      if (v == null || v.isEmpty) return;
                      setState(() => _stopWords = [..._stopWords, v]);
                    },
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Branch keyword ("1U") turned into a place search at capture time.
  Widget _placeCard() {
    final picked = _placeTriggerCtrl.text.trim();
    return Card(
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.place, size: 18, color: Colors.teal),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    picked.isEmpty ? '地点：还没点选关键词' : '地点：选中「$picked」',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              picked.isEmpty
                  ? '在原文里点一下门店 / 商场名（例如 1U），抓取时会用「店名 + 关键词」搜索并取最近的一家。'
                  : '抓取时会用「${_shopTriggerCtrl.text.trim().isEmpty ? '店名' : _shopTriggerCtrl.text.trim()} $picked」搜索附近门店，把它的地址写进记录。',
              style: const TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _placeQueryCtrl,
              decoration: const InputDecoration(
                labelText: '没有关键词时，固定搜这个（可选）',
                hintText: '例如 Sushiro 1 Utama',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (picked.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('已有关键词，固定搜索词会被忽略',
                    style: TextStyle(fontSize: 11, color: Colors.grey)),
              ),
          ],
        ),
      ),
    );
  }

  /// Which account the tapped payment words belong to.
  Widget _paymentCard() {
    final picked = _payTriggerCtrl.text.trim();
    return Card(
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.credit_card, size: 18, color: Colors.purple),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    picked.isEmpty ? '付款方式：还没点选' : '付款方式：选中「$picked」',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _payAccountId.isEmpty ? null : _payAccountId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: '记到哪个账户',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.add_circle_outline),
                  tooltip: '新增付款账户',
                  onPressed: _addAccount,
                ),
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('不指定')),
                for (final a in _accounts)
                  DropdownMenuItem(
                    value: a.id,
                    child: Text('${a.category} · ${a.display}',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => _payAccountId = v ?? ''),
            ),
            if (_accounts.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('还没有账户，点右边的 ＋ 添加一张卡 / 一个钱包',
                    style: TextStyle(fontSize: 11, color: Colors.grey)),
              ),
            if (picked.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('只要正文出现「$picked」就记到这个账户',
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
              ),
          ],
        ),
      ),
    );
  }
}
