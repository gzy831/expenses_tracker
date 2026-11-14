import 'package:flutter/material.dart';

import '../services/notification_listener.dart';
import '../services/parse_template_store.dart';
import '../services/settings_store.dart';
import 'template_edit_screen.dart';

/// Manage user-defined templates that extract amount / merchant / category
/// from notifications of specific apps.
class ParseTemplatesScreen extends StatefulWidget {
  const ParseTemplatesScreen({super.key});

  @override
  State<ParseTemplatesScreen> createState() => _ParseTemplatesScreenState();
}

class _ParseTemplatesScreenState extends State<ParseTemplatesScreen> {
  List<ParseTemplate> _templates = [];
  List<Map<String, String>> _apps = [];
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
    if (!mounted) return;
    setState(() {
      // Only apps the user actually captures are offered as template targets.
      _apps = all.where((a) => selected.contains(a['package'])).toList();
      _templates = templates;
      _loading = false;
    });
  }

  String _labelFor(String pkg) {
    for (final a in _apps) {
      if (a['package'] == pkg) return a['label'] ?? pkg;
    }
    return pkg;
  }

  Future<void> _persist(List<ParseTemplate> next) async {
    await ParseTemplateStore.saveAll(next);
    if (mounted) setState(() => _templates = next);
  }

  Future<void> _edit({ParseTemplate? existing}) async {
    final result = await Navigator.of(context).push<ParseTemplate>(
      MaterialPageRoute(
        builder: (_) =>
            TemplateEditScreen(existing: existing, apps: _apps),
      ),
    );
    if (result == null) return;
    final next = List<ParseTemplate>.from(_templates);
    final idx = next.indexWhere((t) => t.id == result.id);
    if (idx >= 0) {
      next[idx] = result;
    } else {
      next.add(result);
    }
    await _persist(next);
  }

  Future<void> _delete(ParseTemplate t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除模板'),
        content: Text('确定删除「${t.label}」吗？'),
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

  String _ruleSummary(ParseTemplate t) {
    final parts = <String>[];
    parts.add(t.ignore ? '忽略' : '记账');
    if (t.category.isNotEmpty) {
      parts.add(t.subCategory.isEmpty
          ? t.category
          : '${t.category}·${t.subCategory}');
    }
    if (t.amountPattern.isNotEmpty) parts.add('金额');
    if (t.merchantPattern.isNotEmpty) parts.add('商户');
    if (t.shopPattern.isNotEmpty) parts.add('店名');
    if (t.placeAddress.isNotEmpty) parts.add('固定地点');
    if (t.paymentMethod.isNotEmpty) parts.add(t.paymentMethod);
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('解析模板')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('新增模板'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                const Text(
                  '模板用来从通知原文里抠出「金额」「币种」「商户」，并可固定分类。'
                  '做法：粘贴一条真实通知 → 点选哪些字是金额/币种/商户 → 自动生成规则。\n'
                  '匹配顺序：忽略规则优先于记账规则；同一 App 可加多条模板（先忽略、再记账），'
                  '都不匹配时才用内置规则。',
                  style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
                ),
                const SizedBox(height: 12),
                if (_templates.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('还没有模板，点右下角「新增模板」',
                        style: TextStyle(color: Colors.grey)),
                  )
                else
                  for (final t in _templates)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(t.ignore ? Icons.block : Icons.rule,
                            color: t.ignore ? Colors.redAccent : null),
                        title: Text(t.label.isEmpty ? '未命名模板' : t.label),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.isGeneric
                                  ? '通用（任意 App）'
                                  : 'App：${_labelFor(t.package)}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text(_ruleSummary(t),
                                style: const TextStyle(fontSize: 11),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            if (t.amountPattern.isNotEmpty)
                              Text('金额正则：${t.amountPattern}',
                                  style: const TextStyle(fontSize: 11),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            if (t.merchantPattern.isNotEmpty)
                              Text('商户正则：${t.merchantPattern}',
                                  style: const TextStyle(fontSize: 11),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                          ],
                        ),
                        isThreeLine: true,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _edit(existing: t),
                              tooltip: '编辑',
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _delete(t),
                              tooltip: '删除',
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
    );
  }
}
