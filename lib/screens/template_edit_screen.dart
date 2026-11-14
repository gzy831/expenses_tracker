import 'package:flutter/material.dart';

import '../models/expense.dart';
import '../services/catalog_store.dart';
import '../services/location_service.dart';
import '../services/parse_template_store.dart';
import '../services/payment_accounts.dart';
import '../services/payment_method_store.dart';
import '../services/shop_rules.dart';

/// Which field the next tap assigns.
enum AnnotateMode { amount, currency, merchant }

/// Annotation-based template editor.
///
/// The user pastes one real notification, then taps the words that are the
/// amount / currency / merchant. Regexes are generated automatically and stay
/// editable for advanced users.
class TemplateEditScreen extends StatefulWidget {
  final ParseTemplate? existing;
  final List<Map<String, String>> apps;

  /// Optional sample text to prefill (e.g. when started from a record).
  final String? initialSample;

  /// Optional package to preselect (e.g. the app that posted the record's
  /// notification).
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
  late final TextEditingController _labelCtrl;
  late final TextEditingController _sampleCtrl;
  late final TextEditingController _amountCtrl;
  late final TextEditingController _merchantCtrl;
  late final TextEditingController _methodCtrl;
  late final TextEditingController _subCtrl;
  late final TextEditingController _shopCtrl;
  late final TextEditingController _placeCtrl;
  late final TextEditingController _shopTriggerCtrl;
  late final TextEditingController _shopValueCtrl;
  late final TextEditingController _stopCtrl;
  late final TextEditingController _payTriggerCtrl;
  late final TextEditingController _ignoreBodyCtrl;
  late final TextEditingController _ignoreTitleCtrl;

  ShopRuleMode _shopMode = ShopRuleMode.anchor;
  bool _shopAfter = true;
  String _payAccountId = '';
  List<PaymentAccount> _accounts = [];

  String _pkg = '';
  String _category = '';
  String _currencyIso = 'RM';
  AnnotateMode _mode = AnnotateMode.amount;

  TextSpanRange? _amountSpan;
  TextSpanRange? _currencySpan;
  TextSpanRange? _merchantSpan;

  bool _manualAmount = false;
  bool _manualMerchant = false;

  /// true => this rule means "忽略这类通知", false => "记为开销".
  bool _ignore = false;
  double? _placeLat;
  double? _placeLng;

