import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../services/location_service.dart';
import '../services/merchant_classifier.dart';
import '../services/notification_listener.dart';
import '../services/parse_template_store.dart';
import '../services/settings_store.dart';
import 'template_edit_screen.dart';

/// Form for adding a new expense or editing an existing one.
/// Returns true from the route when the user saved a record.
class AddExpenseScreen extends StatefulWidget {
  final Expense? expense;
  const AddExpenseScreen({super.key, this.expense});

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountCtrl;
  late final TextEditingController _fxCtrl;
  late final TextEditingController _merchantCtrl;
  late final TextEditingController _locationCtrl;
  late final TextEditingController _payerCtrl;
  late final TextEditingController _participantCtrl;
  late final TextEditingController _noteCtrl;
  late final TextEditingController _subCtrl;

  late String _category;
  late String _paymentMethod;
  late String _currency;
  late double? _locationLat;
  late double? _locationLng;
  late List<String> _participants;
  late DateTime _date;
  late TimeOfDay _time;
  bool _locating = false;

  /// Explicit split groups (empty => simple AA over payer + participants).
  late List<SplitGroup> _splits;
  late List<TextEditingController> _splitCtrls;

  /// Payer name configured in Settings. It is also the identity used for "我"
  /// inside split groups, so per-person statistics line up with the list screen.
  String _defaultPayer = '';

  bool get _isEdit => widget.expense != null;
  bool get _isForeign => _currency != 'RM';

  @override
  void initState() {
    super.initState();
    final e = widget.expense;
    _currency = e?.currency ?? 'RM';
    final original = (e != null && e.currencyAmount != null)
        ? e.currencyAmount!
        : e?.amount ?? 0.0;
    _amountCtrl = TextEditingController(
        text: e != null ? original.toStringAsFixed(2) : '');
    _fxCtrl = TextEditingController(
        text: e?.fxRate != null ? e!.fxRate!.toStringAsFixed(4) : '');
    _merchantCtrl = TextEditingController(text: e?.merchant ?? '');
    _locationCtrl = TextEditingController(text: e?.location ?? '');
    _payerCtrl = TextEditingController(text: e?.payer ?? '');
    _participantCtrl = TextEditingController();
    _noteCtrl = TextEditingController(text: e?.note ?? '');
    _subCtrl = TextEditingController(text: e?.subCategory ?? '');
    _category = ExpenseCategory.safe(e?.category ?? '其他');
    _paymentMethod = PaymentMethods.safe(e?.paymentMethod ?? '其他');
    _locationLat = e?.locationLat;
    _locationLng = e?.locationLng;
    _participants = List.of(e?.participants ?? const []);
    _splits = (e?.splits ?? const []).map((g) => g.copy()).toList();
    _splitCtrls = _splits
        .map((g) => TextEditingController(text: g.amount.toStringAsFixed(2)))
        .toList();
    _date = DateTime(e?.dateTime.year ?? DateTime.now().year,
        e?.dateTime.month ?? DateTime.now().month,
        e?.dateTime.day ?? DateTime.now().day);
    _time = TimeOfDay.fromDateTime(e?.dateTime ?? DateTime.now());
    _loadDefaults();
  }

