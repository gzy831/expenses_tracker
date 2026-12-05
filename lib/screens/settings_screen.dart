import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../services/export_service.dart';
import '../services/cloud_backup_service.dart';
import '../services/currency_rates.dart';
import '../services/merchant_classifier.dart';
import '../services/notification_listener.dart';
import 'payment_accounts_screen.dart';
import 'settle_screen.dart';
import 'transfer_screen.dart';
import '../services/settings_store.dart';
import 'capture_apps_screen.dart';
import 'catalog_screen.dart';
import 'parse_templates_screen.dart';
import 'pending_screen.dart';
import 'scan_notifications_screen.dart';
import 'app_filters_screen.dart';
import '../services/pending_store.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _state = MethodChannel('expense/state');

  bool? _listenerEnabled;
  bool _listenerConnected = false;
  bool _autoCapture = true;
  List<String> _packages = [];
  bool _onlineClassify = false;
  String _defaultPayer = '';
  String _defaultCurrency = 'RM';
  String _mapApp = 'ask';
  String _placesKey = '';
  Map<String, String> _userMappings = {};
  bool _askBeforeAdd = true;
  int _pendingCount = 0;
  String _cloudAccount = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final enabled = await NotificationListenerBridge.listenerEnabled();
    final connected =
        enabled ? await NotificationListenerBridge.listenerConnected() : false;
    final auto = await SettingsStore.isAutoCapture();
    final pkgs = await SettingsStore.getSupportedPackages();
    final online = await MerchantClassifier.isOnlineEnabled();
    final payer = await SettingsStore.getDefaultPayer();
    final currency = await SettingsStore.getDefaultCurrency();
    final mappings = await MerchantClassifier.getUserMappings();
    final mapApp = await SettingsStore.getMapApp();
    final placesKey = await SettingsStore.getPlacesKey();
    final ask = await SettingsStore.isAskBeforeAdd();
    final pending = await PendingStore.count();
    final account = await CloudBackupService.currentAccount();
    if (!mounted) return;
    setState(() {
      _cloudAccount = account?.email ?? '';
      _listenerEnabled = enabled;
      _listenerConnected = connected;
      _autoCapture = auto;
      _packages = pkgs;
      _onlineClassify = online;
      _defaultPayer = payer;
      _defaultCurrency = currency;
      _userMappings = mappings;
      _askBeforeAdd = ask;
      _mapApp = mapApp;
      _placesKey = placesKey;
      _pendingCount = pending;
    });
  }

  Future<void> _openListenerSettings() async {
    try {
      await _state.invokeMethod('openListenerSettings');
    } catch (_) {
      // Older builds fall back to the system list; nothing else to do.
    }
    // The switch is flipped outside the app, so refresh when coming back.
    // Never await a pending platform call on a disposed page: a rejected
    // channel here would surface as an unhandled error (and a crash on some
    // devices).
    Future.delayed(const Duration(seconds: 2), () async {
      if (!mounted) return;
      try {
        await _recheckAndRebind();
      } catch (_) {}
    });
  }

  /// Re-asks the OS to bind the listener (an app update can leave it unbound).
  Future<void> _recheckAndRebind() async {
    try {
      await NotificationListenerBridge.requestRebind();
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 700));
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已重新检查通知使用权状态')));
    }
  }

  Future<void> _toggleAuto(bool v) async {
    setState(() => _autoCapture = v);
    await SettingsStore.setAutoCapture(v);
  }

  Future<void> _toggleOnline(bool v) async {
    setState(() => _onlineClassify = v);
    await MerchantClassifier.setOnlineEnabled(v);
  }

  Future<void> _export() async {
    final expenses = await ExpenseRepository.instance.getExpenses();
    if (expenses.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('暂无记录可导出')));
      }
      return;
    }
    await ExportService.exportCsv(expenses);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Runs [action] behind a blocking spinner so a slow Drive call never looks
  /// like a dead button.
  Future<T?> _withLoading<T>(String label, Future<T> Function() action) async {
    if (!mounted) return null;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const SizedBox(
                width: 20, height: 20, child: CircularProgressIndicator()),
            const SizedBox(width: 14),
            Expanded(child: Text(label)),
          ],
        ),
      ),
    );
    T? result;
    Object? error;
    try {
      result = await action();
    } catch (e) {
      // Catch Object, not Exception: the Drive layer throws StateError, which
      // is an Error and would otherwise escape as an unhandled crash.
      error = e;
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    if (error != null) {
      _toast('操作失败：${_shortError(error)}');
      return null;
    }
    return result;
  }

  String _shortError(Object err) {
    final s = err.toString();
    return s.length > 160 ? '${s.substring(0, 160)}…' : s;
  }

  Future<void> _googleSignIn() async {
    final account = await _withLoading(
        '正在登录 Google…', () => CloudBackupService.signIn());
    if (account == null) return;
    setState(() => _cloudAccount = account.email);
    _toast('已登录 ${account.email}');
  }

  Future<void> _cloudBackupNow() async {
    final done = await _withLoading(
        '正在备份到 Google Drive…', () => CloudBackupService.upload());
    if (done == null) return;
    _toast('已备份到云端：${done.name}');
  }

  Future<void> _cloudRestore() async {
    final backups = await _withLoading(
        '正在读取云端备份…', () => CloudBackupService.list());
    if (backups == null) return;
    if (backups.isEmpty) {
      _toast('云端还没有备份');
      return;
    }
    if (!mounted) return;
    final picked = await showDialog<CloudBackup>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择要恢复的备份'),
        children: [
          for (final b in backups)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, b),
              child: ListTile(
                leading: const Icon(Icons.restore),
                title: Text(b.name),
                subtitle: Text(
                  '${b.created.toLocal().toString().split('.').first}'
                  '${b.size == null ? '' : ' · ${(b.size! / 1024).toStringAsFixed(0)} KB'}',
                ),
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('覆盖本机数据？'),
        content: Text('将从云端下载「${picked.name}」并覆盖当前全部记录与设置。\n'
            '建议先点一次「立即备份」保留当前状态。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('覆盖恢复')),
        ],
      ),
    );
    if (ok != true) return;

    final count = await _withLoading('正在恢复数据…', () async {
      final payload = await CloudBackupService.download(picked.id);
      return CloudBackupService.restore(payload);
    });
    if (count == null) return;
    ExpenseRepository.instance.refreshAfterRestore();
    await _load();
    _toast('已恢复 $count 条记录');
  }

  Future<void> _editRates() async {
    final rates = await CurrencyRates.all();
    final codes = rates.keys.where((c) => c != 'MYR').toList()..sort();
    final ctrls = <String, TextEditingController>{
      for (final c in codes)
        c: TextEditingController(text: rates[c]!.toString()),
    };
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('货币汇率'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('1 单位外币 = ? RM（只用于把外币折算进统计）',
                    style: TextStyle(fontSize: 11, color: Colors.grey)),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final c in codes)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 60,
                                child: Text(c,
                                    style: const TextStyle(fontSize: 13)),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: ctrls[c],
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  decoration: const InputDecoration(
                                    prefixText: 'RM ',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (saved != true) return;
    for (final c in codes) {
      final v = double.tryParse(ctrls[c]!.text.trim());
      if (v != null && v > 0) await CurrencyRates.setRate(c, v);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('汇率已保存')));
  }

  Future<void> _editDefaults() async {
    final payerCtrl = TextEditingController(text: _defaultPayer);
    String currency = _defaultCurrency;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('记账偏好'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: payerCtrl,
                decoration: const InputDecoration(
                  labelText: '默认付款人',
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: currency,
                decoration: const InputDecoration(
                  labelText: '默认币种',
                  prefixIcon: Icon(Icons.currency_exchange),
                ),
                items: Currencies.options.keys
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setState(() => currency = v!),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('保存')),
          ],
        ),
      ),
    );
    if (saved == true) {
      await SettingsStore.setDefaultPayer(payerCtrl.text.trim());
      await SettingsStore.setDefaultCurrency(currency);
      setState(() {
        _defaultPayer = payerCtrl.text.trim();
        _defaultCurrency = currency;
      });
    }
  }

  Future<void> _manageMappings() async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _MappingSheet(
        mappings: _userMappings,
        onChanged: () async {
          final m = await MerchantClassifier.getUserMappings();
          if (mounted) {
            setState(() => _userMappings = m);
          }
        },
      ),
    );
    if (result == true && mounted) {
      setState(() {});
    }
  }

  Future<void> _manageCaptureApps() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const CaptureAppsScreen()),
    );
    if (changed == true) await _load();
  }

  Future<void> _manageTemplates() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ParseTemplatesScreen()),
    );
  }

  String _mapAppLabel(String v) {
    switch (v) {
      case 'google':
        return '固定用 Google 地图打开';
      case 'waze':
        return '固定用 Waze 打开';
      default:
        return '每次用系统「打开方式」选择（选过并点"始终"后 Android 会记住）';
    }
  }

  Future<void> _editPlacesKey() async {
    final ctrl = TextEditingController(text: _placesKey);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Google Places 密钥'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                labelText: 'API Key',
                hintText: 'AIza…',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '在 Google Cloud 建项目 → 启用 Places API → 建密钥，'
              '并限制为 Android 应用 com.yugan.expense_tracker（含本机签名）。'
              '个人使用每月前 5,000 次文本搜索免费，超出才计费。留空则继续用开源数据。',
              style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('保存')),
        ],
      ),
    );
    if (value == null) return;
    await SettingsStore.setPlacesKey(value);
    setState(() => _placesKey = value.trim());
  }

  Future<void> _pickMapApp() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, label) in const [
              ('ask', '每次询问（系统选择 / 可设为默认）'),
              ('google', 'Google 地图'),
              ('waze', 'Waze'),
            ])
              RadioListTile<String>(
                value: value,
                groupValue: _mapApp,
                title: Text(label),
                onChanged: (v) => Navigator.pop(ctx, v),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    await SettingsStore.setMapApp(chosen);
    setState(() => _mapApp = chosen);
  }

  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _permissionCard(),
            const SizedBox(height: 16),
            SwitchListTile(
              secondary: const Icon(Icons.auto_awesome),
              title: const Text('自动抓取付款通知'),
              subtitle: const Text('关闭后不再自动记录新付款'),
              value: _autoCapture,
              onChanged: _toggleAuto,
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.person),
              title: const Text('记账偏好'),
              subtitle: Text(
                  '默认付款人：${_defaultPayer.isEmpty ? '未设置' : _defaultPayer}（自动抓取时会用它）\n默认币种：$_defaultCurrency'),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: _editDefaults,
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.travel_explore),
              title: const Text('Google Places 密钥（可选）'),
              subtitle: Text(_placesKey.isEmpty
                  ? '未设置：店名搜索用免费开源数据（OpenStreetMap）'
                  : '已设置：店名搜索优先用 Google 的结果'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _editPlacesKey,
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.navigation),
              title: const Text('默认导航 App'),
              subtitle: Text(_mapAppLabel(_mapApp)),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickMapApp,
            ),
            const Divider(),
            SwitchListTile(
              secondary: const Icon(Icons.cloud_sync),
              title: const Text('联网自动归类商户'),
              subtitle: const Text(
                  '本地知识库未覆盖的新商户会尝试联网查询类型（默认建议关闭，离线稳定）'),
              value: _onlineClassify,
              onChanged: _toggleOnline,
            ),
            ListTile(
              leading: const Icon(Icons.store_mall_directory),
              title: const Text('商户归类规则'),
              subtitle: Text(
                  '已自定义 ${_userMappings.length} 条\n内置覆盖 TNB→日常·电费、7-Eleven→购物·日用 等'),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: _manageMappings,
            ),
            const Divider(),
            SwitchListTile(
              secondary: const Icon(Icons.help_outline),
              title: const Text('未匹配模板时先问我'),
              subtitle: const Text(
                  '目标 App 弹出无法自动解析的通知时，先放进「待确认通知」，由你决定记账还是忽略'),
              value: _askBeforeAdd,
              onChanged: (v) async {
                setState(() => _askBeforeAdd = v);
                await SettingsStore.setAskBeforeAdd(v);
              },
            ),
            ListTile(
              leading: Badge(
                isLabelVisible: _pendingCount > 0,
                label: Text('$_pendingCount'),
                child: const Icon(Icons.pending_actions),
              ),
              title: const Text('待确认通知'),
              subtitle: Text(_pendingCount == 0
                  ? '没有等待处理的通知'
                  : '有 $_pendingCount 条通知等待你选择记账或忽略'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const PendingScreen()));
                _load();
              },
            ),
            ListTile(
              leading: const Icon(Icons.manage_search),
              title: const Text('扫描当前通知'),
              subtitle: const Text('把通知栏里还在的付款通知补录进来（补回被跳过的）'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const ScanNotificationsScreen()));
              },
            ),
            ListTile(
              leading: const Icon(Icons.filter_alt_outlined),
              title: const Text('按 App 过滤词'),
              subtitle: const Text('给每个 App 加自己的过滤词（promo、OTP…），命中的通知不记账'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const AppFiltersScreen()));
                _load();
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.category),
              title: const Text('分类与参与人'),
              subtitle: const Text('运行时新增分类 / 子分类 / 参与人，新建与编辑记录都能直接用'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const CatalogScreen()));
                _load();
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.download),
              title: const Text('导出 CSV'),
              subtitle: const Text('把全部记录导出为 CSV 文件'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _export,
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.cloud_upload),
              title: const Text('云端备份（Google Drive）'),
              subtitle: Text(_cloudAccount.isEmpty
                  ? '未登录：登录后可一键备份 / 从云端恢复'
                  : '已登录 $_cloudAccount'),
              trailing: _cloudAccount.isEmpty
                  ? const Icon(Icons.chevron_right)
                  : IconButton(
                      tooltip: '退出登录',
                      icon: const Icon(Icons.logout),
                      onPressed: () async {
                        await CloudBackupService.signOut();
                        setState(() => _cloudAccount = '');
                      },
                    ),
              onTap: _cloudAccount.isEmpty ? _googleSignIn : null,
            ),
            if (_cloudAccount.isNotEmpty) ...[
              ListTile(
                leading: const Icon(Icons.backup),
                title: const Text('立即备份到云端'),
                subtitle: const Text('把全部记录与设置打包上传，云端最多保留 5 份'),
                onTap: _cloudBackupNow,
              ),
              ListTile(
                leading: const Icon(Icons.restore),
                title: const Text('从云端恢复'),
                subtitle: const Text('选择一份备份，覆盖本机记录'),
                onTap: _cloudRestore,
              ),
            ],
            const Divider(),
            ListTile(
              leading: const Icon(Icons.currency_exchange),
              title: const Text('货币汇率（换算成 RM）'),
              subtitle: const Text(
                  '通知里出现外币时按这里的汇率换算成 RM 记账；点进去可改每一档汇率'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _editRates,
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.credit_card),
              title: const Text('付款方式管理'),
              subtitle: const Text(
                  '按类别分组管理：一个类别下可以有多张卡 / 多个钱包；记录表单和解析模板都从这里取账户'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const PaymentAccountsScreen()),
                );
                _load();
              },
            ),
            ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: const Text('账户转账'),
              subtitle: const Text('账户之间搬钱（Maybank → TNG 充值等），只改余额，不算消费'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const TransferScreen()),
                );
                _load();
              },
            ),
            ListTile(
              leading: const Icon(Icons.handshake_outlined),
              title: const Text('个人结算'),
              subtitle: const Text('对方还我 / 我还对方，可指定月份或某几笔账，金额可自定义'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettleScreen()),
                );
                _load();
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.apps),
              title: const Text('抓取哪些 App'),
              subtitle: Text(
                _packages.isEmpty
                    ? '未选择（点此勾选已安装的付款/银行 App）'
                    : '已选 ${_packages.length} 个：'
                        '${_packages.take(3).join('、')}'
                        '${_packages.length > 3 ? ' …' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _manageCaptureApps,
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.code),
              title: const Text('解析模板'),
              subtitle: const Text('自定义从通知原文里提取金额 / 商户的正则规则'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _manageTemplates,
            ),
            const Divider(),
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                '使用说明\n\n'
                '1. 开启「通知使用权」后，凡是你勾选的 App（Touch n Go、Boost、GrabPay、银行 App、Google Pay 等）弹出付款通知时，App 会自动读取金额、币种、商户、付款方式并记录；付款人默认使用「记账偏好」里的默认付款人。\n'
                '2. 在「抓取哪些 App」里勾选要抓取的应用；安卓只能读取系统通知，读不到 App 内部明细，且通知里若没有金额则不会被记录。\n'
                '3. 「解析模板」不用写正则：粘贴一条真实通知，点选哪些字是金额/币种/商户，App 自动生成规则；还能给这个 App 固定分类和子分类，例如 myTNB → 日常·电费。\n'
                '4. 分类是两级的（大类·子分类，如 日常·电费、餐饮·咖啡）；内置知识库会自动归类，也可在「商户归类规则」里自定义到子分类。\n'
                '5. 分账：一条账单可拆成多个分账组，例如 RM60 拆成「RM40 我和 A 平分」+「RM20 B 和 C 平分」；统计页会按人分开显示。\n'
                '6. 非 RM 币种可记录原币金额并手动填汇率，自动折算为 RM 汇总。\n'
                '7. 记录支持付款人、参与人、地点（可实时定位）。\n'
                '8. 「商户/用途」写这笔钱花在谁身上或用来做什么（Grab、电费、房租），它不等于分类；分类是「日常/餐饮/购物」这种统计口径；「店名」是具体门店，用来挂地点，同一家店可以有多家分店。\n'
                '9. 付款方式在「付款方式管理」里维护：每张卡、每个银行账户各建一条（如 Maybank Visa 2607、CIMB 转账），就能分开看每张卡的流水。\n'
                '10. 添加记录时可切换「支出 / 收入 / 还款」：收入单独统计且不计入月总开销，只参与净现金流；还款填「从谁 → 还给谁」，会按账单月份从最早一笔开始冲抵欠款。\n'
                '11. 统计页的「欠款明细」可以看谁欠我、我欠谁、按账单月份还欠多少，也可以只看某一个人的往来与该人消费（按参与人分摊口径）。\n'
                '12. 为保持后台稳定，请在系统设置中为本 App 关闭电池优化。\n'
                '13. 所有数据仅保存在本机，不会上传到任何服务器。',
                style: TextStyle(
                    color: Colors.grey, fontSize: 13, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _permissionCard() {
    final enabled = _listenerEnabled;
    final connected = _listenerConnected;
    final ok = enabled == true && connected;
    final halfOn = enabled == true && !connected;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                    halfOn ? Icons.notifications_off : Icons.notifications_active,
                    color: ok ? Colors.green : Colors.orange),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    enabled == null
                        ? '正在检查权限状态…'
                        : !enabled
                            ? '通知使用权：未开启'
                            : connected
                                ? '通知使用权：已连接，能收到通知'
                                : '通知使用权：开了但没连上',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: '重新检查',
                  onPressed: _load,
                ),
              ],
            ),
            if (!ok) ...[
              const SizedBox(height: 12),
              Text(
                halfOn
                    ? '开关看着是开的，但系统没有真正把监听绑定给本 App（换机、更新、省电模式后常见）。'
                        '把开关关掉再打开一次就能恢复。'
                    : '需要在系统设置中允许本 App 读取通知，才能自动记录付款。',
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _openListenerSettings,
                  icon: const Icon(Icons.settings),
                  label: Text(ok
                      ? '打开通知使用权设置'
                      : halfOn
                          ? '去设置里重新开启'
                          : '去开启通知使用权'),
                ),
                if (ok) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _recheckAndRebind,
                    child: const Text('重新连接'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            const Text('快捷方式直接跳到「本 App 的通知使用权」页面，不用在系统列表里找。',
                style: TextStyle(fontSize: 11, color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}

class _MappingSheet extends StatefulWidget {
  final Map<String, String> mappings;
  final VoidCallback onChanged;
  const _MappingSheet({required this.mappings, required this.onChanged});

  @override
  State<_MappingSheet> createState() => _MappingSheetState();
}

class _MappingSheetState extends State<_MappingSheet> {
  late final TextEditingController _merchantCtrl;
  late final TextEditingController _categoryCtrl;
  late final TextEditingController _subCtrl;
  late Map<String, String> _mappings;

  @override
  void initState() {
    super.initState();
    _merchantCtrl = TextEditingController();
    _categoryCtrl = TextEditingController();
    _subCtrl = TextEditingController();
    _mappings = widget.mappings;
  }

  @override
  void dispose() {
    _merchantCtrl.dispose();
    _categoryCtrl.dispose();
    _subCtrl.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final merchant = _merchantCtrl.text.trim();
    final category = _categoryCtrl.text.trim();
    final sub = _subCtrl.text.trim();
    if (merchant.isEmpty || category.isEmpty) return;
    await MerchantClassifier.setUserMapping(merchant, category, sub);
    setState(() {
      _mappings[merchant.toLowerCase()] =
          sub.isEmpty ? category : '$category|$sub';
      _merchantCtrl.clear();
      _categoryCtrl.clear();
      _subCtrl.clear();
    });
    widget.onChanged();
  }

  /// Renders a stored override ("购物" / "日常|电费") as a readable label.
  String _label(String v) => v.contains('|') ? v.replaceFirst('|', '·') : v;

  Future<void> _remove(String merchant) async {
    await MerchantClassifier.removeUserMapping(merchant);
    setState(() => _mappings.remove(merchant));
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.store_mall_directory, color: scheme.primary),
                  const SizedBox(width: 8),
                  const Text('商户归类规则',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                '按商户名称包含的文字匹配。优先用自定义规则，其次用内置知识库（TNB→日常·电费、7-Eleven→购物·日用 等）。子分类可留空。',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _merchantCtrl,
                      decoration: const InputDecoration(
                        hintText: '商户名（如 myTNB）',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _categoryCtrl,
                      decoration: const InputDecoration(
                        hintText: '大类（如 日常）',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _subCtrl,
                      decoration: const InputDecoration(
                        hintText: '子分类（可选，如 电费）',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed: _add,
                    icon: const Icon(Icons.add),
                    tooltip: '添加规则',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_mappings.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('还没有自定义规则',
                      style: TextStyle(color: Colors.grey)),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final e in _mappings.entries)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.label),
                          title: Text(e.key),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Chip(label: Text(_label(e.value))),
                              IconButton(
                                icon: const Icon(Icons.delete_outline,
                                    size: 20),
                                onPressed: () => _remove(e.key),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
