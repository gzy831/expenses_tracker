import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/capture_importer.dart';
import '../services/notification_listener.dart';
import '../services/parse_template_store.dart';
import '../services/settings_store.dart';
import 'template_edit_screen.dart';

/// Reads the notifications that are currently posted in the status bar and
/// lets the user backfill the payment ones that were skipped earlier.
class ScanNotificationsScreen extends StatefulWidget {
  const ScanNotificationsScreen({super.key});

  @override
  State<ScanNotificationsScreen> createState() => _ScanNotificationsScreenState();
}

class _ScanNotificationsScreenState extends State<ScanNotificationsScreen> {
  List<Map<String, dynamic>> _items = [];
  List<Map<String, String>> _apps = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final raw = await NotificationListenerBridge.listActiveNotifications();
    final apps = await NotificationListenerBridge.listLauncherApps();
    if (!mounted) return;
    setState(() {
      _items = raw;
      _apps = apps;
      _loading = false;
    });
  }

  String _label(String pkg) {
    for (final a in _apps) {
      if (a['package'] == pkg) return a['label'] ?? pkg;
    }
    return pkg;
  }

  Future<void> _importOne(Map<String, dynamic> m) async {
    final pkg = (m['package'] ?? '').toString();
    final title = (m['title'] ?? '').toString();
    final text = (m['text'] ?? '').toString();
    // Say why nothing landed: an ignore rule and an unparsable notification
    // look identical when the only feedback is "没有加进账本".
    final decision = await ParseTemplateStore.decide(pkg, title, text);
    if (!mounted) return;
    String? ignoredBy;
    if (decision != null) {
      if (decision.ignore) {
        ignoredBy = '忽略模板「${decision.label}」';
      } else {
        final word = decision.ignoreHitWord(title, text);
        if (word != null) ignoredBy = '忽略关键词「$word」';
      }
    }
    if (ignoredBy != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('被 $ignoredBy 跳过，没有入账')));
      return;
    }
    final expense = await CaptureImporter.import(
      pkg: pkg,
      title: title,
      text: text,
      time: (m['time'] as num?)?.toInt(),
    );
    if (!mounted) return;
    if (expense == null) {
      final label = decision?.label.trim().isNotEmpty == true
          ? '模板「${decision!.label}」'
          : '没有任何模板';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$label 取不到金额：在模板里重新点选一次「金额」，'
              '或把这条通知的金额位置教给它')));
      return;
    }
    setState(() => _items.remove(m));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('已补录 RM ${expense.amount.toStringAsFixed(2)}')));
  }

  Future<void> _makeTemplate(Map<String, dynamic> m) async {
    final selected = (await SettingsStore.getSupportedPackages()).toSet();
    final apps = _apps.where((a) {
      final p = a['package'];
      return p != null && selected.contains(p);
    }).toList();
    final pkg = (m['package'] ?? '').toString().trim();
    final pair = await ParseTemplateStore.pairFor(pkg);
    final existing = pair.$1;
    final existingIgnore = pair.$2;
    if (!mounted) return;
    final tpl = await Navigator.of(context).push<ParseTemplate>(
      MaterialPageRoute(
        builder: (_) => TemplateEditScreen(
          apps: apps,
          existing: existing,
          existingIgnore: existingIgnore,
          initialSample: (m['text'] ?? '').toString().trim(),
          initialTitle: (m['title'] ?? '').toString().trim(),
          initialPackage: pkg,
        ),
      ),
    );
    if (tpl == null) return;
    await ParseTemplateStore.upsert(tpl);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('模板已保存')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('扫描当前通知'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '重新扫描',
            onPressed: _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前状态栏里有 ${_items.length} 条来自已勾选 App 的通知，'
                        '可以把漏记的付款补录进来。安卓只能读取通知栏里还留着的通知，'
                        '已经被划掉的读不到。',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.grey, height: 1.5),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: _items.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              '没有读到通知。\n\n请确认：\n'
                              '· 已开启通知读取权限\n'
                              '· 已在「抓取哪些 App」里勾选目标 App\n'
                              '· 目标 App 的通知还在通知栏里',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey, height: 1.6),
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.all(12),
                          children: [
                            for (final m in _items)
                              Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(Icons.notifications,
                                              size: 16),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              _label((m['package'] ?? '')
                                                  .toString()),
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                          Text(
                                            DateFormat('MM-dd HH:mm').format(
                                                DateTime.fromMillisecondsSinceEpoch(
                                                    (m['time'] as num?)?.toInt() ??
                                                        DateTime.now()
                                                            .millisecondsSinceEpoch)),
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.grey),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      if ((m['title'] ?? '').toString().isNotEmpty)
                                        Text((m['title'] ?? '').toString(),
                                            style:
                                                const TextStyle(fontSize: 13)),
                                      Text((m['text'] ?? '').toString(),
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: Colors.black54)),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          FilledButton.icon(
                                            onPressed: () => _importOne(m),
                                            icon: const Icon(Icons.check,
                                                size: 18),
                                            label: const Text('补录'),
                                          ),
                                          const SizedBox(width: 8),
                                          OutlinedButton.icon(
                                            onPressed: () => _makeTemplate(m),
                                            icon: const Icon(Icons.rule,
                                                size: 18),
                                            label: const Text('建模板'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ),
    );
  }
}
