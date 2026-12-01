import 'package:flutter/material.dart';

import '../services/app_filter_store.dart';
import '../services/notification_listener.dart';
import '../services/settings_store.dart';

/// Adds "skip this notification" words per app.
///
/// The words are stored as each app's ignore rule, so they take effect in the
/// live capture, in 待确认通知 and in 扫描当前通知 at the same time.
class AppFiltersScreen extends StatefulWidget {
  const AppFiltersScreen({super.key});

  @override
  State<AppFiltersScreen> createState() => _AppFiltersScreenState();
}

class _AppFiltersScreenState extends State<AppFiltersScreen> {
  List<String> _packages = [];
  List<Map<String, String>> _apps = [];
  Map<String, List<String>> _words = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final packages = await SettingsStore.getSupportedPackages();
    final apps = await NotificationListenerBridge.listLauncherApps();
    final words = await AppFilterStore.allByPackage();
    if (!mounted) return;
    setState(() {
      _packages = packages;
      _apps = apps;
      _words = words;
      _loading = false;
    });
  }

  String _label(String pkg) {
    for (final a in _apps) {
      if (a['package'] == pkg) {
        final l = (a['label'] ?? '').trim();
        if (l.isNotEmpty) return l;
      }
    }
    return pkg;
  }

  Future<void> _addWord(String pkg) async {
    final controller = TextEditingController();
    final word = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('给「${_label(pkg)}」加过滤词'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                hintText: '例如 promo、OTP、cashback、Top up',
                helperText: '标题或正文里出现这个词就不记账（不分大小写）',
                helperMaxLines: 2,
              ),
              onSubmitted: (v) => Navigator.of(ctx).pop(v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (word == null || word.trim().isEmpty) return;
    await AppFilterStore.addWord(pkg, word, label: _label(pkg));
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已添加过滤词「${word.trim()}」')));
    }
  }

  Future<void> _removeWord(String pkg, String word) async {
    await AppFilterStore.removeWord(pkg, word);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已删除过滤词「$word」')));
    }
  }

  IconData _iconFor(String pkg) => Icons.apps;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('按 App 过滤'),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Text(
                    '每个 App 可以有自己的过滤词：通知标题或正文里只要出现其中一个词，'
                    '这条通知就不会被记账，也不会出现在「待确认通知」和「扫描当前通知」里。'
                    '例如给 TNB 加「bill ready」，给 MAE 加「OTP」。',
                    style: TextStyle(
                        fontSize: 12, color: Colors.grey, height: 1.6),
                  ),
                ),
                if (_packages.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '还没有勾选要抓取的 App。\n\n'
                      '先在「设置 → 抓取哪些 App」里勾上 TNB、7-Eleven、MAE、'
                      'PARKSON 等会发付款通知的 App，再回来给它们加过滤词。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey, height: 1.6),
                    ),
                  )
                else
                  for (final pkg in _packages)
                    Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(_iconFor(pkg),
                                    size: 18, color: Colors.blueGrey),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _label(pkg),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                                if ((_words[pkg] ?? const []).isNotEmpty)
                                  Text(
                                    '${(_words[pkg] ?? const []).length} 个词',
                                    style: const TextStyle(
                                        fontSize: 11, color: Colors.grey),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(pkg,
                                style: const TextStyle(
                                    fontSize: 10, color: Colors.grey)),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final w in (_words[pkg] ?? const []))
                                  InputChip(
                                    label: Text(w),
                                    onDeleted: () => _removeWord(pkg, w),
                                    deleteIcon: const Icon(Icons.close, size: 16),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ActionChip(
                                  avatar: const Icon(Icons.add, size: 16),
                                  label: const Text('过滤词'),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _addWord(pkg),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    '想连金额都解析不了的通知也直接丢掉？在「扫描当前通知」里对某条通知点'
                    '「加过滤词」，把这条通知独有的词存下来即可。',
                    style: TextStyle(
                        fontSize: 12, color: Colors.grey, height: 1.6),
                  ),
                ),
              ],
            ),
    );
  }
}
