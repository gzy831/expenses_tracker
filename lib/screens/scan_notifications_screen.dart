import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/app_filter_store.dart';
import '../services/capture_importer.dart';
import '../services/notification_listener.dart';
import '../services/notification_triage.dart';
import '../services/parse_template_store.dart';
import '../services/settings_store.dart';
import '../widgets/filter_word_picker.dart';
import 'app_filters_screen.dart';
import 'template_edit_screen.dart';

/// Reads the notifications that are currently posted in the status bar.
///
/// Every notification is first run through the same rules the live listener
/// uses (the app's ignore rule / filter words, the global OTP & promo words,
/// then amount extraction), so the screen shows only what is worth recording
/// while still letting the user see what was filtered out and why.
class ScanNotificationsScreen extends StatefulWidget {
  const ScanNotificationsScreen({super.key});

  @override
  State<ScanNotificationsScreen> createState() => _ScanNotificationsScreenState();
}

class _ScanItem {
  final Map<String, dynamic> raw;
  final TriageResult triage;

  const _ScanItem(this.raw, this.triage);

  String get pkg => (raw['package'] ?? '').toString();
  String get title => (raw['title'] ?? '').toString();
  String get text => (raw['text'] ?? '').toString();

  int get time =>
      (raw['time'] as num?)?.toInt() ??
      DateTime.now().millisecondsSinceEpoch;

  _ScanItem withTriage(TriageResult t) => _ScanItem(raw, t);
}

class _ScanNotificationsScreenState extends State<ScanNotificationsScreen> {
  List<_ScanItem> _items = [];
  List<Map<String, String>> _apps = [];
  bool _loading = true;
  TriageKind _tab = TriageKind.recordable;

