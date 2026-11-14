import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/capture_importer.dart';
import '../services/notification_listener.dart';
import '../services/pending_store.dart';
import 'add_expense_screen.dart';

/// Notifications captured from a monitored app that no template ruled on.
/// The user decides here whether they become an expense or get dropped.
class PendingScreen extends StatefulWidget {
  const PendingScreen({super.key});

  @override
  State<PendingScreen> createState() => _PendingScreenState();
}

class _PendingScreenState extends State<PendingScreen> {
  List<PendingNotification> _items = [];
  List<Map<String, String>> _apps = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await PendingStore.getAll();
    final apps = await NotificationListenerBridge.listLauncherApps();
    if (!mounted) return;
    setState(() {
      _items = items;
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

  Future<void> _accept(PendingNotification p) async {
    final expense = await CaptureImporter.import(
      pkg: p.package,
      title: p.title,
      text: p.text,
      time: p.time,
    );
    if (expense == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('这条通知里解析不到金额，可以先给它建一条模板')));
      }
      return;
    }
    await PendingStore.remove(p.id);
    await _load();
    if (!mounted) return;
    final edit = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('已记为开销'),
        content: Text('RM ${expense.amount.toStringAsFixed(2)}'
            '${expense.merchant.isEmpty ? '' : ' · ${expense.merchant}'}\n'
            '要现在补充付款方式 / 店名 / 地点吗？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('稍后')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('去编辑')),
        ],
      ),
    );
    if (edit == true && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => AddExpenseScreen(expense: expense)),
      );
      await _load();
    }
  }

  Future<void> _ignore(PendingNotification p) async {
    await PendingStore.remove(p.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('待确认通知'),
        actions: [
          if (_items.isNotEmpty)
            TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('清空待确认列表？'),
                    content: const Text('这些通知不会被记账。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('清空')),
                    ],
                  ),
                );
                if (ok == true) {
                  await PendingStore.clear();
                  await _load();
                }
              },
              child: const Text('清空'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '没有待确认的通知。\n\n'
                      '当被你监控的 App 弹出无法自动解析的通知时，'
                      '（并且设置里打开了「未匹配时先问我」）就会出现在这里，'
                      '由你决定记账还是忽略。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey, height: 1.6),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final p in _items)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.notifications, size: 16),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      _label(p.package),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  Text(
                                    DateFormat('MM-dd HH:mm').format(
                                        DateTime.fromMillisecondsSinceEpoch(
                                            p.time)),
                                    style: const TextStyle(
                                        fontSize: 11, color: Colors.grey),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              if (p.title.isNotEmpty)
                                Text(p.title,
                                    style: const TextStyle(fontSize: 13)),
                              Text(p.text,
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.black54)),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  FilledButton.icon(
                                    onPressed: () => _accept(p),
                                    icon: const Icon(Icons.check, size: 18),
                                    label: const Text('记账'),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    onPressed: () => _ignore(p),
                                    icon: const Icon(Icons.block, size: 18),
                                    label: const Text('忽略'),
                                  ),
                                ],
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
