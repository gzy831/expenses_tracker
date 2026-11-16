import 'package:flutter/material.dart';

import '../services/notification_listener.dart';
import '../services/parse_template_store.dart';
import '../services/payment_accounts.dart';
import '../services/settings_store.dart';
import '../services/shop_rules.dart';
import 'template_edit_screen.dart';

/// Manage notification templates, grouped by the monitored app they belong to.
///
/// v3.9: templates no longer carry a name — the app is the grouping key, and a
/// single app may hold several rules. Swipe right to edit, swipe left to delete.
class ParseTemplatesScreen extends StatefulWidget {
  const ParseTemplatesScreen({super.key});

  @override
  State<ParseTemplatesScreen> createState() => _ParseTemplatesScreenState();
}

class _ParseTemplatesScreenState extends State<ParseTemplatesScreen> {
  List<ParseTemplate> _templates = [];
  List<Map<String, String>> _apps = [];
  List<PaymentAccount> _accounts = [];
  String _selected = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await NotificationListenerBridge.listLauncherApps();
    final selected = (await SettingsStore.getSupportedPackages()).toSet();
    final templates = await ParseTemplateStore.getAll();
    final accounts = await PaymentAccountStore.getAll();
    if (!mounted) return;
    setState(() {
      _apps = all.where((a) => selected.contains(a['package'])).toList();
      _templates = templates;
      _accounts = accounts;
      _loading = false;
      if (_selected.isEmpty && _templates.isNotEmpty) {
        _selected = _templates.first.package;
      }
    });
  }

  String _labelFor(String pkg) {
    for (final a in _apps) {
      if (a['package'] == pkg) return a['label'] ?? pkg;
    }
    return pkg.isEmpty ? '通用（任意 App）' : pkg;
  }

  List<String> get _packageTabs {
    final pkgs = <String>{};
    for (final a in _apps) {
      pkgs.add(a['package'] ?? '');
    }
    for (final t in _templates) {
      pkgs.add(t.package.trim());
    }
    return pkgs.where((p) => p.isNotEmpty).toList();
  }

  List<ParseTemplate> get _visible => _templates
      .where((t) => t.package.trim() == _selected)
      .toList();

  Future<void> _persist(List<ParseTemplate> next) async {
    await ParseTemplateStore.saveAll(next);
    if (mounted) setState(() => _templates = next);
  }

  Future<void> _edit(
      {ParseTemplate? existing, String? pkg, bool ignore = false}) async {
    // Editing or creating always targets this app's single template of the
    // same kind, so an existing rule is reused (and its keyword lists kept)
    // instead of a second one being appended or the old one being replaced.
    var start = existing;
    final p = (pkg ?? '').trim();
    ParseTemplate? other;
    if (p.isNotEmpty) {
      final pair = await ParseTemplateStore.pairFor(p);
      if (start == null) start = ignore ? pair.$2 : pair.$1;
      other = ignore ? pair.$1 : pair.$2;
    }
    if (!mounted) return;
    final result = await Navigator.of(context).push<ParseTemplate>(
      MaterialPageRoute(
        builder: (_) => TemplateEditScreen(
          existing: start,
          existingIgnore: other,
          apps: _apps,
          initialPackage: pkg,
          initialIgnore: ignore,
        ),
      ),
    );
    if (result == null) return;
    await ParseTemplateStore.upsert(result);
    await _load();
  }

  /// A new rule is either the app's recording template or its ignore
  /// template — one of each, never a second copy.
  Future<void> _pickTypeAndEdit() async {
    if (_selected.trim().isEmpty) {
      await _edit(pkg: _selected);
      return;
    }
    final ignore = await showDialog<bool>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('给「${_labelFor(_selected)}」加哪种模板？'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, false),
            child: const ListTile(
              leading: Icon(Icons.playlist_add_check),
              title: Text('记账模板'),
              subtitle: Text('定义一条通知的解析结构 + 店名/付款清单'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, true),
            child: const ListTile(
              leading: Icon(Icons.block),
              title: Text('忽略模板'),
              subtitle: Text('只维护正文 / 标题关键词，命中就整条丢掉'),
            ),
          ),
        ],
      ),
    );
    if (ignore == null || !mounted) return;
    await _edit(pkg: _selected, ignore: ignore);
  }

  Future<void> _delete(ParseTemplate t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除规则'),
        content: Text('确定删除这条「${_summary(t)}」规则吗？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await _persist(_templates.where((e) => e.id != t.id).toList());
  }

  /// Short human summary of what the rule does, used as the card title.
  String _summary(ParseTemplate t) {
    final parts = <String>[];
    if (t.ignore || t.ignoreBodyKeywords.isNotEmpty ||
        t.ignoreTitleKeywords.isNotEmpty) {
      parts.add('忽略');
    }
    if (t.shopRules.isNotEmpty) {
      final r = t.shopRules.first;
      final trigger = r.triggers.first;
      switch (r.mode) {
        case ShopRuleMode.literal:
          parts.add('「$trigger」→ ${r.value.isEmpty ? trigger : r.value}');
        case ShopRuleMode.self:
          parts.add('「$trigger」直接当店名');
        case ShopRuleMode.anchor:
          parts.add('${r.after ? '「$trigger」之后' : '「$trigger」之前'}取店名');
      }
    }
    if (t.paymentRules.isNotEmpty) {
      final acc = _accounts
          .where((a) => a.id == t.paymentRules.first.accountId)
          .toList();
      if (acc.isNotEmpty) parts.add('付款 ${acc.first.display}');
    }
    if (t.category.isNotEmpty) {
      parts.add(t.subCategory.isEmpty
          ? t.category
          : '${t.category}·${t.subCategory}');
    }
    if (parts.isEmpty) parts.add(t.amountPattern.isEmpty ? '无规则' : '仅提取金额');
    return parts.join(' · ');
  }

  String _detail(ParseTemplate t) {
    final bits = <String>[];
    if (t.ignoredKeywordsSummary.isNotEmpty) {
      bits.add('忽略词：${t.ignoredKeywordsSummary}');
    }
    if (t.paymentRules.isNotEmpty) bits.add('付款触发：${t.paymentRules.first.trigger}');
    if (t.amountPattern.isNotEmpty) bits.add('金额规则已配置');
    return bits.join('｜');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('解析模板')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _pickTypeAndEdit,
        icon: const Icon(Icons.add),
        label: const Text('新增规则'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                const Text(
                  '规则按「被监控的 App」分组：同一个 App 可以有多条规则，'
                  '命中哪条就按哪条处理。右滑编辑、左滑删除。',
                  style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final pkg in _packageTabs)
                      ChoiceChip(
                        label: Text(_labelFor(pkg)),
                        selected: _selected == pkg,
                        onSelected: (_) => setState(() => _selected = pkg),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_selected.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('先在上面选择一个 App，再为它添加规则',
                        style: TextStyle(color: Colors.grey)),
                  )
                else if (_visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '「${_labelFor(_selected)}」还没有规则，点右下角新增',
                      style: const TextStyle(color: Colors.grey),
                    ),
                  )
                else
                  for (final t in _visible)
                    Dismissible(
                      key: ValueKey(t.id),
                      background: Container(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.only(left: 20),
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: Colors.blue,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.edit, color: Colors.white),
                            SizedBox(width: 6),
                            Text('编辑', style: TextStyle(color: Colors.white)),
                          ],
                        ),
                      ),
                      secondaryBackground: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: Colors.redAccent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('删除', style: TextStyle(color: Colors.white)),
                            SizedBox(width: 6),
                            Icon(Icons.delete_outline, color: Colors.white),
                          ],
                        ),
                      ),
                      confirmDismiss: (direction) async {
                        if (direction == DismissDirection.startToEnd) {
                          await _edit(existing: t);
                        } else {
                          await _delete(t);
                        }
                        return false;
                      },
                      child: Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: Icon(
                            (t.ignore || t.ignoredKeywordsSummary.isNotEmpty)
                                ? Icons.block
                                : Icons.rule,
                            color: (t.ignore ||
                                    t.ignoredKeywordsSummary.isNotEmpty)
                                ? Colors.redAccent
                                : null,
                          ),
                          title: Text(_summary(t),
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: _detail(t).isEmpty
                              ? null
                              : Text(_detail(t),
                                  style: const TextStyle(fontSize: 11),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis),
                          onTap: () => _edit(existing: t),
                        ),
                      ),
                    ),
              ],
            ),
    );
  }
}