  /// Runtime catalogs (built-in + user additions).
  List<String> _methods = List.of(PaymentMethods.all);
  Map<String, List<String>> _subMap = {};

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _labelCtrl = TextEditingController(text: e?.label ?? '');
    _sampleCtrl = TextEditingController(
        text: e?.sampleText ?? widget.initialSample ?? '');
    _amountCtrl = TextEditingController(text: e?.amountPattern ?? '');
    _merchantCtrl = TextEditingController(text: e?.merchantPattern ?? '');
    _methodCtrl = TextEditingController(text: e?.paymentMethod ?? '');
    _subCtrl = TextEditingController(text: e?.subCategory ?? '');
    _shopCtrl = TextEditingController(text: e?.shopPattern ?? '');
    _placeCtrl = TextEditingController(text: e?.placeAddress ?? '');
    final shopRule = (e?.shopRules.isNotEmpty ?? false) ? e!.shopRules.first : null;
    final payRule = (e?.paymentRules.isNotEmpty ?? false) ? e!.paymentRules.first : null;
    _shopMode = shopRule?.mode ?? ShopRuleMode.anchor;
    _shopAfter = shopRule?.after ?? true;
    _shopTriggerCtrl =
        TextEditingController(text: shopRule?.triggers.join(', ') ?? '');
    _shopValueCtrl = TextEditingController(text: shopRule?.value ?? '');
    _stopCtrl = TextEditingController(
        text: (shopRule?.stopWords ?? const ['with', 'on', 'using', 'via'])
            .join(', '));
    _payTriggerCtrl = TextEditingController(text: payRule?.trigger ?? '');
    _payAccountId = payRule?.accountId ?? '';
    _ignoreBodyCtrl =
        TextEditingController(text: (e?.ignoreBodyKeywords ?? const []).join(', '));
    _ignoreTitleCtrl = TextEditingController(
        text: (e?.ignoreTitleKeywords ?? const []).join(', '));
    _ignore = e?.ignore ?? false;
    _placeLat = e?.placeLat;
    _placeLng = e?.placeLng;
    _pkg = e?.package ?? widget.initialPackage ?? '';
    if (widget.existing == null && widget.initialPackage != null) {
      _pkg = widget.initialPackage!;
    }
    _category = ExpenseCategory.safe(e?.category ?? '其他');
    if (e != null && (e.category.trim().isEmpty)) _category = '';
    _currencyIso = e?.currency.isNotEmpty == true ? e!.currency : 'RM';
    _amountSpan = e?.amountSpan;
    _currencySpan = e?.currencySpan;
    _merchantSpan = e?.merchantSpan;
    _manualAmount = (e?.amountPattern.trim().isNotEmpty ?? false) &&
        (e?.amountSpan == null);
    _manualMerchant = (e?.merchantPattern.trim().isNotEmpty ?? false) &&
        (e?.merchantSpan == null);
    _loadCatalogs();
  }

  Future<void> _loadCatalogs() async {
    final methods = await PaymentMethodStore.getMethods();
    final subs = await CatalogStore.getSubCategories();
    final accounts = await PaymentAccountStore.getAll();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _methods = methods;
      if (_methodCtrl.text.trim().isNotEmpty &&
          !_methods.contains(_methodCtrl.text.trim())) {
        _methods = [..._methods, _methodCtrl.text.trim()];
      }
      _subMap = subs;
    });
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

  Future<void> _addPaymentMethod() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新增付款方式'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '名称',
            hintText: '例如 Maybank Visa 2607 / CIMB 转账',
          ),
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
    await PaymentMethodStore.add(name);
    final methods = await PaymentMethodStore.getMethods();
    if (!mounted) return;
    setState(() {
      _methods = methods;
      _methodCtrl.text = name;
    });
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _sampleCtrl.dispose();
    _amountCtrl.dispose();
    _merchantCtrl.dispose();
    _methodCtrl.dispose();
    _subCtrl.dispose();
    _shopCtrl.dispose();
    _placeCtrl.dispose();
    _shopTriggerCtrl.dispose();
    _shopValueCtrl.dispose();
    _stopCtrl.dispose();
    _payTriggerCtrl.dispose();
    _ignoreBodyCtrl.dispose();
    _ignoreTitleCtrl.dispose();
    super.dispose();
  }

  // ---- Annotation plumbing ------------------------------------------------

  TextSpanRange? _spanFor(AnnotateMode m) {
    switch (m) {
      case AnnotateMode.amount:
        return _amountSpan;
      case AnnotateMode.currency:
        return _currencySpan;
      case AnnotateMode.merchant:
        return _merchantSpan;
    }
  }

  void _setSpan(AnnotateMode m, TextSpanRange? r) {
    setState(() {
      switch (m) {
        case AnnotateMode.amount:
          _amountSpan = r;
        case AnnotateMode.currency:
          _currencySpan = r;
        case AnnotateMode.merchant:
          _merchantSpan = r;
      }
      // Remove overlaps from the other fields.
      if (r != null) {
        if (m != AnnotateMode.amount &&
            _amountSpan != null &&
            _overlaps(_amountSpan!, r)) {
          _amountSpan = null;
        }
        if (m != AnnotateMode.currency &&
            _currencySpan != null &&
            _overlaps(_currencySpan!, r)) {
          _currencySpan = null;
        }
        if (m != AnnotateMode.merchant &&
            _merchantSpan != null &&
            _overlaps(_merchantSpan!, r)) {
          _merchantSpan = null;
        }
      }
    });
    _regenerate();
  }

  bool _overlaps(TextSpanRange a, TextSpanRange b) =>
      a.start < b.end && b.start < a.end;

  void _tapToken(TemplateToken t) {
    final cur = _spanFor(_mode);
    if (cur != null && cur.containsToken(t)) {
      _setSpan(_mode, null);
    } else if (cur != null) {
      // Any second tap grows the selection, even across spaces/punctuation, so
      // a multi-word merchant such as "PASARAYA MATAHARI U5 SUBA" can be picked
      // with two taps (first word, then last word).
      _setSpan(_mode, cur.union(t));
    } else {
      _setSpan(_mode, TextSpanRange(t.start, t.end));
    }
  }

  void _regenerate() {
    final tpl = _buildTemplate(id: 'tmp');
    final g = ParseTemplateStore.generate(tpl);
    setState(() {
      if (!_manualAmount) _amountCtrl.text = g.amountPattern;
      if (!_manualMerchant) _merchantCtrl.text = g.merchantPattern;
      if (g.currency.isNotEmpty) _currencyIso = g.currency;
    });
  }

  ParseTemplate _buildTemplate({required String id}) => ParseTemplate(
        id: id,
        label: _labelCtrl.text.trim().isNotEmpty
            ? _labelCtrl.text.trim()
            : _appLabel(),
        package: _pkg,
        sampleText: _sampleCtrl.text,
        amountSpan: _amountSpan,
        currencySpan: _currencySpan,
        merchantSpan: _merchantSpan,
        amountPattern: _amountCtrl.text.trim(),
        merchantPattern: _merchantCtrl.text.trim(),
        paymentMethod: _methodCtrl.text.trim(),
        category: _category,
        subCategory: _subCtrl.text.trim(),
        currency: _currencyIso,
        ignore: _ignore,
        shopPattern: _shopCtrl.text.trim(),
        shopRules: _shopRule(),
        paymentRules: _paymentRule(),
        ignoreBodyKeywords: _splitCsv(_ignoreBodyCtrl.text),
        ignoreTitleKeywords: _splitCsv(_ignoreTitleCtrl.text),
        placeAddress: _placeCtrl.text.trim(),
        placeLat: _placeLat,
        placeLng: _placeLng,
      );

  String _appLabel() {
    if (_pkg.isEmpty) return '通用模板';
    for (final a in widget.apps) {
      if (a['package'] == _pkg) return a['label'] ?? _pkg;
    }
    return _pkg;
  }

  static List<String> _splitCsv(String raw) => raw
      .split(RegExp(r'[,，]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  List<ShopRule> _shopRule() {
    final triggers = _splitCsv(_shopTriggerCtrl.text);
    if (triggers.isEmpty) return const [];
    return [
      ShopRule(
        mode: _shopMode,
        triggers: triggers,
        value: _shopValueCtrl.text.trim(),
        stopWords: _splitCsv(_stopCtrl.text),
        after: _shopAfter,
      ),
    ];
  }

  List<PaymentRule> _paymentRule() {
    final trigger = _payTriggerCtrl.text.trim();
    if (trigger.isEmpty || _payAccountId.isEmpty) return const [];
    return [PaymentRule(trigger: trigger, accountId: _payAccountId)];
  }

  Future<void> _addAccount() async {
    final labelCtrl = TextEditingController();
    final last4Ctrl = TextEditingController();
    var category = PaymentCategories.creditCard;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('新增付款账户'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: category,
                decoration: const InputDecoration(labelText: '类别'),
                items: PaymentCategories.all
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setLocal(() => category = v ?? category),
              ),
              TextField(
                controller: labelCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                    labelText: '名称', hintText: '例如 Maybank AMEX'),
              ),
              TextField(
                controller: last4Ctrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: '尾号（可选）', hintText: '5730'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('添加')),
          ],
        ),
      ),
    );
    if (saved != true || labelCtrl.text.trim().isEmpty) return;
    final acct = await PaymentAccountStore.add(
      label: labelCtrl.text.trim(),
      last4: last4Ctrl.text.trim(),
      category: category,
    );
    if (!mounted) return;
    setState(() {
      _accounts = [..._accounts, acct];
      _payAccountId = acct.id;
    });
  }

  void _save() {
    final hasIgnoreKeyword =
        _splitCsv(_ignoreBodyCtrl.text).isNotEmpty ||
            _splitCsv(_ignoreTitleCtrl.text).isNotEmpty;
    if (!_ignore &&
        !hasIgnoreKeyword &&
        _amountCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('请先在示例文本上点选「金额」，或填写忽略关键词')));
      return;
    }
    _rememberSubCategory();
    Navigator.of(context).pop(_buildTemplate(
        id: widget.existing?.id ??
            DateTime.now().microsecondsSinceEpoch.toString()));
  }

  /// A sub-category typed here becomes a permanent option for this category,
  /// so the next expense form offers it as a chip.
  void _rememberSubCategory() {
    final sub = _subCtrl.text.trim();
    if (sub.isEmpty || _category.isEmpty) return;
    if ((_subMap[_category] ?? const <String>[]).contains(sub)) return;
    CatalogStore.addSubCategory(_category, sub);
    _subMap[_category] = [...(_subMap[_category] ?? const <String>[]), sub];
  }

  // ---- UI -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final sample = _sampleCtrl.text;
    final tokens = ParseTemplateStore.tokenize(sample);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? '新增解析模板' : '编辑解析模板'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            '粘贴一条真实的付款通知原文，然后在下面点选哪些字是「金额」「币种」「商户」，'
            'App 会自动生成正则模板。',
            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _pkg,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '适用 App',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              const DropdownMenuItem(
                  value: '', child: Text('通用（任意已抓取的 App）')),
              // Keep the value selectable even when the app is not in the
              // captured list (e.g. the template came from an old record).
              if (_pkg.isNotEmpty &&
                  !widget.apps.any((a) => a['package'] == _pkg))
                DropdownMenuItem(
                  value: _pkg,
                  child: Text(_pkg,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13)),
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
                label: Text('记为开销'),
              ),
              ButtonSegment<bool>(
                value: true,
                icon: Icon(Icons.block),
                label: Text('忽略这类通知'),
              ),
            ],
            selected: {_ignore},
            onSelectionChanged: (v) => setState(() => _ignore = v.first),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _ignore
                  ? '匹配到这条规则的通知会被直接跳过，不会记账（例如验证码、促销、转账给自己）。'
                  : '匹配到这条规则的通知会按下面提取的金额/商户记账。',
              style: const TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _sampleCtrl,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: '示例通知原文',
              hintText: 'You have paid RM124.65 for myTNB_App.',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
            onChanged: (_) {
              // Sample changed -> previous offsets are meaningless.
              setState(() {
                _amountSpan = null;
                _currencySpan = null;
                _merchantSpan = null;
              });
              _regenerate();
            },
          ),
          const SizedBox(height: 16),
          _modeSelector(),
          const SizedBox(height: 8),
          _tokenCanvas(tokens, sample),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              '点一下选一个词；再点另一个词会把中间整段一起选上，'
              '所以有空格的多字商户（如 PASARAYA MATAHARI U5 SUBA）也能一次选完；'
              '点已选中的词可取消。',
              style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '当前标注：金额 ${_sliceText(_amountSpan)} · 币种 ${_sliceText(_currencySpan)}',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 20),
          const Text('自动生成的规则（可手动微调）',
              style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(
            controller: _amountCtrl,
            decoration: const InputDecoration(
              labelText: '金额正则（第 1 个括号为金额）',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) => _manualAmount = true,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _shopCtrl,
            decoration: const InputDecoration(
              labelText: '店名正则（可选，第 1 个括号为店名）',
              hintText: r'例如 paid\s+to\s+([A-Za-z0-9 ]+)',
              border: OutlineInputBorder(),
              isDense: true,
              helperText: '用于自动填「店名」；留空则用商户名当作店名',
              helperStyle: TextStyle(fontSize: 11),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _placeCtrl,
                  decoration: const InputDecoration(
                    labelText: '固定地点 / 地址（可选）',
                    hintText: '这类通知总是记在同一个地址时填写',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                icon: const Icon(Icons.my_location),
                tooltip: '用当前地址填充',
                onPressed: () async {
                  final r = await LocationService.currentWithAddress();
                  if (!mounted) return;
                  if (r.address.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('取地址失败，请手动填写')));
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
          const SizedBox(height: 16),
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
                        value: '', child: Text('不指定（按商户自动归类）')),
                    for (final c in ExpenseCategory.all)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: (v) => setState(() => _category = v ?? ''),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 110,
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
              labelText: '固定子分类（可选，如 电费）',
              hintText: '输入新的子分类名，保存后它也会出现在记录页的可选项里',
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
          DropdownButtonFormField<String>(
            initialValue: _methods.contains(_methodCtrl.text.trim())
                ? _methodCtrl.text.trim()
                : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: '固定付款方式（可选）',
              hintText: '这条通知总是用某张卡/某个账户付款时选它',
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: IconButton(
                icon: const Icon(Icons.add_circle_outline),
                tooltip: '新增付款方式（可加多张卡）',
                onPressed: _addPaymentMethod,
              ),
            ),
            items: [
              const DropdownMenuItem(value: '', child: Text('不指定')),
              for (final m in _methods)
                DropdownMenuItem(value: m, child: Text(m)),
            ],
            onChanged: (v) => setState(() => _methodCtrl.text = v ?? ''),
          ),
          const SizedBox(height: 20),
          const Text('店名规则',
              style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text(
            '三种玩法：① 锚点提取——出现「at」这类词后，取到下一个停止词为止；'
            '② 固定值——出现某个词就把店名写成你设定的名字；'
            '③ 关键词本身——命中的词直接当店名。优先级：固定值 > 关键词本身 > 锚点。',
            style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<ShopRuleMode>(
            initialValue: _shopMode,
            decoration: const InputDecoration(
              labelText: '店名规则模式',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(
                  value: ShopRuleMode.anchor,
                  child: Text('锚点提取（取关键词后面/前面的内容）')),
              DropdownMenuItem(
                  value: ShopRuleMode.literal,
                  child: Text('固定值（命中 → 写成指定店名）')),
              DropdownMenuItem(
                  value: ShopRuleMode.self,
                  child: Text('关键词本身（命中 → 用命中的原文）')),
            ],
            onChanged: (v) => setState(() => _shopMode = v ?? _shopMode),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _shopTriggerCtrl,
            decoration: InputDecoration(
              labelText: _shopMode == ShopRuleMode.anchor ? '锚点词' : '触发词（可多个，逗号分隔）',
              hintText: _shopMode == ShopRuleMode.anchor
                  ? '例如 at'
                  : '例如 TRIP.COM, TRIP COM',
              helperText: _shopMode == ShopRuleMode.anchor
                  ? '命中后按下面的方向和停止词截取'
                  : '只要正文出现其中之一就算命中',
              helperStyle: const TextStyle(fontSize: 11),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          if (_shopMode == ShopRuleMode.anchor) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<bool>(
                    initialValue: _shopAfter,
                    decoration: const InputDecoration(
                      labelText: '从锚点往哪边取',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(value: true, child: Text('取后面的内容')),
                      DropdownMenuItem(value: false, child: Text('取前面的内容')),
                    ],
                    onChanged: (v) => setState(() => _shopAfter = v ?? true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _stopCtrl,
              decoration: const InputDecoration(
                labelText: '停止词（逗号分隔）',
                hintText: 'with, on, using, via, -',
                helperText: '遇到这些词就截止；都不出现时最多取 40 个字符，'
                    '并自动丢掉尾部的纯大写 + 数字串（如 KLN 00000 000）',
                helperStyle: TextStyle(fontSize: 11),
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
          if (_shopMode == ShopRuleMode.literal) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _shopValueCtrl,
              decoration: const InputDecoration(
                labelText: '命中的店名写成',
                hintText: '例如 trip 旅行社',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
          const SizedBox(height: 20),
          const Text('付款方式规则',
              style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text(
            '在正文里出现某段文字时，记到某个具体账户（如 Maybank AMEX ····5730）。'
            '账户按「信用卡 / 银行卡 / 电子钱包…」分类管理，可加多张卡。',
            style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _payTriggerCtrl,
            decoration: const InputDecoration(
              labelText: '命中文字（可选）',
              hintText: '例如 Maybankard 2 Amex Gold / ending 5730',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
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
          const SizedBox(height: 20),
          const Text('忽略规则',
              style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text(
            '命中即整条通知丢弃，不记账。只保留最简单的两种：看正文关键词、看标题关键词。',
            style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _ignoreBodyCtrl,
            decoration: const InputDecoration(
              labelText: '正文含这些词就忽略（逗号分隔）',
              hintText: '例如 OTP, verification, cashback',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ignoreTitleCtrl,
            decoration: const InputDecoration(
              labelText: '标题含这些词就忽略（逗号分隔）',
              hintText: '例如 Promotion',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: const Text('保存模板'),
            style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14)),
          ),
        ],
      ),
    );
  }

  String _sliceText(TextSpanRange? r) {
    if (r == null) return '—';
    final v = r.slice(_sampleCtrl.text).trim();
    return v.isEmpty ? '—' : '「$v」';
  }

  Widget _modeSelector() {
    Widget chip(AnnotateMode m, String label, Color color) {
      final selected = _mode == m;
      return ChoiceChip(
        label: Text(label),
        selected: selected,
        selectedColor: color.withValues(alpha: 0.25),
        onSelected: (_) => setState(() => _mode = m),
      );
    }

    return Wrap(
      spacing: 8,
      children: [
        chip(AnnotateMode.amount, '标注金额', Colors.green),
        chip(AnnotateMode.currency, '标注币种', Colors.blue),
      ],
    );
  }

  Widget _tokenCanvas(List<TemplateToken> tokens, String sample) {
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
          } else if (_merchantSpan?.containsToken(t) ?? false) {
            bg = Colors.orange.withValues(alpha: 0.25);
            fg = Colors.orange.shade900;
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
              child: Text(t.text,
                  style: TextStyle(fontSize: 13, color: fg)),
            ),
          );
        }).toList(),
      ),
    );
  }
}
