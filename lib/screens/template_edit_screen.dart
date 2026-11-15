import 'package:flutter/material.dart';

import '../models/expense.dart';
import '../services/parse_template_store.dart';
import '../services/payment_accounts.dart';
import '../widgets/payment_account_dialog.dart';

/// Editor for one app's rules. Per app there are exactly two templates:
///
///   * **记账** — the notification *structure* is fixed (money, shop, branch and
///     card are read by position), while shop / address / category / sub-class
///     are learned per merchant and grow over time.
///   * **忽略** — only two keyword lists (body / title). Nothing else.
///
/// There is deliberately no per-notification "which word is the shop" chore
/// here: the structure answers that, and the lists only add what the structure
/// cannot know (a nicer name, a category, an account).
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

  String _pkg = '';
  bool _ignore = false;
  String _category = '';
  String _currency = 'RM';
  List<ShopEntry> _shops = [];
  List<PaymentRule> _accounts = [];
  List<PaymentAccount> _allAccounts = [];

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
    _sampleCtrl.dispose();
    _subCtrl.dispose();
    _ignoreBodyCtrl.dispose();
    _ignoreTitleCtrl.dispose();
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

  /// Tapping a word in the sample is how lists get built — no typing.
  void _onTapToken(TemplateToken t) {
    if (_ignore) {
      _toggleKeyword(_ignoreBodyCtrl, t.text);
    } else {
      _addShop(prefill: t.text);
    }
  }

  Future<void> _addShop({String prefill = ''}) async {
    final result = await showDialog<ShopEntry>(
      context: context,
      builder: (ctx) {
        final match = TextEditingController(text: prefill);
        final name = TextEditingController();
        final address = TextEditingController();
        final sub = TextEditingController();
        var cat = '';
        return StatefulBuilder(
          builder: (ctx2, setLocal) => AlertDialog(
            title: const Text('这个店名记成什么'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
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
                  const SizedBox(height: 10),
                  TextField(
                    controller: name,
                    decoration: InputDecoration(
                      labelText: '记录里的店名',
                      hintText: 'Sushiro 1 Utama',
                      helperText: '留空就用上面的写法',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: address,
                    decoration: const InputDecoration(
                      labelText: '地址（可选）',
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
            text: prefill.isEmpty ? _guessCardText() : prefill);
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

  String _guessCardText() {
    final m = RegExp(r'(?:with|via|using)\s+([^,;|]+)', caseSensitive: false)
        .firstMatch(_sampleCtrl.text);
    return (m?.group(1) ?? '').trim();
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
        // A recording template always works from the structure, never from
        // words that only fit one merchant.
        generic: !_ignore,
        shops: _ignore ? const [] : _shops,
        paymentRules: _ignore ? const [] : _accounts,
        ignoreBodyKeywords: _splitCsv(_ignoreBodyCtrl.text),
        ignoreTitleKeywords: _splitCsv(_ignoreTitleCtrl.text),
      ),
    );
  }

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
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          _tokenCanvas(tokens),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _ignore
                  ? '点一下词就加入「正文关键词」，再点一次移除。'
                  : '点一下店名，就把这个写法建成一条规则。',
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

  Widget _tokenCanvas(List<TemplateToken> tokens) {
    if (tokens.isEmpty) {
      return const Text('粘贴一条通知后，这里会显示可点的词。',
          style: TextStyle(fontSize: 11, color: Colors.grey));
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
                  color: Colors.teal.withValues(alpha: 0.08),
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
    return Card(
      color: Colors.teal.withValues(alpha: 0.06),
      child: const Padding(
        padding: EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, size: 16, color: Colors.teal),
                SizedBox(width: 6),
                Text('这个 App 的通知结构',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
            SizedBox(height: 8),
            Text(
              '金额：货币 + 数字\n'
              '店名：金额前面那段\n'
              '地点：店名里「-」后面\n'
              '付款方式：「with」后面到结尾\n\n'
              '同一结构的新通知自动套用，店名变了也不用重建模板；'
              '要改写店名 / 分类 / 账户，只往下面的清单里加一条即可。',
              style: TextStyle(fontSize: 11, height: 1.5),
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
