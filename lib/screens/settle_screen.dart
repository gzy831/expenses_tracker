import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../services/catalog_store.dart';
import '../services/debt_book.dart';
import '../services/payment_accounts.dart';

/// 个人结算：对方还我 / 我还对方，金额可自定义，可指定只冲某个月或某几笔账。
///
/// 一条结算不改变“消费”统计，只做两件事：把某人的欠款冲掉（剩余继续挂账），
/// 以及把钱放进 / 拿出选定的账户。
class SettleScreen extends StatefulWidget {
  const SettleScreen({super.key});

  @override
  State<SettleScreen> createState() => _SettleScreenState();
}

class _SettleScreenState extends State<SettleScreen> {
  final _repo = ExpenseRepository.instance;
  List<Expense> _all = [];
  List<Expense> _settles = [];
  List<PaymentAccount> _accounts = [];
  DebtBook _debt = DebtBook.build(const []);
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    _repo.addListener(_onChanged);
  }

  @override
  void dispose() {
    _repo.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() => _load();

  Future<void> _load() async {
    final all = await _repo.allForLedger();
    final accounts = await PaymentAccountStore.getAll();
    if (!mounted) return;
    setState(() {
      _all = all;
      _settles = all.where((e) => e.isSettle).toList();
      _accounts = accounts;
      _debt = DebtBook.build(all);
      _loading = false;
    });
  }

  /// Everyone who either owes the user or is owed by the user, plus the names
  /// already used in the catalogue so a settlement can name a new person too.
  Future<List<String>> _people() async {
    final names = <String>{...await CatalogStore.getParticipants()};
    for (final it in _debt.items) {
      if (it.creditor == '我' && it.debtor != '我') names.add(it.debtor);
      if (it.debtor == '我' && it.creditor != '我') names.add(it.creditor);
    }
    for (final e in _settles) {
      final other = e.payerName == '我' ? e.counterparty.trim() : e.payerName;
      if (other.isNotEmpty && other != '我') names.add(other);
    }
    names.remove('我');
    final out = names.where((e) => e.trim().isNotEmpty).toList()..sort();
    return out;
  }

  List<MapEntry<String, double>> _netRows() {
    final map = <String, double>{};
    for (final name in <String>{
      ..._debt.owedToMe('我').keys,
      ..._debt.iOwe('我').keys,
    }) {
      final net = _debt.netForPerson('我', name);
      if (net.abs() > 0.004) map[name] = net;
    }
    final rows = map.entries.toList()
      ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    return rows;
  }

  Future<void> _openForm({String? person}) async {
    final people = await _people();
    if (people.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('还没有可以结算的人：先记一条分账消费，或在「分类与参与人」里加参与人。')));
      return;
    }
    if (!mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SettleEditScreen(
          people: people,
          accounts: _accounts,
          allRecords: _all,
          debt: _debt,
          initialPerson: person,
        ),
      ),
    );
    if (saved == true) _load();
  }

  Future<void> _delete(Expense e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条结算？'),
        content: Text('RM ${e.amount.toStringAsFixed(2)} · '
            '${e.payerName == '我' ? '我还 ${e.counterparty}' : '${e.payerName} 还我'}\n'
            '删除后欠款和账户余额都会恢复。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true || e.id == null) return;
    await _repo.delete(e.id!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final netRows = _netRows();
    return Scaffold(
      appBar: AppBar(title: const Text('个人结算')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('每个人的净额',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        const Text(
                          '净额 = 他欠我的 − 我欠他的。别人替你垫付的消费会自动减掉他的欠款。',
                          style: TextStyle(
                              fontSize: 11, color: Colors.grey, height: 1.4),
                        ),
                        const SizedBox(height: 8),
                        if (netRows.isEmpty)
                          const Text('目前没有人欠款或需要我还款。',
                              style:
                                  TextStyle(fontSize: 12, color: Colors.grey))
                        else
                          for (final row in netRows)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(row.key,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                row.value > 0
                                    ? '还欠我 RM ${row.value.toStringAsFixed(2)}'
                                    : '我欠他 RM ${(-row.value).toStringAsFixed(2)}',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: row.value > 0
                                        ? Colors.green.shade700
                                        : Colors.red.shade700),
                              ),
                              trailing: OutlinedButton(
                                onPressed: () => _openForm(person: row.key),
                                child: const Text('结算'),
                              ),
                              onTap: () => _openForm(person: row.key),
                            ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 6),
                  child: Text('结算记录',
                      style: TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                ),
                if (_settles.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('还没有结算记录。点右下角「新增结算」。',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                  )
                else
                  for (final e in _settles)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(
                          e.payerName == '我'
                              ? Icons.call_made
                              : Icons.call_received,
                          color: e.payerName == '我'
                              ? Colors.red.shade400
                              : Colors.green.shade600,
                        ),
                        title: Text(
                          e.payerName == '我'
                              ? '我还 ${e.counterparty.trim()}'
                              : '${e.payerName} 还我',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                        subtitle: Text(
                          [
                            DateFormat('yyyy-MM-dd').format(e.dateTime),
                            if (e.paymentMethod.trim().isNotEmpty)
                              '账户 ${e.paymentMethod.trim()}',
                            '范围 ${e.scope.label}',
                            if (e.note.trim().isNotEmpty) e.note.trim(),
                          ].join(' · '),
                          style: const TextStyle(fontSize: 11, height: 1.4),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'RM ${e.amount.toStringAsFixed(2)}',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            IconButton(
                              tooltip: '删除',
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: () => _delete(e),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : () => _openForm(),
        icon: const Icon(Icons.handshake_outlined),
        label: const Text('新增结算'),
      ),
    );
  }
}

/// The settlement form. Kept as its own page because it carries a lot: person,
/// direction, amount, account, and which debts it clears.
class SettleEditScreen extends StatefulWidget {
  final List<String> people;
  final List<PaymentAccount> accounts;
  final List<Expense> allRecords;
  final DebtBook debt;
  final String? initialPerson;

  const SettleEditScreen({
    super.key,
    required this.people,
    required this.accounts,
    required this.allRecords,
    required this.debt,
    this.initialPerson,
  });

  @override
  State<SettleEditScreen> createState() => _SettleEditScreenState();
}

class _SettleEditScreenState extends State<SettleEditScreen> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  /// 'in' = 对方还我, 'out' = 我还对方.
  String _direction = 'in';
  String? _person;
  String? _account;
  DateTime _date = DateTime.now();

  /// 0 = 全部, 1 = 指定月份, 2 = 指定哪几笔.
  int _scopeMode = 0;
  String _month = ''; // 'yyyy-MM'
  final Set<String> _targetKeys = {}; // "expenseId" per selected share

  bool _amountEdited = false;

  @override
  void initState() {
    super.initState();
    _person = widget.initialPerson ?? (widget.people.isEmpty ? null : widget.people.first);
    _account = widget.accounts.isEmpty ? null : widget.accounts.first.display;
    _applySuggestedAmount();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  double _netFor(String person) => widget.debt.netForPerson('我', person);

  void _applySuggestedAmount() {
    final p = _person;
    if (p == null) return;
    final net = _netFor(p);
    // The balance the user is about to settle, in the direction they chose.
    final suggested =
        _direction == 'in' ? net.clamp(0, double.infinity) : (-net).clamp(0, double.infinity);
    if (!_amountEdited) {
      _amountCtrl.text =
          suggested > 0.004 ? suggested.toStringAsFixed(2) : '';
    }
  }

  /// Bill months that carry debt for the chosen person + direction.
  List<String> _debtMonths() {
    final person = _person;
    if (person == null) return const [];
    final months = <String>{};
    for (final it in widget.debt.items) {
      final matchesDirection = _direction == 'in'
          ? (it.debtor == person && it.creditor == '我')
          : (it.debtor == '我' && it.creditor == person);
      if (!matchesDirection || it.settled) continue;
      months.add(
          '${it.month.year}-${it.month.month.toString().padLeft(2, '0')}');
    }
    final out = months.toList()..sort();
    return out;
  }

  /// This person's shares in real spending records (for pinning a settlement).
  List<Expense> _candidateRecords() {
    final person = _person;
    if (person == null) return const [];
    final out = widget.allRecords.where((e) {
      if (!e.isExpense) return false;
      if (e.personShares()[person] != null) return true;
      return e.payerName == person;
    }).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  SettleScope _buildScope() {
    if (_scopeMode == 1 && _month.isNotEmpty) {
      return SettleScope(month: _month);
    }
    if (_scopeMode == 2 && _targetKeys.isNotEmpty) {
      final targets = <SettleTarget>[];
      for (final key in _targetKeys) {
        final id = int.tryParse(key.split(':').first);
        targets.add(SettleTarget(expenseId: id, person: _person ?? ''));
      }
      return SettleScope(targets: targets);
    }
    return SettleScope.empty;
  }

  Future<void> _save() async {
    final person = _person;
    if (person == null) {
      _toast('先选一个人');
      return;
    }
    final amount =
        double.tryParse(_amountCtrl.text.trim().replaceAll(',', ''));
    if (amount == null || amount <= 0) {
      _toast('填一个大于 0 的结算金额');
      return;
    }
    if (_account == null || _account!.trim().isEmpty) {
      _toast('请选择这笔钱进 / 出哪个账户');
      return;
    }
    final scope = _buildScope();
    await ExpenseRepository.instance.add(Expense(
      amount: amount,
      merchant: '个人结算',
      category: '转账',
      subCategory: '结算',
      note: _noteCtrl.text.trim(),
      createdAt: _date.millisecondsSinceEpoch,
      kind: RecordKind.settle,
      payer: _direction == 'in' ? person : '',
      counterparty: _direction == 'in' ? '我' : person,
      paymentMethod: _account!,
      settleScope: scope.encode(),
    ));
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final months = _debtMonths();
    final candidates = _candidateRecords();
    final person = _person;
    return Scaffold(
      appBar: AppBar(
        title: const Text('新增结算'),
        actions: [
          TextButton(onPressed: () => _save(), child: const Text('保存')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'in', label: Text('对方还我')),
              ButtonSegment(value: 'out', label: Text('我还对方')),
            ],
            selected: <String>{_direction},
            onSelectionChanged: (v) => setState(() {
              _direction = v.first;
              _amountEdited = false;
              _month = '';
              _targetKeys.clear();
              _applySuggestedAmount();
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: widget.people.contains(person) ? person : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '跟谁结算',
              prefixIcon: Icon(Icons.person),
              border: OutlineInputBorder(),
            ),
            items: widget.people
                .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                .toList(),
            onChanged: (v) => setState(() {
              _person = v;
              _amountEdited = false;
              _month = '';
              _targetKeys.clear();
              _applySuggestedAmount();
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amountCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => _amountEdited = true,
            decoration: InputDecoration(
              labelText: '结算金额',
              prefixText: 'RM ',
              border: const OutlineInputBorder(),
              helperText: person == null
                  ? '选人后会自动带出当前净额，可改成任意金额'
                  : '当前净额 RM ${_netFor(person).abs().toStringAsFixed(2)}'
                      '${_netFor(person) >= 0 ? '（对方欠我）' : '（我欠对方）'}'
                      ' · 多付的部分记为预付，少付的继续挂账',
              helperMaxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: widget.accounts.any((a) => a.display == _account)
                ? _account
                : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: _direction == 'in' ? '钱进哪个账户' : '钱从哪个账户出',
              prefixIcon: const Icon(Icons.account_balance_wallet),
              border: const OutlineInputBorder(),
              helperText: widget.accounts.isEmpty
                  ? '还没有账户，先去「付款方式」添加'
                  : '账户余额会同步增加 / 减少',
            ),
            items: widget.accounts
                .map((a) =>
                    DropdownMenuItem(value: a.display, child: Text(a.display)))
                .toList(),
            onChanged: (v) => setState(() => _account = v),
          ),
          const SizedBox(height: 16),
          const Text('这次结算冲抵哪些账',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('全部')),
              ButtonSegment(value: 1, label: Text('某个月')),
              ButtonSegment(value: 2, label: Text('指定记录')),
            ],
            selected: <int>{_scopeMode},
            onSelectionChanged: (v) => setState(() {
              _scopeMode = v.first;
              _month = '';
              _targetKeys.clear();
            }),
          ),
          if (_scopeMode == 1) ...[
            const SizedBox(height: 8),
            if (months.isEmpty)
              const Text('这个人目前没有分月份的欠款。',
                  style: TextStyle(fontSize: 11, color: Colors.grey))
            else
              DropdownButtonFormField<String>(
                initialValue: months.contains(_month) ? _month : null,
                decoration: const InputDecoration(
                  labelText: '账单月份',
                  border: OutlineInputBorder(),
                ),
                items: months
                    .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                    .toList(),
                onChanged: (v) => setState(() => _month = v ?? ''),
              ),
          ],
          if (_scopeMode == 2) ...[
            const SizedBox(height: 8),
            if (candidates.isEmpty)
              const Text('这个人还没有消费记录。',
                  style: TextStyle(fontSize: 11, color: Colors.grey))
            else
              for (final e in candidates)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _targetKeys.contains('${e.id}:${person ?? ''}'),
                  title: Text(
                    '${DateFormat('yyyy-MM-dd').format(e.dateTime)} · '
                    '${e.displayName.isEmpty ? '消费' : e.displayName}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  subtitle: Text(
                    '总额 RM ${e.amount.toStringAsFixed(2)} · '
                    '${person == null ? '' : '${person} 的份额 RM ${(e.personShares()[person] ?? 0).toStringAsFixed(2)}'}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  onChanged: (v) => setState(() {
                    final key = '${e.id}:${person ?? ''}';
                    if (v == true) {
                      _targetKeys.add(key);
                    } else {
                      _targetKeys.remove(key);
                    }
                  }),
                ),
          ],
          const SizedBox(height: 12),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event, size: 18),
            title: Text(DateFormat('yyyy-MM-dd').format(_date),
                style: const TextStyle(fontSize: 13)),
            subtitle: const Text('结算日期', style: TextStyle(fontSize: 11)),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(2000),
                lastDate: DateTime(DateTime.now().year + 5),
              );
              if (picked != null) setState(() => _date = picked);
            },
          ),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: '备注（可选）',
              hintText: '例如 12 月现金结算',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '结算不进入消费统计：它只冲欠款，并让选定账户的余额变动。'
            '金额多于应还的部分作为该人的预付留存；少付的部分继续挂账。',
            style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
