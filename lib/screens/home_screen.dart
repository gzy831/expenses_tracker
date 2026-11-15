import 'package:flutter/material.dart';

import '../db/expense_repository.dart';
import '../services/notification_listener.dart';
import 'expense_list_screen.dart';
import 'income_screen.dart';
import 'settings_screen.dart';
import 'stats_screen.dart';

/// Root scaffold with bottom navigation across the main tabs.
///
/// Also the place that re-checks notification access: an APK update often
/// unbinds the listener (Samsung especially), and capture silently stops until
/// the user re-enables it. We detect that on every resume and offer a one-tap
/// shortcut to the system page instead of waiting for a missed payment.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _index = 0;
  bool _listenerMissing = false;
  bool _bannerShown = false;
  bool _dialogShown = false;
  int _rebindTries = 3;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Initialize database + start notification listening once.
    ExpenseRepository.instance.init();
    _checkListener();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkListener();
  }

  Future<void> _checkListener({bool forcePrompt = false}) async {
    final enabled = await NotificationListenerBridge.listenerEnabled();
    var connected =
        enabled ? await NotificationListenerBridge.listenerConnected() : false;

    // After an app update the permission still reads "allowed" but the OS has
    // unbound the service, so nothing is captured until the user toggles it.
    // Ask the system to rebind first; only prompt if that did not work.
    if (enabled && !connected) {
      // A single rebind request often lands before the OS finishes boot/user
      // unlock; retry twice with a short gap before bothering the user.
      for (var attempt = 0; attempt < 3 && !connected; attempt++) {
        _rebindTries = attempt + 1;
        await NotificationListenerBridge.requestRebind();
        await Future<void>.delayed(const Duration(milliseconds: 700));
        connected = await NotificationListenerBridge.listenerConnected();
      }
    }

    if (!mounted) return;
    final missing = !enabled || !connected;
    setState(() => _listenerMissing = missing);

    if (!missing) {
      _dialogShown = false;
      return;
    }

    if (!_dialogShown || forcePrompt) {
      _dialogShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showListenerDialog(enabled: enabled);
      });
    }
    if (!_bannerShown) {
      _bannerShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_listenerMissing) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 12),
            content: const Text('通知读取未连接，记账不会自动触发'),
            action: SnackBarAction(
              label: '去开启',
              onPressed: () => NotificationListenerBridge.openListenerSettings(),
            ),
          ),
        );
      });
    }
  }

  /// Blocking prompt shown on every launch while the listener is not bound.
  Future<void> _showListenerDialog({required bool enabled}) async {
    final stillAllowed = enabled;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        title: const Text('先确认通知读取已连接'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              stillAllowed
                  ? '系统里的开关还显示「允许」，但安装/更新后 Android 会把监听解绑，'
                      '所以新通知收不到。App 已经自动尝试重新绑定 ${_rebindTries} 次，'
                      '仍没连上——请在系统设置里把本 App 的开关关掉、再打开一次。'
                  : 'App 需要「通知使用权」才能自动读取付款通知。请在系统设置里为本 App 打开开关。',
              style: const TextStyle(height: 1.5),
            ),
            const SizedBox(height: 10),
            const Text(
              '路径：设置 → 通知 → 通知使用权（部分机型在「特殊应用权限」里）',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await NotificationListenerBridge.openListenerSettings();
            },
            child: const Text('打开设置'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          if (_listenerMissing) _listenerBanner(),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: const [
                ExpenseListScreen(),
                IncomeScreen(),
                StatsScreen(),
                SettingsScreen(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.receipt_long), label: '记录'),
          NavigationDestination(
              icon: Icon(Icons.savings_outlined),
              selectedIcon: Icon(Icons.savings),
              label: '收入'),
          NavigationDestination(
              icon: Icon(Icons.pie_chart_outline),
              selectedIcon: Icon(Icons.pie_chart),
              label: '统计'),
          NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: '设置'),
        ],
      ),
    );
  }

  Widget _listenerBanner() {
    return Material(
      color: Colors.orange.shade50,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
          child: Row(
            children: [
              const Icon(Icons.notifications_off, size: 18, color: Colors.orange),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '通知读取未连接，新通知不会自动记账',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: () async {
                  await NotificationListenerBridge.openListenerSettings();
                  // The switch happens in the system UI; re-check on return.
                  _checkListener();
                },
                child: const Text('开启'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
