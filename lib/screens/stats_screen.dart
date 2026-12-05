import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../services/debt_book.dart';
import 'settle_screen.dart';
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
  Map<String, double> _payTotals = {};
  List<MonthlyTotal> _monthly = [];
  Map<int, double> _daily = {};
  double _monthTotal = 0;
  double _monthIncome = 0;
  double _myTotal = 0;
  String _myName = '我';
  DebtBook _debt = DebtBook.build(const []);
  List<Expense> _monthExpenses = [];
  String? _personFilter;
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
    final income = await _repo.monthIncome(now);
    final pay = await _repo.paymentTotals(now);
    final payer = await SettingsStore.getDefaultPayer();
    final myName = payer.trim().isEmpty ? '我' : payer.trim();
    final monthExpenses = await _repo
        .expensesBetween(start.millisecondsSinceEpoch, end.millisecondsSinceEpoch);
    final all = await _repo.allForLedger();

    // Sub-category totals and per-person shares from this month's records.
    // Income / repayments are skipped: they are not consumption.
    final subs = <String, double>{};
    final persons = <String, double>{};
    var myTotal = 0.0;
    for (final e in monthExpenses.where((e) => e.isExpense)) {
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
      _payTotals = pay;
      _monthly = monthly;
      _daily = daily;
      _monthTotal = total;
      _monthIncome = income;
      _myTotal = myTotal;
      _myName = myName;
      _debt = DebtBook.build(all);
      _monthExpenses =
          monthExpenses.where((e) => e.isExpense).toList();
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
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            _pill(
                                scheme,
                                '收入 RM ${_monthIncome.toStringAsFixed(2)}'),
                            const SizedBox(width: 8),
                            _pill(
                                scheme,
                                '净现金流 ${(_monthIncome - _monthTotal) < 0 ? '-' : ''}'
                                'RM ${(_monthIncome - _monthTotal).abs().toStringAsFixed(2)}'),
                          ],
                        ),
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
                    title: '欠款明细（谁欠谁 · 按账单月份）',
                    child: _buildDebts(),
                  ),
                  const SizedBox(height: 16),
                  _SectionCard(
                    title: '本月付款方式流水',
                    child: _payTotals.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('本月暂无数据',
                                style: TextStyle(color: Colors.grey)))
                        : _buildPayments(),
                  ),
                  const SizedBox(height: 16),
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

  Widget _pill(ColorScheme scheme, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: scheme.onPrimary.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: TextStyle(color: scheme.onPrimary, fontSize: 11)),
      );

  Widget _buildPayments() {
    final entries = _payTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final maxV = entries.first.value;
    final total = entries.fold<double>(0, (s, e) => s + e.value);
    return Column(
      children: [
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                const Icon(Icons.credit_card, size: 16),
                const SizedBox(width: 8),
                SizedBox(
                  width: 96,
                  child: Text(e.key,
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
                      color: Theme.of(context).colorScheme.primary,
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
        if (entries.length > 1)
          Align(
            alignment: Alignment.centerRight,
            child: Text('合计 RM ${total.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ),
      ],
    );
  }

  /// Who owes whom, with the bill month each leftover amount belongs to and a
  /// per-person filter ("只看某人").
  Future<void> _openSettle() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const SettleScreen()));
    _load();
  }

  Widget _buildDebts() {
    final me = _myName;
    final owedToMe = _debt.owedToMe(me);
    final iOwe = _debt.iOwe(me);
    final people = <String>{...owedToMe.keys, ...iOwe.keys}.toList()
      ..sort();
    if (people.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: Text('暂无欠款。分账产生的他人份额、以及"还款"记录都会出现在这里。',
            style: TextStyle(color: Colors.grey, fontSize: 13)),
      );
    }

    final filter = _personFilter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            ChoiceChip(
              label: const Text('全部', style: TextStyle(fontSize: 12)),
              selected: filter == null,
              onSelected: (_) => setState(() => _personFilter = null),
            ),
            for (final p in people)
              ChoiceChip(
                label: Text(_personLabel(p),
                    style: const TextStyle(fontSize: 12)),
                selected: filter == p,
                onSelected: (_) => setState(() => _personFilter = p),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (filter == null) ...[
          _debtGroup(
            title: '别人欠我（我垫付的部分）',
            data: owedToMe,
            color: Theme.of(context).colorScheme.primary,
            emptyHint: '没有人欠我',
          ),
          const SizedBox(height: 12),
          _debtGroup(
            title: '我欠别人（别人垫付的部分）',
            data: iOwe,
            color: Theme.of(context).colorScheme.tertiary,
            emptyHint: '我不欠别人',
          ),
        ] else ...[
          _personDetail(filter, owedToMe[filter] ?? 0, iOwe[filter] ?? 0),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                '我的净额（应收 − 应付） RM ${_debt.netFor(me).toStringAsFixed(2)}',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(
              onPressed: () => _openSettle(),
              child: const Text('去结算'),
            ),
          ],
        ),
        if (_debt.prepaidBy(me).isNotEmpty) ...[
          const SizedBox(height: 12),
          for (final p in _debt.prepaidBy(me))
            Text(
              '⚠️ 已多付给 ${_personLabel(p.payee)} RM ${p.amount.toStringAsFixed(2)}'
              '（超出欠款，记为预付）',
              style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
            ),
        ],
      ],
    );
  }

  Widget _debtGroup({
    required String title,
    required Map<String, double> data,
    required Color color,
    required String emptyHint,
  }) {
    final entries = data.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 6),
        if (entries.isEmpty)
          Text(emptyHint, style: const TextStyle(fontSize: 13))
        else
          for (final e in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Icon(Icons.person_outline, size: 16, color: color),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Text(_personLabel(e.key),
                          style: const TextStyle(fontSize: 13))),
                  Text('RM ${e.value.toStringAsFixed(2)}',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: color)),
                ],
              ),
            ),
      ],
    );
  }

  /// Detail view for one person: what they still owe by bill month, what I
  /// still owe them by month, and their consumption share this month.
  Widget _personDetail(String person, double owedToMe, double iOwe) {
    // Two clearly separated directions, both narrowed to this person:
    // 该人欠我 (debtor = person, creditor = 我) and 我欠该人 (the reverse).
    final owedByMonth = _debt.byMonthBetween(debtor: person, creditor: _myName);
    final iOweByMonth =
        _debt.byMonthBetween(debtor: _myName, creditor: person);
    final months = <DateTime>{...owedByMonth.keys, ...iOweByMonth.keys}.toList()
      ..sort();
    var consume = 0.0;
    for (final e in _monthExpenses) {
      consume += e.personShares()[person] ?? 0;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('${_personLabel(person)} 的往来',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Text('应收 RM ${owedToMe.toStringAsFixed(2)}'
                ' · 应付 RM ${iOwe.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 12)),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                '净额 ${_debt.netForPerson(_myName, person) >= 0 ? '还欠我' : '我欠他'}'
                ' RM ${_debt.netForPerson(_myName, person).abs().toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _debt.netForPerson(_myName, person) >= 0
                      ? Colors.green.shade700
                      : Colors.red.shade700,
                ),
              ),
            ),
            TextButton(
              onPressed: () => _openSettle(),
              child: const Text('去结算'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (months.isEmpty)
          const Text('已结清，没有未还的月份',
              style: TextStyle(fontSize: 13, color: Colors.grey))
        else
          for (final m in months)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Text('${m.year}年${m.month}月账单',
                      style: const TextStyle(fontSize: 13)),
                  const Spacer(),
                  if (owedByMonth[m] != null)
                    Text('还欠我 RM ${owedByMonth[m]!.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 12, color: Colors.teal)),
                  if (owedByMonth[m] != null && iOweByMonth[m] != null)
                    const Text(' · '),
                  if (iOweByMonth[m] != null)
                    Text('我欠 RM ${iOweByMonth[m]!.toStringAsFixed(2)}',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.orange)),
                ],
              ),
            ),
        const SizedBox(height: 8),
        Text('本月该人消费（按参与人分摊） RM ${consume.toStringAsFixed(2)}',
            style: const TextStyle(fontSize: 12, color: Colors.grey)),
      ],
    );
  }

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