  /// Empty = 全部 App. Otherwise only these packages are listed.
  final Set<String> _selectedApps = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final raw = await NotificationListenerBridge.listActiveNotifications();
    final apps = await NotificationListenerBridge.listLauncherApps();
    final staged = <_ScanItem>[];
    for (final m in raw) {
      final pkg = (m['package'] ?? '').toString();
      final title = (m['title'] ?? '').toString();
      final text = (m['text'] ?? '').toString();
      final triage = await NotificationTriage.inspect(
          pkg: pkg, title: title, text: text);
      staged.add(_ScanItem(m, triage));
    }
    if (!mounted) return;
    setState(() {
      _items = staged;
      _apps = apps;
      _loading = false;
      _selectedApps.removeWhere((p) => !_items.any((e) => e.pkg == p));
      // Land on a tab that actually has something in it.
      if (_items.isEmpty) return;
      if (!_items.any((e) => e.triage.kind == _tab)) {
        final kinds = [
          TriageKind.recordable,
          TriageKind.unparsable,
          TriageKind.ignored,
        ];
        _tab = kinds.firstWhere(
            (k) => _items.any((e) => e.triage.kind == k),
            orElse: () => _tab);
      }
    });
  }

  /// Notifications in the app selection (empty selection = every app).
  List<_ScanItem> get _scoped => _selectedApps.isEmpty
      ? _items
      : _items.where((e) => _selectedApps.contains(e.pkg)).toList();

  int _countOf(TriageKind kind) =>
      _scoped.where((e) => e.triage.kind == kind).length;

  List<_ScanItem> get _visible =>
      _scoped.where((e) => e.triage.kind == _tab).toList();

  /// Packages that currently have notifications, in the order they appeared.
  List<String> get _appChoices {
    final out = <String>[];
    for (final e in _items) {
      if (!out.contains(e.pkg)) out.add(e.pkg);
    }
    return out;
  }

  String _label(String pkg) {
    for (final a in _apps) {
      if (a['package'] == pkg) return a['label'] ?? pkg;
    }
    return pkg;
  }

  Future<void> _reclassify(_ScanItem item) async {
    final t = await NotificationTriage.inspect(
        pkg: item.pkg, title: item.title, text: item.text);
    if (!mounted) return;
    setState(() {
      final idx = _items.indexWhere((e) => e.raw == item.raw);
      if (idx >= 0) _items[idx] = item.withTriage(t);
      if (!_items.any((e) => e.triage.kind == _tab) && _items.isNotEmpty) {
        _tab = t.kind;
      }
    });
  }

  Future<void> _importOne(_ScanItem item, {bool force = false}) async {
    final expense = await CaptureImporter.import(
      pkg: item.pkg,
      title: item.title,
      text: item.text,
      time: item.time,
      force: force,
    );
    if (!mounted) return;
    if (expense == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('没有入账：${item.triage.reason}'),
          duration: const Duration(seconds: 4)));
      return;
    }
    setState(() {
      _items.remove(item);
      // Do not leave a one-app selection pointing at nothing.
      if (!_items.any((e) => e.pkg == item.pkg)) _selectedApps.remove(item.pkg);
    });

    final suffix =
        item.triage.kind == TriageKind.ignored ? '（已忽略过滤规则强行补录）' : '';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text('已补录 RM ${expense.amount.toStringAsFixed(2)} $suffix')));
  }

  Future<void> _makeTemplate(_ScanItem item) async {
    final selected = (await SettingsStore.getSupportedPackages()).toSet();
    final apps = _apps.where((a) {
      final p = a['package'];
      return p != null && selected.contains(p);
    }).toList();
    final pair = await ParseTemplateStore.pairFor(item.pkg);
    final existing = pair.$1;
    final existingIgnore = pair.$2;
    if (!mounted) return;
    final tpl = await Navigator.of(context).push<ParseTemplate>(
      MaterialPageRoute(
        builder: (_) => TemplateEditScreen(
          apps: apps,
          existing: existing,
          existingIgnore: existingIgnore,
          initialSample: item.text.trim(),
          initialTitle: item.title.trim(),
          initialPackage: item.pkg,
        ),
      ),
    );
    if (tpl == null) return;
    await ParseTemplateStore.upsert(tpl);
    if (!mounted) return;
    await _reclassify(item);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('模板已保存')));
  }

  Future<void> _addFilterWord(_ScanItem item) async {
    final existing = await AppFilterStore.keywordsFor(item.pkg);
    if (!mounted) return;
    // The picker hands back the whole list, so a chip deleted in the dialog is
    // really removed instead of being merged back in.
    final words = await showFilterWordPicker(
      context,
      appLabel: _label(item.pkg),
      title: item.title,
      text: item.text,
      existing: existing,
    );
    if (words == null) return;
    await AppFilterStore.setKeywords(
      item.pkg,
      words,
      label: _label(item.pkg),
    );
    if (!mounted) return;
    await _reclassify(item);
    if (!mounted) return;
    final before = existing.map((e) => e.toLowerCase()).toSet();
    final added = words.where((w) => !before.contains(w.toLowerCase())).toList();
    final removed = existing
        .where((w) => !words.any((e) => e.toLowerCase() == w.toLowerCase()))
        .toList();
    final parts = <String>[
      if (added.isNotEmpty) '加 ${added.length} 个：${added.join('、')}',
      if (removed.isNotEmpty) '删 ${removed.length} 个：${removed.join('、')}',
    ];
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(parts.isEmpty
            ? '「${_label(item.pkg)}」的过滤词没有变化'
            : '已给「${_label(item.pkg)}」${parts.join('；')}')));
  }

  void _toggleApp(String pkg) {
    setState(() {
      if (!_selectedApps.remove(pkg)) _selectedApps.add(pkg);
      final scoped = _scoped;
      if (scoped.isNotEmpty && !scoped.any((e) => e.triage.kind == _tab)) {
        final kinds = [
          TriageKind.recordable,
          TriageKind.unparsable,
          TriageKind.ignored,
        ];
        _tab = kinds.firstWhere((k) => scoped.any((e) => e.triage.kind == k),
            orElse: () => _tab);
      }
    });
  }

  Future<void> _openAppFilters() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const AppFiltersScreen()));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      appBar: AppBar(
        title: const Text('扫描当前通知'),
        actions: [
          IconButton(
            icon: const Icon(Icons.filter_alt_outlined),
            tooltip: '按 App 过滤词',
            onPressed: _openAppFilters,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '重新扫描',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '状态栏里有 ${_items.length} 条来自已勾选 App 的通知，'
                        '已先用模板、过滤词和金额分类：能记账的在「可补录」，'
                        '规则判定无关的在「已过滤」，解析不出金额的在「无法识别」。',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.grey, height: 1.5),
                      ),
                      if (_items.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          _selectedApps.isEmpty
                              ? '看哪个 App：全部（点下面的 App 只看它；可多选）'
                              : '看哪个 App：已选 ${_selectedApps.length} 个（点「全部」恢复）',
                          style: const TextStyle(
                              fontSize: 11, color: Colors.grey),
                        ),
                        const SizedBox(height: 4),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              ChoiceChip(
                                label: Text('全部 ${_items.length}'),
                                selected: _selectedApps.isEmpty,
                                visualDensity: VisualDensity.compact,
                                labelStyle: TextStyle(
                                    fontSize: 12,
                                    color: _selectedApps.isEmpty
                                        ? Colors.blueGrey
                                        : Colors.grey.shade700,
                                    fontWeight: _selectedApps.isEmpty
                                        ? FontWeight.w600
                                        : FontWeight.w400),
                                onSelected: (_) => setState(_selectedApps.clear),
                              ),
                              for (final pkg in _appChoices) ...[
                                const SizedBox(width: 6),
                                ChoiceChip(
                                  label: Text(
                                      '${_label(pkg)} ${_items.where((e) => e.pkg == pkg).length}'),
                                  selected: _selectedApps.contains(pkg),
                                  visualDensity: VisualDensity.compact,
                                  labelStyle: TextStyle(
                                      fontSize: 12,
                                      color: _selectedApps.contains(pkg)
                                          ? Colors.blueGrey
                                          : Colors.grey.shade700,
                                      fontWeight: _selectedApps.contains(pkg)
                                          ? FontWeight.w600
                                          : FontWeight.w400),
                                  onSelected: (_) => _toggleApp(pkg),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _tabChip(
                                TriageKind.recordable, '可补录', Colors.green),
                            const SizedBox(width: 8),
                            _tabChip(TriageKind.unparsable, '无法识别',
                                Colors.orange),
                            const SizedBox(width: 8),
                            _tabChip(
                                TriageKind.ignored, '已过滤', Colors.blueGrey),
                          ],
                        ),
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
                      : visible.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  _scoped.isEmpty
                                      ? '当前选中的 App 都没有通知。\n\n'
                                          '点上面的「全部」可以看其它 App，'
                                          '或去「设置 → 抓取哪些 App」补勾目标 App。'
                                      : _emptyTabText(_tab),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: Colors.grey, height: 1.6),
                                ),
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.all(12),
                              children: [for (final m in visible) _card(m)],
                            ),
                ),
              ],
            ),
    );
  }

  String _emptyTabText(TriageKind kind) {
    switch (kind) {
      case TriageKind.recordable:
        return '没有可补录的付款通知。\n\n'
            '刚付过款却找不到，可能这条通知已被「已过滤」里的规则跳过，'
            '或金额还没被模板认出来（见「无法识别」）。';
      case TriageKind.unparsable:
        return '没有解析不出金额的通知。\n\n'
            '所有通知要么能直接补录，要么已被过滤规则判定为无关。';
      case TriageKind.ignored:
        return '没有被过滤掉的通知。\n\n'
            '给某个 App 加过滤词后，命中这些词的通知会出现在这里。';
    }
  }

  Widget _tabChip(TriageKind kind, String text, Color color) {
    final count = _countOf(kind);
    final selected = _tab == kind;
    return ChoiceChip(
      label: Text('$text $count'),
      selected: selected,
      selectedColor: color.withValues(alpha: 0.15),
      labelStyle: TextStyle(
        fontSize: 12,
        color: selected ? color : Colors.grey.shade700,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      ),
      onSelected: (_) => setState(() => _tab = kind),
    );
  }

  Widget _verdictBadge(TriageKind kind) {
    switch (kind) {
      case TriageKind.recordable:
        return _badge('可补录', Colors.green);
      case TriageKind.unparsable:
        return _badge('无法识别', Colors.orange);
      case TriageKind.ignored:
        return _badge('已过滤', Colors.blueGrey);
    }
  }

  Widget _badge(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 11, color: color, fontWeight: FontWeight.w600)),
      );

  Widget _card(_ScanItem m) {
    final kind = m.triage.kind;
    final reason = m.triage.reason.trim();
    final note = kind == TriageKind.recordable && m.triage.amount != null
        ? '认出金额 RM ${m.triage.amount!.toStringAsFixed(2)}'
        : reason;
    // What the template already pinned, so "认出金额" is not the whole story.
    final preview = kind == TriageKind.recordable ? m.triage.preview : '';
    return Card(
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
                    _label(m.pkg),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                _verdictBadge(kind),
                const SizedBox(width: 8),
                Text(
                  DateFormat('MM-dd HH:mm')
                      .format(DateTime.fromMillisecondsSinceEpoch(m.time)),
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (m.title.isNotEmpty)
              Text(m.title, style: const TextStyle(fontSize: 13)),
            Text(m.text,
                style: const TextStyle(fontSize: 12, color: Colors.black54)),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(
                    kind == TriageKind.recordable
                        ? Icons.check_circle_outline
                        : kind == TriageKind.ignored
                            ? Icons.filter_alt_off_outlined
                            : Icons.help_outline,
                    size: 14,
                    color: Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(note,
                        style: const TextStyle(
                            fontSize: 11, color: Colors.grey)),
                  ),
                ],
              ),
            ],
            if (preview.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.label_outline, size: 14, color: Colors.grey),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text('模板认出：$preview',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.grey)),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (kind == TriageKind.recordable)
                  FilledButton.icon(
                    onPressed: () => _importOne(m),
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('补录'),
                  ),
                if (kind == TriageKind.ignored)
                  FilledButton.tonalIcon(
                    onPressed: () => _importOne(m, force: true),
                    icon: const Icon(Icons.playlist_add_check, size: 18),
                    label: const Text('仍然补录'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _makeTemplate(m),
                  icon: const Icon(Icons.rule, size: 18),
                  label: Text(kind == TriageKind.unparsable ? '建模板' : '改模板'),
                ),
                TextButton.icon(
                  onPressed: () => _addFilterWord(m),
                  icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                  label: const Text('加过滤词'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