  Future<void> _loadDefaults() async {
    final payer = await SettingsStore.getDefaultPayer();
    final currency = await SettingsStore.getDefaultCurrency();
    if (!mounted) return;
    setState(() {
      _defaultPayer = payer.trim();
      if (_payerCtrl.text.trim().isEmpty && _defaultPayer.isNotEmpty) {
        _payerCtrl.text = _defaultPayer;
      }
      if (_currency == 'RM' && Currencies.options.containsKey(currency)) {
        _currency = currency;
      }
    });
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _fxCtrl.dispose();
    _merchantCtrl.dispose();
    _locationCtrl.dispose();
    _payerCtrl.dispose();
    _participantCtrl.dispose();
    _noteCtrl.dispose();
    _subCtrl.dispose();
    for (final c in _splitCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  String get _currencySymbol => Currencies.options[_currency] ?? _currency;

  /// Payer actually stored on the record: what the user typed, or the default
  /// payer from Settings when the field was left blank.
  String get _effectivePayer {
    final typed = _payerCtrl.text.trim();
    return typed.isEmpty ? _defaultPayer : typed;
  }

  /// Identity of "我" in split groups — must match [_effectivePayer] so the
  /// per-person statistics agree with the list screen.
  String get _payerName => _effectivePayer.isEmpty ? '我' : _effectivePayer;

  /// People available for split groups: the payer plus every participant.
  List<String> get _peoplePool {
    final pool = <String>[_payerName];
    for (final p in _participants) {
      if (!pool.contains(p)) pool.add(p);
    }
    return pool;
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time);
    if (t != null) setState(() => _time = t);
  }

  Future<void> _autoCategorize() async {
    final merchant = _merchantCtrl.text.trim();
    if (merchant.isEmpty) {
      _toast('请先输入商户名称');
      return;
    }
    final mc = await MerchantClassifier.classifyFull(merchant);
    if (!mounted) return;
    setState(() {
      _category = mc.category;
      _subCtrl.text = mc.subCategory;
    });
  }

  Future<void> _locate() async {
    setState(() => _locating = true);
    final (lat, lng) = await LocationService.getCurrent();
    if (!mounted) return;
    setState(() {
      _locating = false;
      _locationLat = lat;
      _locationLng = lng;
    });
    if (lat == null) {
      _toast('无法获取位置，请检查定位权限');
    } else {
      _toast('已记录当前位置（可在地点栏补充文字）');
    }
  }

  void _addParticipant() {
    final name = _participantCtrl.text.trim();
    if (name.isEmpty) return;
    setState(() {
      _participants.add(name);
      _participantCtrl.clear();
    });
  }

  void _removeParticipant(int index) {
    setState(() => _participants.removeAt(index));
  }

  void _toast(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  // ---- Split groups -------------------------------------------------------

  void _addSplit() {
    final g = SplitGroup(amount: 0, people: [_payerName]);
    setState(() {
      _splits.add(g);
      _splitCtrls.add(TextEditingController(text: ''));
    });
  }

  void _removeSplit(int i) {
    setState(() {
      _splits.removeAt(i);
      _splitCtrls.removeAt(i).dispose();
    });
  }

  void _syncSplitAmounts() {
    for (var i = 0; i < _splits.length && i < _splitCtrls.length; i++) {
      _splits[i].amount = double.tryParse(_splitCtrls[i].text.trim()) ?? 0;
    }
  }

  void _toggleSplitPerson(int i, String person) {
    setState(() {
      final people = _splits[i].people;
      if (people.contains(person)) {
        people.remove(person);
      } else {
        people.add(person);
      }
    });
  }

  /// Location text: user-typed address, or the captured coordinates as a
  /// fallback placeholder.
  String get _locationText {
    final t = _locationCtrl.text.trim();
    if (t.isNotEmpty) return t;
    if (_locationLat != null && _locationLng != null) {
      return '(${_locationLat!.toStringAsFixed(5)}, '
          '${_locationLng!.toStringAsFixed(5)})';
    }
    return '';
  }

  Future<void> _createTemplateFromNote() async {
    final e = widget.expense;
    final sample = (e?.rawText ?? '').trim();
    if (sample.isEmpty) {
      _toast('这条记录没有原始通知文本');
      return;
    }
    final apps = await NotificationListenerBridge.listLauncherApps();
    final selected = (await SettingsStore.getSupportedPackages()).toSet();
    final list = apps.where((a) => selected.contains(a['package'])).toList();
    if (!mounted) return;
    final tpl = await Navigator.of(context).push<ParseTemplate>(
      MaterialPageRoute(
        builder: (_) => TemplateEditScreen(
          apps: list,
          initialSample: sample,
          initialPackage: e?.sourcePkg,
        ),
      ),
    );
    if (tpl == null) return;
    final all = await ParseTemplateStore.getAll();
    final idx = all
        .indexWhere((t) => t.package.isNotEmpty && t.package == tpl.package);
    if (idx >= 0) {
      all[idx] = ParseTemplate.fromJson({...tpl.toJson(), 'id': all[idx].id});
    } else {
      all.add(tpl);
    }
    await ParseTemplateStore.saveAll(all);
    _toast('模板已保存，之后的同类通知会按新规则解析');
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final inputAmount = double.parse(_amountCtrl.text.trim());
    double fx = 1.0;
    double? storedFx;
    double? storedCurAmount;
    if (_isForeign) {
      fx = double.parse(_fxCtrl.text.trim());
      storedFx = fx;
      storedCurAmount = inputAmount;
    }
    final amountInRM = _isForeign ? inputAmount * fx : inputAmount;

    _syncSplitAmounts();
    if (_splits.isNotEmpty) {
      final sum = _splits.fold<double>(0, (s, g) => s + g.amount);
      if ((sum - amountInRM).abs() > 0.01) {
        _toast('分账组合计 RM ${sum.toStringAsFixed(2)} '
            '与账单金额 RM ${amountInRM.toStringAsFixed(2)} 不一致');
        return;
      }
      for (final g in _splits) {
        if (g.people.isEmpty) {
          _toast('每个分账组至少选 1 个人');
          return;
        }
      }
    }

    final repo = ExpenseRepository.instance;
    final dt = DateTime(_date.year, _date.month, _date.day, _time.hour,
        _time.minute);

    if (_isEdit) {
      final e = widget.expense!;
      e.amount = amountInRM;
      e.merchant = _merchantCtrl.text.trim();
      e.category = _category;
      e.subCategory = _subCtrl.text.trim();
      e.note = _noteCtrl.text.trim();
      e.createdAt = dt.millisecondsSinceEpoch;
      e.updatedAt = DateTime.now().millisecondsSinceEpoch;
      e.paymentMethod = _paymentMethod;
      e.location = _locationText;
      e.locationLat = _locationLat;
      e.locationLng = _locationLng;
      e.payer = _payerCtrl.text.trim();
      e.participants = List.of(_participants);
      e.splits = _splits.map((g) => g.copy()).toList();
      e.currency = _currency;
      e.currencyAmount = storedCurAmount;
      e.fxRate = storedFx;
      await repo.update(e);
    } else {
      await repo.add(Expense(
        amount: amountInRM,
        merchant: _merchantCtrl.text.trim(),
        category: _category,
        subCategory: _subCtrl.text.trim(),
        note: _noteCtrl.text.trim(),
        createdAt: dt.millisecondsSinceEpoch,
        paymentMethod: _paymentMethod,
        location: _locationText,
        locationLat: _locationLat,
        locationLng: _locationLng,
        payer: _effectivePayer,
        participants: List.of(_participants),
        splits: _splits.map((g) => g.copy()).toList(),
        currency: _currency,
        currencyAmount: storedCurAmount,
        fxRate: storedFx,
      ));
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? '编辑记录' : '添加记录')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _amountCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: InputDecoration(
                      labelText: '金额 ($_currencySymbol)',
                      prefixIcon: const Icon(Icons.attach_money),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (v) {
                      final s = (v ?? '').trim();
                      if (s.isEmpty) return '请输入金额';
                      final n = double.tryParse(s);
                      if (n == null || n <= 0) return '金额格式不正确';
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButton<String>(
                  value: _currency,
                  items: Currencies.options.keys
                      .map((c) =>
                          DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) => setState(() => _currency = v!),
                ),
              ],
            ),
            if (_isForeign) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _fxCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                decoration: InputDecoration(
                  labelText: '1 $_currency = ? RM（汇率）',
                  prefixIcon: const Icon(Icons.currency_exchange),
                  border: const OutlineInputBorder(),
                  helperText: '按此汇率折算到 RM 用于统计汇总',
                ),
                validator: (v) {
                  final s = (v ?? '').trim();
                  if (s.isEmpty) return '请输入对 RM 的汇率';
                  final n = double.tryParse(s);
                  if (n == null || n <= 0) return '汇率格式不正确';
                  return null;
                },
              ),
            ],
            const SizedBox(height: 16),
            TextFormField(
              controller: _merchantCtrl,
              decoration: const InputDecoration(
                labelText: '商户 / 用途',
                prefixIcon: Icon(Icons.storefront),
                border: OutlineInputBorder(),
                suffixIcon: Icon(Icons.auto_fix_high, size: 20),
              ),
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _autoCategorize,
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const Text('智能归类'),
              ),
            ),
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: const InputDecoration(
                labelText: '分类',
                prefixIcon: Icon(Icons.category),
                border: OutlineInputBorder(),
              ),
              items: ExpenseCategory.all
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (v) => setState(() {
                _category = v!;
                // Sub-category list depends on the top-level category.
                if (!ExpenseCategory.subsFor(_category)
                    .contains(_subCtrl.text.trim())) {
                  _subCtrl.text = '';
                }
              }),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _subCtrl,
              decoration: const InputDecoration(
                labelText: '子分类（可选，如 电费 / 咖啡）',
                prefixIcon: Icon(Icons.subdirectory_arrow_right),
                border: OutlineInputBorder(),
              ),
            ),
            if (ExpenseCategory.subsFor(_category).isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final s in ExpenseCategory.subsFor(_category))
                    ActionChip(
                      label: Text(s, style: const TextStyle(fontSize: 12)),
                      onPressed: () => setState(() => _subCtrl.text = s),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _paymentMethod,
              decoration: const InputDecoration(
                labelText: '付款方式',
                prefixIcon: Icon(Icons.payment),
                border: OutlineInputBorder(),
              ),
              items: PaymentMethods.all
                  .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                  .toList(),
              onChanged: (v) => setState(() => _paymentMethod = v!),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _locationCtrl,
                    decoration: const InputDecoration(
                      labelText: '地点',
                      prefixIcon: Icon(Icons.place),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                IconButton.filledTonal(
                  onPressed: _locating ? null : _locate,
                  icon: _locating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.my_location),
                  tooltip: '获取当前位置',
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _payerCtrl,
              decoration: const InputDecoration(
                labelText: '付款人',
                prefixIcon: Icon(Icons.person),
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            _buildParticipants(),
            const SizedBox(height: 16),
            _buildSplits(),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today),
                    label: Text(
                        '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickTime,
                    icon: const Icon(Icons.access_time),
                    label: Text(_time.format(context)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _noteCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: '备注（自动抓取时会填入通知内容）',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            if ((widget.expense?.rawText ?? '').trim().isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _createTemplateFromNote,
                  icon: const Icon(Icons.rule, size: 18),
                  label: const Text('用这条通知新建解析模板'),
                ),
              ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: const Text('保存'),
              style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildParticipants() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.group, size: 20),
            const SizedBox(width: 6),
            const Text('参与人', style: TextStyle(fontWeight: FontWeight.w600)),
            if (_participants.isNotEmpty)
              Text('  · 共 ${_participants.length + 1} 人',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (var i = 0; i < _participants.length; i++)
              InputChip(
                label: Text(_participants[i]),
                onDeleted: () => _removeParticipant(i),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _participantCtrl,
                decoration: const InputDecoration(
                  hintText: '输入参与人姓名（可加多个）',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _addParticipant(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              onPressed: _addParticipant,
              icon: const Icon(Icons.add),
              tooltip: '添加参与人',
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSplits() {
    final pool = _peoplePool;
    final total = _splits.fold<double>(0, (s, g) => s + g.amount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.call_split, size: 20),
            const SizedBox(width: 6),
            const Text('Split bill 分账',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            TextButton.icon(
              onPressed: _addSplit,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('加分账组'),
            ),
          ],
        ),
        if (_splits.isEmpty)
          const Text(
            '未启用分账：整单按「付款人 + 参与人」平均分摊。\n'
            '需要「40 由我和 A 平分、20 由 B 和 C 平分」这种拆法时，点「加分账组」。',
            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
          )
        else ...[
          for (var i = 0; i < _splits.length; i++) _splitCard(i, pool),
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
              '分账组合计 RM ${total.toStringAsFixed(2)}'
              '（需与账单金额一致）',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _splitCard(int i, List<String> pool) {
    final g = _splits[i];
    final per = g.people.isEmpty ? 0.0 : g.amount / g.people.length;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('分账组 ${i + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 20),
                  onPressed: () => _removeSplit(i),
                  tooltip: '删除该组',
                ),
              ],
            ),
            Row(
              children: [
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: _splitCtrls[i],
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: const InputDecoration(
                      labelText: '金额 (RM)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) {
                      _syncSplitAmounts();
                      setState(() {});
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    g.people.isEmpty
                        ? '请选择参与人'
                        : '${g.people.length} 人 · 人均 RM ${per.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 12,
                      color: g.people.isEmpty
                          ? Colors.redAccent
                          : Colors.black54,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final p in pool)
                  FilterChip(
                    label: Text(p, style: const TextStyle(fontSize: 12)),
                    selected: g.people.contains(p),
                    onSelected: (_) => _toggleSplitPerson(i, p),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
