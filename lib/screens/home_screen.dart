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

  Future<void> _checkListener() async {
    final enabled = await NotificationListenerBridge.listenerEnabled();
    if (!mounted) return;
    setState(() => _listenerMissing = !enabled);
    if (!enabled && !_bannerShown) {
      _bannerShown = true;
      // Give the first frame a moment so the messenger exists.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_listenerMissing) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 12),
            content: const Text('通知读取权限已关闭，记账不会自动触发'),
            action: SnackBarAction(
              label: '去开启',
              onPressed: () => NotificationListenerBridge.openListenerSettings(),
            ),
          ),
        );
      });
    }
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
                  '通知读取已关闭，新通知不会自动记账',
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
