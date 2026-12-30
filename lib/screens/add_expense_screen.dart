import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../services/catalog_store.dart';
import '../services/location_service.dart';
import '../services/merchant_classifier.dart';
import '../services/notification_listener.dart';
import '../services/parse_template_store.dart';
import '../services/payment_accounts.dart';
import '../services/payment_method_store.dart';
import '../widgets/payment_account_dialog.dart';
import '../services/place_store.dart';
import '../services/split_calculator.dart';
import '../services/settings_store.dart';
import 'template_edit_screen.dart';

/// Form for adding a new expense or editing an existing one.
/// Returns true from the route when the user saved a record.
class AddExpenseScreen extends StatefulWidget {
  final Expense? expense;

  /// Preselected record type (支出 / 收入 / 还款). Ignored when [expense] is set.
  final String? initialKind;

  const AddExpenseScreen({super.key, this.expense, this.initialKind});

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountCtrl;
  late final TextEditingController _fxCtrl;
  late final TextEditingController _merchantCtrl;
  late final TextEditingController _shopCtrl;
  late final TextEditingController _locationCtrl;
  late final TextEditingController _payerCtrl;
  late final TextEditingController _participantCtrl;
  late final TextEditingController _noteCtrl;
  late final TextEditingController _subCtrl;
  late final TextEditingController _counterpartyCtrl;

  late String _kind;
  late String _category;
  late String _paymentMethod;
  late String _currency;
  late double? _locationLat;
  late double? _locationLng;
  late List<String> _participants;
  /// Whether the payer also shares the bill. Defaults on; the payer chip in
  /// the participant section toggles it off when the payer only fronted money.
  late bool _payerParticipates;
  late DateTime _date;
  late TimeOfDay _time;
  bool _locating = false;

  /// Whether this record keeps an address. Off = the place fields are hidden
  /// and the record saves no location, for payments that have no branch.
  bool _placeEnabled = true;
  final bool _searchingPlace = false;

  /// Runtime catalog (built-in + user additions).
  List<String> _cats = List.of(ExpenseCategory.all);
  Map<String, List<String>> _subMap = {};
  List<String> _knownPeople = [];
  List<String> _paymentOptions = List.of(PaymentMethods.all);

  /// Explicit split groups (empty => 未启用分账).
  late List<SplitGroup> _splits;
  late List<TextEditingController> _splitCtrls;

  /// When true the section amounts are recomputed automatically from the bill
  /// total (even split with cent-level rounding). Turning it off lets the user
  /// type amounts and shows a mismatch warning instead.
  bool _autoSplit = true;

  /// Payer name configured in Settings. It is also the identity used for "我"
  /// inside split groups, so per-person statistics line up with the list screen.
  String _defaultPayer = '';

  bool get _isEdit => widget.expense != null;
  bool get _isForeign => _currency != 'RM';
  bool get _isExpenseKind => _kind == RecordKind.expense;
  bool get _isTransfer => _kind == RecordKind.transfer;
  bool get _isIncome => _kind == RecordKind.income;

