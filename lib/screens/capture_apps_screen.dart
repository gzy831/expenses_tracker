import 'package:flutter/material.dart';

import '../services/notification_listener.dart';
import '../services/settings_store.dart';

/// Lets the user pick which installed apps' notifications should be captured.
/// Lists every launchable app, supports search, and offers a one-tap "select
/// likely payment apps" based on common Malaysian bank / wallet packages.
class CaptureAppsScreen extends StatefulWidget {
  const CaptureAppsScreen({super.key});

  @override
  State<CaptureAppsScreen> createState() => _CaptureAppsScreenState();
}

class _CaptureAppsScreenState extends State<CaptureAppsScreen> {
  static const _hints = [
    'pay', 'wallet', 'bank', 'tng', 'touchngo', 'boost', 'grab',
    'duitnow', 'maybank', 'cimb', 'bankislam', 'publicbank', 'hongleong',
    'ambank', 'rhb', 'bsn', 'uob', 'ocbc', 'hsbc', 'standardchartered',
    'google', 'samsung', 'shopee', 'touch', 'm2u', 'mae',
  ];

  List<Map<String, String>> _all = [];
  Set<String> _selected = {};
  String _query = '';
  /// 'all' | 'payment' | 'selected'
  String _mode = 'all';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final apps = await NotificationListenerBridge.listLauncherApps();
    final selected = await SettingsStore.getSupportedPackages();
    if (!mounted) return;
    setState(() {
      _all = apps;
      _selected = selected.toSet();
      _loading = false;
    });
  }

  bool _looksLikePayment(Map<String, String> app) {
    final s = '${app['label']} ${app['package']}'.toLowerCase();
    return _hints.any((h) => s.contains(h));
  }

  List<Map<String, String>> get _filtered {
    var list = _all;
    if (_mode == 'payment') {
      list = list.where(_looksLikePayment).toList();
    } else if (_mode == 'selected') {
      list = list.where((a) => _selected.contains(a['package'])).toList();
    }
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((a) =>
              a['label']!.toLowerCase().contains(q) ||
              a['package']!.toLowerCase().contains(q))
          .toList();
    }
    // Selected apps float to the top, then alphabetical.
    final sorted = List<Map<String, String>>.from(list);
    sorted.sort((a, b) {
      final sa = _selected.contains(a['package']) ? 0 : 1;
      final sb = _selected.contains(b['package']) ? 0 : 1;
      if (sa != sb) return sa - sb;
      return (a['label'] ?? '').toLowerCase().compareTo(
          (b['label'] ?? '').toLowerCase());
    });
    return sorted;
  }

  int get _paymentCount => _all.where(_looksLikePayment).length;

  void _selectLikelyPayment() {
    final matches = _all.where(_looksLikePayment).map((e) => e['package']!).toSet();
    setState(() => _selected = {..._selected, ...matches});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已勾选 ${matches.length} 个疑似付款类 App')),
    );
  }

  Future<void> _save() async {
    await SettingsStore.setSupportedPackages(_selected.toList());
    await NotificationListenerBridge.syncCapturePackages();
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('抓取哪些 App')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: '搜索应用名或包名',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: _mode == 'all',
                        onSelected: (_) => setState(() => _mode = 'all'),
                      ),
                      ChoiceChip(
                        label: Text('疑似付款类 ($_paymentCount)'),
                        selected: _mode == 'payment',
                        onSelected: (_) => setState(() => _mode = 'payment'),
                      ),
                      ChoiceChip(
                        label: Text('已选 (${_selected.length})'),
                        selected: _mode == 'selected',
                        onSelected: (_) => setState(() => _mode = 'selected'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Text('已选 ${_selected.length} / ${_all.length}',
                          style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _selectLikelyPayment,
                        icon: const Icon(Icons.auto_fix_high, size: 18),
                        label: const Text('推荐付款类'),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _selected.clear()),
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    '勾选后，这些 App 弹出通知时才会被读取。安卓只能读取「系统通知」，'
                    '读不到 App 内部明细；聊天/验证码类 App 建议不要勾选。',
                    style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.4),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: _filtered.isEmpty
                      ? const Center(child: Text('没有匹配的应用'))
                      : ListView.builder(
                          itemCount: _filtered.length,
                          itemBuilder: (ctx, i) {
                            final app = _filtered[i];
                            final pkg = app['package']!;
                            final checked = _selected.contains(pkg);
                            final likely = _looksLikePayment(app);
                            return CheckboxListTile(
                              value: checked,
                              dense: true,
                              secondary: CircleAvatar(
                                radius: 16,
                                backgroundColor: likely
                                    ? Theme.of(context)
                                        .colorScheme
                                        .primaryContainer
                                    : Colors.grey.shade200,
                                child: Text(
                                  app['label']!.isNotEmpty
                                      ? app['label']![0].toUpperCase()
                                      : '?',
                                  style: const TextStyle(
                                      fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                              ),
                              title: Text(
                                app['label']!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                pkg,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                              onChanged: (v) => setState(() {
                                if (v == true) {
                                  _selected.add(pkg);
                                } else {
                                  _selected.remove(pkg);
                                }
                              }),
                            );
                          },
                        ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _save,
                        icon: const Icon(Icons.check),
                        label: Text('保存（已选 ${_selected.length} 个）'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
