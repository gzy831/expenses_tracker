import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../db/expense_repository.dart';
import '../services/settings_store.dart';
import '../widgets/category_style.dart';

class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  final _repo = ExpenseRepository.instance;
  Map<String, double> _catTotals = {};
  Map<String, double> _subTotals = {};
  Map<String, double> _personTotals = {};
  List<MonthlyTotal> _monthly = [];
  Map<int, double> _daily = {};
  double _monthTotal = 0;
  double _myTotal = 0;
  String _myName = '我';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    _repo.addListener(_load);
  }

  @override
  void dispose() {
    _repo.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, 1);
    final end = DateTime(now.year, now.month + 1, 1);

    final cat = await _repo.categoryTotals(now);
    final monthly = await _repo.monthlyTotals(6);
    final daily = await _repo.dailyTotals(now);
    final total = await _repo.monthTotal(now);
    final payer = await SettingsStore.getDefaultPayer();
    final myName = payer.trim().isEmpty ? '我' : payer.trim();
    final monthExpenses = await _repo
        .expensesBetween(start.millisecondsSinceEpoch, end.millisecondsSinceEpoch);

    // Sub-category totals and per-person shares from this month's records.
    final subs = <String, double>{};
    final persons = <String, double>{};
    var myTotal = 0.0;
    for (final e in monthExpenses) {
      subs[e.categoryLabel] = (subs[e.categoryLabel] ?? 0) + e.amount;
      // Same definition as the list screen's "其中我承担", so the two screens
      // can never disagree: sum of this record's own payer share.
      myTotal += e.myShare;
      for (final entry in e.personShares().entries) {
        persons[entry.key] = (persons[entry.key] ?? 0) + entry.value;
      }
    }

    if (!mounted) return;
    setState(() {
      _catTotals = cat;
      _subTotals = subs;
      _personTotals = persons;
      _monthly = monthly;
      _daily = daily;
      _monthTotal = total;
      _myTotal = myTotal;
      _myName = myName;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final myShare = _myTotal;
    return Scaffold(
      appBar: AppBar(title: const Text('统计')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [scheme.primary, scheme.tertiary],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${DateTime.now().month}月 已花',
                            style: TextStyle(
                                color: scheme.onPrimary, fontSize: 14)),
                        const SizedBox(height: 6),
                        Text('RM ${_monthTotal.toStringAsFixed(2)}',
                            style: TextStyle(
                                color: scheme.onPrimary,
                                fontSize: 30,
                                fontWeight: FontWeight.bold)),
                        if (_personTotals.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            '我承担 RM ${myShare.toStringAsFixed(2)}',
                            style: TextStyle(
                                color: scheme.onPrimary.withValues(alpha: 0.85),
                                fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _SectionCard(
                    title: '本月按人分摊',
                    child: _personTotals.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('本月暂无数据',
                                style: TextStyle(color: Colors.grey)))
                        : _buildPersons(),
                  ),
                  const SizedBox(height: 16),
                  _SectionCard(
                    title: '本月分类占比',
                    child: _catTotals.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('本月暂无数据',
                                style: TextStyle(color: Colors.grey)))
                        : _buildPie(),
                  ),
                  if (_subTotals.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _SectionCard(
                      title: '分类明细（大类·子分类）',
                      child: _buildSubList(),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _SectionCard(
                    title: '近 6 个月开销',
                    child: SizedBox(height: 220, child: _buildBar()),
                  ),
                  const SizedBox(height: 16),
                  _SectionCard(
                    title: '本月每日趋势',
                    child: SizedBox(
                      height: 180,
                      child: _daily.isEmpty
                          ? const Center(
                              child: Text('本月暂无数据',
                                  style: TextStyle(color: Colors.grey)))
                          : _buildLine(),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  /// Show the configured default payer as "我" so the bar reads naturally.
  String _personLabel(String key) =>
      (_myName.isNotEmpty && key == _myName) ? '我' : key;

  Widget _buildPersons() {
    final entries = _personTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final maxV = entries.first.value;
    return Column(
      children: [
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 12,
                  backgroundColor: personColor(e.key).withValues(alpha: 0.2),
                  child: Text(
                    _personLabel(e.key).isEmpty
                        ? '?'
                        : _personLabel(e.key).characters.first,
                    style: TextStyle(
                        fontSize: 11, color: personColor(e.key)),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 64,
                  child: Text(_personLabel(e.key),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13)),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: maxV <= 0 ? 0 : e.value / maxV,
                      minHeight: 8,
                      backgroundColor: Colors.grey.withValues(alpha: 0.15),
                      color: personColor(e.key),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text('RM ${e.value.toStringAsFixed(2)}',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSubList() {
    final entries = _subTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      children: [
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 14,
                  color: categoryColor(e.key.split('·').first),
                ),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(e.key,
                        style: const TextStyle(fontSize: 13))),
                Text('RM ${e.value.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildPie() {
    final total = _catTotals.values.fold<double>(0, (a, b) => a + b);
    final sections = _catTotals.entries.map((e) {
      final pct = total == 0 ? 0.0 : e.value / total * 100;
      return PieChartSectionData(
        value: e.value,
        color: categoryColor(e.key),
        title: pct >= 5 ? '${pct.toStringAsFixed(0)}%' : '',
        radius: 60,
        titleStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
      );
    }).toList();

    return Column(
      children: [
        SizedBox(
          height: 180,
          child: PieChart(PieChartData(
            sections: sections,
            centerSpaceRadius: 40,
            sectionsSpace: 2,
          )),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: _catTotals.entries.map((e) {
            return Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                    color: categoryColor(e.key),
                    shape: BoxShape.circle),
              ),
              const SizedBox(width: 4),
              Text('${e.key} ${e.value.toStringAsFixed(0)}',
                  style: const TextStyle(fontSize: 12)),
            ]);
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildBar() {
    final maxV = _monthly.fold<double>(
        0, (m, x) => x.total > m ? x.total : m);
    return BarChart(BarChartData(
      maxY: maxV <= 0 ? 100 : maxV * 1.2,
      barGroups: List.generate(_monthly.length, (i) {
        final m = _monthly[i];
        return BarChartGroupData(
          x: i,
          barRods: [
            BarChartRodData(
              toY: m.total,
              color: Theme.of(context).colorScheme.primary,
              width: 16,
              borderRadius: BorderRadius.circular(4),
            ),
          ],
        );
      }),
      titlesData: FlTitlesData(
        leftTitles: const AxisTitles(
          sideTitles: SideTitles(showTitles: false),
        ),
        topTitles: const AxisTitles(
          sideTitles: SideTitles(showTitles: false),
        ),
        rightTitles: const AxisTitles(
          sideTitles: SideTitles(showTitles: false),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            getTitlesWidget: (v, meta) {
              final i = v.toInt();
              if (i < 0 || i >= _monthly.length) return const SizedBox();
              final m = _monthly[i].month;
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${m.month}月',
                    style: const TextStyle(fontSize: 11)),
              );
            },
          ),
        ),
      ),
      gridData: const FlGridData(show: true, drawVerticalLine: false),
      borderData: FlBorderData(show: false),
    ));
  }

  Widget _buildLine() {
    final days = _daily.keys.toList()..sort();
    final spots = days
        .map((d) => FlSpot(d.toDouble(), _daily[d]!))
        .toList();
    return LineChart(LineChartData(
      minX: 1,
      maxX: DateTime.now().day.toDouble(),
      minY: 0,
      lineBarsData: [
        LineChartBarData(
          spots: spots,
          isCurved: true,
          color: Theme.of(context).colorScheme.tertiary,
          barWidth: 3,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: true,
            color: Theme.of(context)
                .colorScheme
                .tertiary
                .withValues(alpha: 0.15),
          ),
        ),
      ],
      titlesData: const FlTitlesData(
        leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
        topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            interval: 5,
            reservedSize: 24,
          ),
        ),
      ),
      gridData: const FlGridData(show: true, drawVerticalLine: false),
      borderData: FlBorderData(show: false),
    ));
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;
  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}