  /// Income / repayment rows never carry split groups or a shop location.
  bool get _showSplitSections => _isExpenseKind;
  bool get _showPlaceSections => _isExpenseKind;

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
    _shopCtrl = TextEditingController(text: e?.shop ?? '');
    _locationCtrl = TextEditingController(text: e?.location ?? '');
    _payerCtrl = TextEditingController(text: e?.payer ?? '');
    _participantCtrl = TextEditingController();
    _noteCtrl = TextEditingController(text: e?.note ?? '');
    _subCtrl = TextEditingController(text: e?.subCategory ?? '');
    _counterpartyCtrl = TextEditingController(text: e?.counterparty ?? '');
    _kind = e?.kind ?? widget.initialKind ?? RecordKind.expense;
    _category = ExpenseCategory.safe(e?.category ?? '其他');
    // No built-in fallback: an empty field means "not chosen yet", and the
    // options come only from the accounts the user created in 设置.
    _paymentMethod = (e?.paymentMethod ?? '').trim();
    _locationLat = e?.locationLat;
    _locationLng = e?.locationLng;
    // The row remembers whether it kept an address; the switch shows that
    // state instead of turning itself back on for a record that never had one.
    _placeEnabled = e?.placeEnabled ?? true;
    _participants = List.of(e?.participants ?? const []);
    _payerParticipates = e?.payerParticipates ?? true;
    _splits = (e?.splits ?? const []).map((g) => g.copy()).toList();
    _splitCtrls = _splits
        .map((g) => TextEditingController(text: g.amount.toStringAsFixed(2)))
        .toList();
    _date = DateTime(e?.dateTime.year ?? DateTime.now().year,
        e?.dateTime.month ?? DateTime.now().month,
        e?.dateTime.day ?? DateTime.now().day);
    _time = TimeOfDay.fromDateTime(e?.dateTime ?? DateTime.now());
    _amountCtrl.addListener(_onAmountChanged);
    _loadDefaults();
  }

  Future<void> _loadDefaults() async {
    final payer = await SettingsStore.getDefaultPayer();
    final currency = await SettingsStore.getDefaultCurrency();
    final cats = await CatalogStore.getCategories();
    final subs = await CatalogStore.getSubCategories();
    final people = await CatalogStore.getParticipants();
    final accounts = await PaymentAccountStore.getAll();
    final legacy = await PaymentMethodStore.getMethods();
    if (!mounted) return;
    setState(() {
      _cats = cats;
      _subMap = subs;
      _knownPeople = people;
      // Accounts are the primary source now; legacy flat methods stay
      // selectable so older records keep their original value.
      final fromAccounts = accounts.map((a) => a.display).toList();
      final extras = legacy
          .where((m) => !fromAccounts.contains(m) && !PaymentMethods.all.contains(m))
          .toList();
      _paymentOptions = [...fromAccounts, ...extras];
      if (_paymentMethod.isNotEmpty &&
          !_paymentOptions.contains(_paymentMethod)) {
        // The saved method may be a custom one that was removed later.
        _paymentOptions = [..._paymentOptions, _paymentMethod];
      }
      if (!_cats.contains(_category)) _cats.add(_category);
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
    _amountCtrl.removeListener(_onAmountChanged);
    _amountCtrl.dispose();
    _fxCtrl.dispose();
    _merchantCtrl.dispose();
    _shopCtrl.dispose();
    _locationCtrl.dispose();
    _payerCtrl.dispose();
    _participantCtrl.dispose();
    _noteCtrl.dispose();
    _subCtrl.dispose();
    _counterpartyCtrl.dispose();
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

  /// Everyone available to pick as payer or participant, kept stable across
  /// switches: the configured default payer, remembered people, current
  /// participants and the current payer.
  List<String> get _allPeople {
    final pool = <String>{};
    if (_defaultPayer.isNotEmpty) pool.add(_defaultPayer);
    pool.addAll(_knownPeople);
    pool.addAll(_participants);
    if (_effectivePayer.isNotEmpty) pool.add(_payerName);
    return pool.where((p) => p.trim().isNotEmpty).toList();
  }

  /// People available for split groups: the payer plus every participant.
  List<String> get _peoplePool {
    final pool = <String>[_payerName];
    for (final p in _participants) {
      if (!pool.contains(p)) pool.add(p);
    }
    return pool;
  }

  /// Bill total in RM (the currency split groups are expressed in).
  double get _amountInRM {
    final input = double.tryParse(_amountCtrl.text.trim()) ?? 0;
    if (!_isForeign) return input;
    final fx = double.tryParse(_fxCtrl.text.trim()) ?? 0;
    return input * fx;
  }

  int get _totalCents => (_amountInRM * 100).round();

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
    final merchant = _showPlaceSections
        ? _shopCtrl.text.trim()
        : _merchantCtrl.text.trim();
    if (merchant.isEmpty) {
      _toast(_showPlaceSections ? '请先输入店名' : '请先输入名称');
      return;
    }
    final mc = await MerchantClassifier.classifyFull(merchant);
    if (!mounted) return;
    setState(() {
      _category = mc.category;
      _subCtrl.text = mc.subCategory;
    });
  }

  /// Live location: coordinates + reverse-geocoded address shown right away.
  Future<void> _locate() async {
    setState(() => _locating = true);
    final r = await LocationService.currentWithAddress();
    if (!mounted) return;
    setState(() {
      _locating = false;
      _locationLat = r.lat;
      _locationLng = r.lng;
      if (r.hasCoords && r.address.isNotEmpty) {
        _locationCtrl.text = r.address;
      }
    });
    if (!r.hasCoords) {
      _toast('无法获取位置，请检查定位权限');
    } else if (r.address.isEmpty) {
      _toast('已取到坐标，但地址解析失败（可手动输入或搜索店名）');
    } else {
      _toast('已填入当前地址');
    }
  }

  // ---- Catalog editing ----------------------------------------------------

  Future<void> _addCategoryDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新增分类'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '分类名称',
            hintText: '例如 宠物 / 礼物',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('添加')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await CatalogStore.addCategory(name);
    final cats = await CatalogStore.getCategories();
    final subs = await CatalogStore.getSubCategories();
    if (!mounted) return;
    setState(() {
      _cats = cats;
      _subMap = subs;
      _category = name;
      _subCtrl.text = '';
    });
  }

  Future<void> _addSubCategoryDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('为「$_category」新增子分类'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '子分类名称',
            hintText: '例如 电费 / 咖啡',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('添加')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await CatalogStore.addSubCategory(_category, name);
    final subs = await CatalogStore.getSubCategories();
    if (!mounted) return;
    setState(() {
      _subMap = subs;
      _subCtrl.text = name;
    });
  }

  Future<void> _addPaymentMethodDialog() async {
    final draft = await showPaymentAccountDialog(context);
    if (draft == null) return;
    final acct = await savePaymentAccount(draft);
    if (!mounted) return;
    setState(() {
      if (!_paymentOptions.contains(acct.display)) {
        _paymentOptions = [..._paymentOptions, acct.display];
      }
      _paymentMethod = acct.display;
    });
  }

  void _addParticipant() {    final name = _participantCtrl.text.trim();
    if (name.isEmpty) return;
    // The payer is represented by the payer toggle chip, not a participant row.
    if (name == _payerName) {
      setState(() => _payerParticipates = true);
      _participantCtrl.clear();
      return;
    }
    setState(() {
      if (!_participants.contains(name)) _participants.add(name);
      _participantCtrl.clear();
    });
    // Remember for the next expense too.
    CatalogStore.addParticipant(name);
    if (!_knownPeople.contains(name)) {
      setState(() => _knownPeople = [..._knownPeople, name]);
    }
  }

  void _addExistingPerson(String name) {
    final n = name.trim();
    if (n.isEmpty) return;
    // Tapping the payer's own name from the suggestions just ticks the payer
    // chip back on; it is not stored as a separate participant.
    if (n == _payerName) {
      setState(() => _payerParticipates = true);
      return;
    }
    setState(() {
      if (!_participants.contains(n)) _participants.add(n);
    });
  }

  /// Pick a known person as the payer. The chosen name leaves the participant
  /// list; the previous payer falls back into the participants as a normal
  /// member so nobody disappears. The new payer defaults to also sharing the
  /// bill — untick their chip later if they only fronted the money.
  void _setPayer(String? name) {
    final n = (name ?? '').trim();
    if (n.isEmpty) return;
    final old = _payerCtrl.text.trim();
    setState(() {
      if (old.isNotEmpty && old != n && !_participants.contains(old)) {
        _participants.add(old);
      }
      _payerCtrl.text = n;
      _participants.remove(n);
      _payerParticipates = true;
    });
    CatalogStore.addParticipant(n);
    if (!_knownPeople.contains(n)) {
      setState(() => _knownPeople = [..._knownPeople, n]);
    }
  }

  Future<void> _addPayerDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新增付款人'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入姓名'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('确定')),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    CatalogStore.addParticipant(name);
    if (!_knownPeople.contains(name)) {
      setState(() => _knownPeople = [..._knownPeople, name]);
    }
    _setPayer(name);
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

  // ---- Shop / place picker ------------------------------------------------

  Future<void> _pickPlace() async {
    final chosen = await showModalBottomSheet<PlaceCandidate>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _PlacePickerSheet(
        initialQuery: _shopCtrl.text.trim(),
        lat: _locationLat,
        lng: _locationLng,
      ),
    );
    if (chosen == null) return;
    var address = chosen.address.trim();
    var lat = chosen.lat;
    var lng = chosen.lng;
    if (address.isEmpty && lat != null && lng != null) {
      // The result had coordinates but no formatted address: resolve it rather
      // than leaving the user's current address sitting in the field.
      address = await LocationService.reverseGeocode(lat, lng);
    }
    if (address.isEmpty) address = chosen.name;
    if (!mounted) return;
    setState(() {
      _shopCtrl.text = chosen.name;
      _locationCtrl.text = address;
      _locationLat = lat;
      _locationLng = lng;
    });
    await PlaceStore.upsert(SavedPlace(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      shop: chosen.name,
      address: chosen.address,
      lat: chosen.lat,
      lng: chosen.lng,
    ));
    _toast('已保存店名与地点');
  }

  /// Save the shop / place / category / sub-category currently on the form into
  /// this app's shop list, and apply them straight to the record being edited.
  Future<void> _saveShopToList() async {
    final rawShop = _shopCtrl.text.trim();
    if (rawShop.isEmpty) {
      _toast('先填写店名再存进清单');
      return;
    }
    final result = await showModalBottomSheet<_ShopListSaveResult>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _ShopListSaveSheet(
        initialMatch: rawShop,
        initialName: rawShop,
        initialAddress: _locationCtrl.text.trim(),
        initialCategory: _category,
        initialSub: _subCtrl.text.trim(),
        lat: _locationLat,
        lng: _locationLng,
        cats: _cats,
        subMap: _subMap,
      ),
    );
    if (result == null) return;
    final newShop =
        result.name.trim().isNotEmpty ? result.name.trim() : result.match.trim();
    if (newShop.isEmpty) {
      _toast('店名不能为空');
      return;
    }
    final newAddr = result.address.trim();
    final newCat = result.category.trim();
    final newSub = result.subCategory.trim();
    final pkg = (widget.expense?.sourcePkg ?? '').trim();
    final entry = ShopEntry(
      match: result.match.trim(),
      name: newShop,
      address: newAddr,
      category: newCat,
      subCategory: newSub,
      lat: result.lat ?? _locationLat,
      lng: result.lng ?? _locationLng,
    );
    final inTpl = await ParseTemplateStore.upsertShopEntry(pkg, entry);
    await PlaceStore.upsert(SavedPlace(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      shop: newShop,
      address: newAddr,
      lat: entry.lat,
      lng: entry.lng,
    ));
    if (!mounted) return;
    setState(() {
      _shopCtrl.text = newShop;
      _locationCtrl.text = newAddr;
      if (newCat.isNotEmpty) _category = ExpenseCategory.safe(newCat);
      _subCtrl.text = newSub;
    });
    if (newSub.isNotEmpty) {
      await CatalogStore.addSubCategory(_category, newSub);
      final subs = await CatalogStore.getSubCategories();
      if (mounted) setState(() => _subMap = subs);
    }
    _toast(inTpl
        ? '已存进店名清单，并应用到本条记录'
        : '已保存地点；此 App 还没有模板，店名清单待建模板后生效');
  }

  // ---- Split groups -------------------------------------------------------

  /// Even split with cent-level rounding: base = floor(total/n), the remaining
  /// cents go to the first groups. RM10/3 -> 3.34 / 3.33 / 3.33,
  /// RM20/3 -> 6.67 / 6.67 / 6.66.
  void _redistributeSplits() {
    if (!_autoSplit || _splits.isEmpty) return;
    final shares = SplitCalculator.evenSplit(_totalCents, _splits.length);
    for (var i = 0; i < shares.length; i++) {
      _splits[i].amount = shares[i];
      final text = shares[i].toStringAsFixed(2);
      if (_splitCtrls[i].text != text) _splitCtrls[i].text = text;
    }
  }

  void _onAmountChanged() {
    if (!mounted) return;
    setState(() {
      if (_autoSplit) _redistributeSplits();
    });
  }

  void _toggleSplitEnabled(bool on) {
    setState(() {
      if (on) {
        _splits = [
          SplitGroup(amount: _amountInRM, people: List.of(_peoplePool)),
        ];
        for (final c in _splitCtrls) {
          c.dispose();
        }
        _splitCtrls = [
          TextEditingController(text: _amountInRM.toStringAsFixed(2)),
        ];
        if (_autoSplit) _redistributeSplits();
      } else {
        _splits = [];
        for (final c in _splitCtrls) {
          c.dispose();
        }
        _splitCtrls = [];
      }
    });
  }

  void _addSplit() {
    setState(() {
      _splits.add(SplitGroup(amount: 0, people: List.of(_peoplePool)));
      _splitCtrls.add(TextEditingController(text: ''));
    });
    if (_autoSplit) _redistributeSplits();
  }

  void _removeSplit(int i) {
    setState(() {
      _splits.removeAt(i);
      _splitCtrls.removeAt(i).dispose();
    });
    if (_autoSplit) _redistributeSplits();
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
    final e = widget.expense!;
    final sampleTitle = e.notifyTitle;
    final sample = e.notifyBody;
    if (sample.isEmpty) {
      _toast('这条记录没有原始通知文本');
      return;
    }
    final apps = await NotificationListenerBridge.listLauncherApps();
    final selected = (await SettingsStore.getSupportedPackages()).toSet();
    final list = apps.where((a) => selected.contains(a['package'])).toList();
    if (!mounted) return;
    final pkg = (e.sourcePkg ?? '').trim();
    // One recording template per app: edit the existing one so a new merchant
    // is added to its list instead of wiping what was taught before.
    final pair = await ParseTemplateStore.pairFor(pkg);
    // The rule that actually produced this record may be a generic template
    // stored under another package; opening the editor with only the app's own
    // recording template would show an empty form and hide how the values were
    // taken. Resolve the effective rule first, then fall back.
    final effective = await ParseTemplateStore.findForNotification(
        pkg, sampleTitle, sample);
    final existing = effective ?? pair.$1;
    final existingIgnore = pair.$2;
    final tpl = await Navigator.of(context).push<ParseTemplate>(
      MaterialPageRoute(
        builder: (_) => TemplateEditScreen(
          apps: list,
          existing: existing,
          existingIgnore: existingIgnore,
          initialSample: sample,
          initialTitle: sampleTitle,
          initialPackage: pkg,
        ),
      ),
    );
    if (tpl == null) return;
    await ParseTemplateStore.upsert(tpl);
    _toast('模板已保存，之后的同类通知会按新规则解析');
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    if (_isTransfer && _counterpartyCtrl.text.trim().isEmpty) {
      _toast('还款记录需要填写「还给谁」');
      return;
    }

    // A sub-category the user typed but never saved becomes a permanent option
    // of the current category, so the next record can pick it from the chips.
    final typedSub = _subCtrl.text.trim();
    if (typedSub.isNotEmpty &&
        !(_subMap[_category] ?? const <String>[]).contains(typedSub)) {
      await CatalogStore.addSubCategory(_category, typedSub);
      final subs = await CatalogStore.getSubCategories();
      if (mounted) setState(() => _subMap = subs);
    }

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
      for (final g in _splits) {
        if (g.people.isEmpty) {
          _toast('每个分账组至少选 1 个人');
          return;
        }
      }
      final sum = _splits.fold<double>(0, (s, g) => s + g.amount);
      if (!_autoSplit && (sum - amountInRM).abs() > 0.01) {
        // Manual mode: warn, but let the user save anyway.
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('分账金额与账单不一致'),
            content: Text('分账组合计 RM ${sum.toStringAsFixed(2)}，'
                '账单金额 RM ${amountInRM.toStringAsFixed(2)}。\n'
                '差额 RM ${(amountInRM - sum).toStringAsFixed(2)}。\n'
                '仍然保存吗？（统计会按分账组合计计算）'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('返回修改')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('仍然保存')),
            ],
          ),
        );
        if (ok != true) return;
      }
    }

    final repo = ExpenseRepository.instance;
    final dt = DateTime(_date.year, _date.month, _date.day, _time.hour,
        _time.minute);

    // Transfers keep a fixed category so they never pollute the category pie.
    final categoryToStore = _isTransfer ? '转账' : _category;
    final subToStore = _isTransfer ? '还款' : _subCtrl.text.trim();
    final splitsToStore =
        _isExpenseKind ? _splits.map((g) => g.copy()).toList() : <SplitGroup>[];
    final participantsToStore =
        _isExpenseKind ? List.of(_participants) : <String>[];
    final payerParticipatesToStore =
        _isExpenseKind ? _payerParticipates : true;

    final merchantToStore = _showPlaceSections
        ? _shopCtrl.text.trim()
        : _merchantCtrl.text.trim();

    if (_isEdit) {
      final e = widget.expense!;      e.amount = amountInRM;
      e.merchant = merchantToStore;
      e.shop = _showPlaceSections ? _shopCtrl.text.trim() : '';
      e.category = categoryToStore;
      e.subCategory = subToStore;
      e.note = _noteCtrl.text.trim();
      e.createdAt = dt.millisecondsSinceEpoch;
      e.updatedAt = DateTime.now().millisecondsSinceEpoch;
      e.kind = _kind;
      e.counterparty = _counterpartyCtrl.text.trim();
      e.paymentMethod = _paymentMethod;
      e.placeEnabled = _placeEnabled;
      e.location = _showPlaceSections && _placeEnabled ? _locationText : '';
      e.locationLat = _showPlaceSections && _placeEnabled ? _locationLat : null;
      e.locationLng = _showPlaceSections && _placeEnabled ? _locationLng : null;
      e.payer = _payerCtrl.text.trim();
      e.participants = participantsToStore;
      e.payerParticipates = payerParticipatesToStore;
      e.splits = splitsToStore;
      e.currency = _currency;
      e.currencyAmount = storedCurAmount;
      e.fxRate = storedFx;
      try {
        await repo.update(e);
      } catch (err) {
        if (mounted) _toast('保存失败：$err');
        return;
      }
    } else {
      final expenseForSave = Expense(
        amount: amountInRM,
        merchant: merchantToStore,
        shop: _showPlaceSections ? _shopCtrl.text.trim() : '',
        category: categoryToStore,
        subCategory: subToStore,
        note: _noteCtrl.text.trim(),
        createdAt: dt.millisecondsSinceEpoch,
        kind: _kind,
        counterparty: _counterpartyCtrl.text.trim(),
        paymentMethod: _paymentMethod,
        placeEnabled: _placeEnabled,
        location: _showPlaceSections && _placeEnabled ? _locationText : '',
        locationLat: _showPlaceSections && _placeEnabled ? _locationLat : null,
        locationLng: _showPlaceSections && _placeEnabled ? _locationLng : null,
        payer: _effectivePayer,
        participants: participantsToStore,
        payerParticipates: payerParticipatesToStore,
        splits: splitsToStore,
        currency: _currency,
        currencyAmount: storedCurAmount,
        fxRate: storedFx,
      );
      try {
        await repo.add(expenseForSave);
      } catch (err) {
        if (mounted) _toast('保存失败：$err');
        return;
      }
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
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: RecordKind.expense,
                    label: Text('支出'),
                    icon: Icon(Icons.arrow_upward, size: 16)),
                ButtonSegment(
                    value: RecordKind.income,
                    label: Text('收入'),
                    icon: Icon(Icons.arrow_downward, size: 16)),
                ButtonSegment(
                    value: RecordKind.transfer,
                    label: Text('还款'),
                    icon: Icon(Icons.swap_horiz, size: 16)),
              ],
              selected: {_kind},
              onSelectionChanged: (v) => setState(() {
                final wasTransfer = _isTransfer;
                _kind = v.first;
                if (_isTransfer) {
                  _category = '转账';
                  for (final c in _splitCtrls) {
                    c.dispose();
                  }
                  _splitCtrls = [];
                  _splits = [];
                  _participants = [];
                } else if (wasTransfer && _category == '转账') {
                  // Leaving 还款: don't leave the forced 转账 category behind.
                  _category = '其他';
                }
              }),
            ),
            const SizedBox(height: 8),
            if (_isIncome)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('收入不计入「月总开销」，单独统计并计入净现金流。',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              ),
            if (_isTransfer)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('还款会按账单月份从最早的一笔开始冲抵对方欠款。',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              ),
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
                onChanged: (_) {
                  if (_autoSplit) setState(() => _redistributeSplits());
                },
              ),
            ],
            if (!_showPlaceSections) ...[
            const SizedBox(height: 16),
            TextFormField(
              controller: _merchantCtrl,
              decoration: InputDecoration(
                labelText: _isIncome ? '收入来源' : '还款备注（可选）',
                prefixIcon: Icon(_isIncome
                    ? Icons.savings
                    : (_isTransfer ? Icons.swap_horiz : Icons.storefront)),
                border: const OutlineInputBorder(),
                suffixIcon: const Icon(Icons.auto_fix_high, size: 20),
                helperText: _isIncome
                    ? '谁给的钱/来源，例如 Gaji、客户付款'
                    : '例如 8 月晚餐 AA 还款',
                helperStyle: const TextStyle(fontSize: 11),
                helperMaxLines: 3,
              ),
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
            ),
            ],
            if (_showPlaceSections) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _shopCtrl,
                    decoration: const InputDecoration(
                      labelText: '店名（可选，可多门店）',
                      prefixIcon: Icon(Icons.store_mall_directory),
                      border: OutlineInputBorder(),
                      hintText: '例如 7-Eleven / TNB',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: _searchingPlace ? null : _pickPlace,
                  icon: const Icon(Icons.search),
                  tooltip: '搜索并保存门店地点',
                ),
                IconButton.filledTonal(
                  onPressed: _saveShopToList,
                  icon: const Icon(Icons.bookmark_add_outlined),
                  tooltip: '把店名/地点/分类存进清单',
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _autoCategorize,
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const Text('智能归类'),
              ),
            ),
            ],
            if (!_isTransfer) ...[
            DropdownButtonFormField<String>(
              initialValue: _cats.contains(_category) ? _category : null,
              decoration: InputDecoration(
                labelText: '分类',
                prefixIcon: const Icon(Icons.category),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.add_circle_outline),
                  tooltip: '新增分类',
                  onPressed: _addCategoryDialog,
                ),
              ),
              items: _cats
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (v) => setState(() {
                _category = v!;
                // Sub-category list depends on the top-level category.
                final subs = _subMap[_category] ?? const <String>[];
                if (!subs.contains(_subCtrl.text.trim())) _subCtrl.text = '';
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
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final s in (_subMap[_category] ?? const <String>[]))
                  ActionChip(
                    label: Text(s, style: const TextStyle(fontSize: 12)),
                    onPressed: () => setState(() => _subCtrl.text = s),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 14),
                  label: const Text('新增子分类',
                      style: TextStyle(fontSize: 12)),
                  onPressed: _addSubCategoryDialog,
                ),
              ],
            ),
            ],
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
                initialValue: _paymentOptions.contains(_paymentMethod)
                    ? _paymentMethod
                    : null,
                decoration: InputDecoration(
                  labelText: _isIncome ? '入账账户' : '付款方式',
                  hintText: _isIncome
                      ? '这笔钱进了哪个账户'
                      : '还没选，点右边 ＋ 添加或直接选',
                  prefixIcon: const Icon(Icons.payment),
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.add_circle_outline),
                    tooltip: '新增卡 / 账户',
                    onPressed: _addPaymentMethodDialog,
                  ),
                ),
                items: _paymentOptions
                    .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                    .toList(),
                onChanged: (v) => setState(() => _paymentMethod = v ?? ''),
              ),
            if (_isExpenseKind && _payerName != '我')
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text(
                  '$_payerName 付款：这张卡只作记录，不会从我的账户扣钱',
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ),
            const SizedBox(height: 16),
            if (_showPlaceSections) ...[
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.place, size: 18),
                value: _placeEnabled,
                onChanged: (v) => setState(() {
                  _placeEnabled = v;
                  if (!v) {
                    _locationCtrl.clear();
                    _locationLat = null;
                    _locationLng = null;
                  }
                }),
                title: const Text('记录地址', style: TextStyle(fontSize: 13)),
                subtitle: Text(
                  _placeEnabled ? '可以手填或点定位获取' : '这条记录不存地址',
                  style: const TextStyle(fontSize: 10),
                ),
              ),
            ],
            if (_showPlaceSections && _placeEnabled)
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _locationCtrl,
                      decoration: InputDecoration(
                        labelText: '地点 / 地址',
                        prefixIcon: const Icon(Icons.place),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: '导航（按设置里的默认地图 App）',
                          icon: const Icon(Icons.navigation, size: 20),
                          onPressed: () => LocationService.navigate(
                            query: _locationCtrl.text,
                            lat: _locationLat,
                            lng: _locationLng,
                          ),
                        ),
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
                    tooltip: '获取当前位置并显示地址',
                  ),
                ],
              ),
            if (_showPlaceSections) const SizedBox(height: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _allPeople.contains(_payerName) ? _payerName : null,
                  decoration: InputDecoration(
                    labelText: _isTransfer ? '从（谁付的钱）' : '付款人',
                    prefixIcon: const Icon(Icons.person),
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.add_circle_outline),
                      tooltip: '新增付款人',
                      onPressed: _addPayerDialog,
                    ),
                  ),
                  items: _allPeople
                      .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                      .toList(),
                  onChanged: _setPayer,
                ),
              ],
            ),
            if (_isTransfer) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _counterpartyCtrl,
                decoration: const InputDecoration(
                  labelText: '还给谁（收款方）',
                  prefixIcon: Icon(Icons.person_add_alt),
                  border: OutlineInputBorder(),
                  hintText: '例如 Person1',
                  helperText: '这笔钱会先冲抵该人最早月份的欠款',
                  helperStyle: TextStyle(fontSize: 11),
                  helperMaxLines: 2,
                ),
              ),
            ],
            if (_showSplitSections) ...[
              const SizedBox(height: 16),
              _buildParticipants(),
              const SizedBox(height: 16),
              _buildSplits(),
            ],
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
                  label: const Text('建解析模板'),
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
    final suggestions = _allPeople
        .where((p) =>
            p.trim().isNotEmpty &&
            !_participants.contains(p) &&
            (!_payerParticipates || p != _payerName))
        .toList();
    final sharingCount =
        _participants.length + (_payerParticipates ? 1 : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.group, size: 20),
            const SizedBox(width: 6),
            const Text('参与人', style: TextStyle(fontWeight: FontWeight.w600)),
            if (sharingCount > 0)
              Text('  · 共 $sharingCount 人',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            // The payer chip only stays in the selected row while they share
            // the bill; unticking it drops them back into the suggestion
            // list below, just like every other candidate.
            if (_payerName.isNotEmpty && _payerParticipates)
              ChoiceChip(
                label: Text(_payerName),
                selected: true,
                onSelected: (v) => setState(() => _payerParticipates = v),
              ),
            for (var i = 0; i < _participants.length; i++)
              InputChip(
                label: Text(_participants[i]),
                onDeleted: () => _removeParticipant(i),
              ),
          ],
        ),
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final p in suggestions)
                ActionChip(
                  avatar: const Icon(Icons.add, size: 14),
                  label: Text(p, style: const TextStyle(fontSize: 12)),
                  onPressed: () => _addExistingPerson(p),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _participantCtrl,
                decoration: const InputDecoration(
                  hintText: '输入参与人姓名（会保存供下次使用）',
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
    final bill = _amountInRM;
    final mismatch = _splits.isNotEmpty && (total - bill).abs() > 0.01;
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
            Switch(
              value: _splits.isNotEmpty,
              onChanged: _toggleSplitEnabled,
            ),
          ],
        ),
        if (_splits.isEmpty)
          const Text(
            '未启用分账：整单按上面选中的参与人平均分摊；付款人可在参与人区取消勾选，只代付不分摊。\n'
            '需要「40 由我和 A 平分、20 由 B 和 C 平分」这种拆法时，打开右上开关。',
            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _autoSplit,
                  title: const Text('自动均分金额',
                      style: TextStyle(fontSize: 13)),
                  subtitle: const Text('按分账组数自动分配，余数补给前面的组',
                      style: TextStyle(fontSize: 11)),
                  onChanged: (v) => setState(() {
                    _autoSplit = v;
                    if (v) _redistributeSplits();
                  }),
                ),
              ),
              TextButton.icon(
                onPressed: _addSplit,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('加组'),
              ),
            ],
          ),
          for (var i = 0; i < _splits.length; i++) _splitCard(i, pool),
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
              '分账组合计 RM ${total.toStringAsFixed(2)}'
              '${mismatch ? ' · 与账单 RM ${bill.toStringAsFixed(2)} 不一致' : '（与账单一致）'}',
              style: TextStyle(
                fontSize: 12,
                color: mismatch
                    ? Colors.redAccent
                    : Theme.of(context).colorScheme.primary,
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
                    enabled: !_autoSplit,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: InputDecoration(
                      labelText: '金额 (RM)',
                      isDense: true,
                      border: const OutlineInputBorder(),
                      helperText: _autoSplit ? '自动计算' : null,
                      helperStyle: const TextStyle(fontSize: 11),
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

/// Bottom sheet: saved places + online search near the current position.
/// Result of the "save to shop list" sheet, mirroring the template editor's
/// shop entry: the match word from the notification, the real name it resolves
/// to, address, category / sub-category and coordinates.
class _ShopListSaveResult {
  final String match;
  final String name;
  final String address;
  final String category;
  final String subCategory;
  final double? lat;
  final double? lng;

  const _ShopListSaveResult({
    required this.match,
    this.name = '',
    this.address = '',
    this.category = '',
    this.subCategory = '',
    this.lat,
    this.lng,
  });
}

/// Shop-list entry editor, identical to the template editor's "加入店名清单"
/// dialog: match word, place search, real name, address, category / sub-
/// category. The only difference from the template flow is that saving here
/// also applies the entry straight to the record being edited.
class _ShopListSaveSheet extends StatefulWidget {
  final String initialMatch;
  final String initialName;
  final String initialAddress;
  final String initialCategory;
  final String initialSub;
  final double? lat;
  final double? lng;
  final List<String> cats;
  final Map<String, List<String>> subMap;

  const _ShopListSaveSheet({
    required this.initialMatch,
    required this.initialName,
    required this.initialAddress,
    required this.initialCategory,
    required this.initialSub,
    required this.cats,
    required this.subMap,
    this.lat,
    this.lng,
  });

  @override
  State<_ShopListSaveSheet> createState() => _ShopListSaveSheetState();
}

class _ShopListSaveSheetState extends State<_ShopListSaveSheet> {
  static const _kNewCategory = '__new_category__';

  late final TextEditingController _match;
  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _sub;
  late final TextEditingController _search;

  late List<String> _cats;
  late Map<String, List<String>> _subMap;
  late String _cat;

  List<PlaceCandidate> _found = [];
  String _stats = '';
  bool _busy = false;
  bool _searched = false;
  double? _lat;
  double? _lng;
  int? _pickedIndex;

  @override
  void initState() {
    super.initState();
    _match = TextEditingController(text: widget.initialMatch);
    _name = TextEditingController(text: widget.initialName);
    _address = TextEditingController(text: widget.initialAddress);
    _sub = TextEditingController(text: widget.initialSub);
    _search = TextEditingController(
        text: [widget.initialMatch, widget.initialAddress]
            .where((e) => e.trim().isNotEmpty)
            .join(' ')
            .trim());
    _cats = List.of(widget.cats);
    _subMap = Map.of(widget.subMap);
    _cat = widget.initialCategory;
    _lat = widget.lat;
    _lng = widget.lng;
    if (_search.text.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runSearch());
    }
  }

  @override
  void dispose() {
    _match.dispose();
    _name.dispose();
    _address.dispose();
    _sub.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<String?> _promptText(String title) async {
    final ctrl = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入名称'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('确定')),
        ],
      ),
    );
    ctrl.dispose();
    return r;
  }

  Future<void> _runSearch() async {
    final q = _search.text.trim();
    if (q.isEmpty) {
      setState(() => _stats = '先填店名或地点再搜');
      return;
    }
    setState(() {
      _busy = true;
      _found = [];
      _pickedIndex = null;
      _stats = '搜索中…';
    });
    final res = await LocationService.searchPlaces(
      q,
      lat: _lat,
      lng: _lng,
      onPartial: (p) {
        if (!mounted) return;
        setState(() {
          _found = p.places;
          _stats = p.stats.isNotEmpty ? p.stats : p.error;
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _searched = true;
      _found = res.places;
      _stats = res.stats.isNotEmpty ? res.stats : res.error;
    });
  }

  Future<void> _addCategory() async {
    final name = await _promptText('新增分类');
    if (name == null || name.isEmpty) return;
    await CatalogStore.addCategory(name);
    final list = await CatalogStore.getCategories();
    final subsOf = await CatalogStore.subsFor(name);
    if (!mounted) return;
    setState(() {
      _cats = list;
      _subMap[name] = subsOf;
      _cat = name;
      _sub.text = '';
    });
  }

  Future<void> _addSubCategory() async {
    final name = await _promptText('新增子分类');
    if (name == null || name.isEmpty) return;
    if (_cat.isEmpty) {
      await CatalogStore.addCategory('其他');
      final list = await CatalogStore.getCategories();
      if (!mounted) return;
      setState(() {
        _cats = list;
        _cat = '其他';
      });
    }
    await CatalogStore.addSubCategory(_cat, name);
    final subsOf = await CatalogStore.subsFor(_cat);
    if (!mounted) return;
    setState(() {
      _subMap[_cat] = subsOf;
      _sub.text = name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final subs = _subMap[_cat] ?? const <String>[];
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('加入店名清单',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            TextField(
              controller: _match,
              decoration: const InputDecoration(
                labelText: '通知里的写法（用来匹配）',
                hintText: 'SUSHIRO 1U',
                helperText: '大小写、空格和「-」不影响匹配',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                      labelText: '搜索（店名 + 地点）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _runSearch(),
                  ),
                ),
                IconButton(
                  tooltip: '搜索',
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.search),
                  onPressed: _busy ? null : _runSearch,
                ),
              ],
            ),
            if (_stats.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_stats,
                    style: const TextStyle(fontSize: 10, color: Colors.grey)),
              ),
            if (_found.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < _found.length; i++)
                        ListTile(
                          dense: true,
                          selected: _pickedIndex == i,
                          leading: Icon(
                            _pickedIndex == i
                                ? Icons.check_circle
                                : Icons.place,
                            size: 18,
                            color: Colors.teal,
                          ),
                          title: Text(_found[i].name,
                              style: const TextStyle(fontSize: 13)),
                          subtitle: Text(
                            [
                              if (_found[i].address.isNotEmpty) _found[i].address,
                              if (_found[i].distanceKm != null)
                                '${_found[i].distanceKm!.toStringAsFixed(1)} km',
                            ].join(' · '),
                            style: const TextStyle(fontSize: 10),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => setState(() {
                            _pickedIndex = i;
                            _name.text = _found[i].name;
                            _address.text = _found[i].address.isNotEmpty
                                ? _found[i].address
                                : _found[i].name;
                            _lat = _found[i].lat;
                            _lng = _found[i].lng;
                          }),
                        ),
                    ],
                  ),
                ),
              ),
            if (_searched && _found.isEmpty && !_busy)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('没有搜到，可以直接手填店名和地址。',
                    style: TextStyle(fontSize: 10, color: Colors.grey)),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: '清单里的店名（真实店名）',
                hintText: 'Sushiro 1 Utama',
                helperText: '选上面的结果会自动填；留空就用左侧写法',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _address,
              decoration: const InputDecoration(
                labelText: '地址（选结果自动填，可手改）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _cats.contains(_cat) ? _cat : null,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '分类（可选，可新增）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: [
                for (final c in _cats)
                  DropdownMenuItem(value: c, child: Text(c)),
                const DropdownMenuItem(
                  value: _kNewCategory,
                  child: Text('＋ 新增分类'),
                ),
              ],
              onChanged: (v) async {
                if (v == _kNewCategory) {
                  await _addCategory();
                  return;
                }
                final subsOf = v == null
                    ? <String>[]
                    : await CatalogStore.subsFor(v);
                if (!mounted) return;
                setState(() {
                  _cat = v ?? '';
                  _subMap[_cat] = subsOf;
                });
              },
            ),
            if (subs.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [
                  for (final x in subs)
                    ChoiceChip(
                      label: Text(x, style: const TextStyle(fontSize: 11)),
                      selected: _sub.text == x,
                      onSelected: (_) => setState(() => _sub.text = x),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sub,
                    decoration: const InputDecoration(
                      labelText: '子分类（可选，如 午餐 / 咖啡）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '新增子分类',
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  onPressed: _addSubCategory,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    final m = _match.text.trim();
                    if (m.isEmpty) return;
                    Navigator.pop(
                      context,
                      _ShopListSaveResult(
                        match: m,
                        name: _name.text.trim(),
                        address: _address.text.trim(),
                        category: _cat,
                        subCategory: _sub.text.trim(),
                        lat: _lat,
                        lng: _lng,
                      ),
                    );
                  },
                  child: const Text('加入清单'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PlacePickerSheet extends StatefulWidget {
  final String initialQuery;
  final double? lat;
  final double? lng;
  const _PlacePickerSheet({
    required this.initialQuery,
    this.lat,
    this.lng,
  });

  @override
  State<_PlacePickerSheet> createState() => _PlacePickerSheetState();
}

class _PlacePickerSheetState extends State<_PlacePickerSheet> {
  late final TextEditingController _q;
  List<PlaceCandidate> _saved = [];
  List<PlaceCandidate> _remote = [];
  String _searchError = '';
  String _searchStats = '';
  late final TextEditingController _manualCtrl = TextEditingController();
  bool _searching = false;
  int _searchSeq = 0;
  bool _loadingSaved = true;

  @override
  void initState() {
    super.initState();
    _q = TextEditingController(text: widget.initialQuery);
    _manualCtrl.text = widget.initialQuery;
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final places = await PlaceStore.search(_q.text);
    if (!mounted) return;
    setState(() {
      _saved = places
          .map((p) => PlaceCandidate(
                name: p.shop,
                address: p.address,
                lat: p.lat,
                lng: p.lng,
                saved: true,
              ))
          .toList();
      _loadingSaved = false;
    });
    if (_q.text.trim().isNotEmpty) _searchRemote();
  }

  Future<void> _searchRemote() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _searching = true;
      _searchError = '';
    });
    // Without coordinates every name lookup is unbounded and Overpass cannot
    // run, which is the usual reason a search looks empty: fetch the position
    // first, quietly, then search with it.
    var lat = widget.lat;
    var lng = widget.lng;
    if (lat == null || lng == null) {
      final located = await LocationService.currentWithAddress();
      lat = located.lat;
      lng = located.lng;
    }
    // Render each source as it lands: the system/Photon hits are usually in
    // hand within 1-2s while Overpass can still be finishing.
    final seq = ++_searchSeq;
    final res = await LocationService.searchPlaces(q,
        lat: lat, lng: lng, onPartial: (partial) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _remote = partial.places;
        _searchError = partial.error;
        _searchStats = partial.stats;
      });
    });
    if (!mounted || seq != _searchSeq) return;
    setState(() {
      _remote = res.places;
      _searchError = res.error;
      _searchStats = res.stats;
      _searching = false;
    });
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  const Text('选择门店 / 地点',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _q,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: '输入店名搜索（已保存的会先在下面显示）',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: _searching
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.travel_explore),
                    tooltip: '搜索附近地点',
                    onPressed: _searching ? null : _searchRemote,
                  ),
                ),
                onChanged: (_) => _loadSaved(),
                onSubmitted: (_) => _searchRemote(),
              ),
            ),
            const SizedBox(height: 8),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '选中的店名与地址会一起保存，下次同一家店会自动带出地点；'
                  '同一店名有多家分店时，会让你选择具体那一间。',
                  style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.map_outlined, size: 16),
                    label: const Text('Google 地图搜'),
                    onPressed: () => LocationService.openMap(query: _q.text.trim()),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.navigation_outlined, size: 16),
                    label: const Text('Waze 搜'),
                    onPressed: () => LocationService.openMap(
                        query: _q.text.trim(), app: 'waze'),
                  ),
                ],
              ),
            ),
            const Divider(height: 16),
            Expanded(
              child: _loadingSaved
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      children: [
                        if (_saved.isNotEmpty) ...[
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                            child: Text('已保存的地点',
                                style: TextStyle(
                                    fontSize: 12, color: Colors.grey)),
                          ),
                          for (final c in _saved)
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.place),
                              title: Text(c.name),
                              subtitle: Text(c.address,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis),
                              onTap: () => Navigator.pop(context, c),
                            ),
                        ],
                        if (_remote.isNotEmpty) ...[
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                            child: Text('搜索结果',
                                style: TextStyle(
                                    fontSize: 12, color: Colors.grey)),
                          ),
                          for (final c in _remote)
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.add_location_alt),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(c.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                  ),
                                  if (c.distanceLabel.isNotEmpty)
                                    Text('  ${c.distanceLabel}',
                                        style: const TextStyle(
                                            fontSize: 12, color: Colors.grey)),
                                ],
                              ),
                              subtitle: Text(
                                c.address.isEmpty ? '（无地址，选中后会尝试反查）' : c.address,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: IconButton(
                                tooltip: '导航（按设置里的默认地图 App）',
                                icon: const Icon(Icons.navigation, size: 20),
                                onPressed: () => LocationService.navigate(
                                  query: c.address.isEmpty ? c.name : c.address,
                                  lat: c.lat,
                                  lng: c.lng,
                                ),
                              ),
                              onTap: () => Navigator.pop(context, c),
                            ),
                        ],
                        if (_remote.isNotEmpty && _searchStats.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                            child: Text('来源：$_searchStats',
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.grey)),
                          ),
                        if (_searchError.isNotEmpty && _remote.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_searchError,
                                    style: const TextStyle(
                                        fontSize: 12, color: Colors.red)),
                                TextButton.icon(
                                  icon: const Icon(Icons.refresh, size: 16),
                                  label: const Text('再搜一次'),
                                  onPressed: _searchRemote,
                                ),
                              ],
                            ),
                          ),
                        if (_saved.isEmpty && _remote.isEmpty && _searchError.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(
                              child: Text(
                                '还没有地点。输入店名后点右侧搜索按钮，'
                                '会按当前位置查找附近的门店。',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.grey),
                              ),
                            ),
                          ),
                        const Divider(height: 24),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _manualCtrl,
                                  decoration: const InputDecoration(
                                    labelText: '找不到？直接填地址',
                                    hintText: '例如 Sushiro, 1 Utama',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () {
                                  final v = _manualCtrl.text.trim();
                                  if (v.isEmpty) return;
                                  Navigator.pop(
                                    context,
                                    PlaceCandidate(
                                      name: _q.text.trim().isEmpty
                                          ? v
                                          : _q.text.trim(),
                                      address: v,
                                      source: 'manual',
                                    ),
                                  );
                                },
                                child: const Text('用这个'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
