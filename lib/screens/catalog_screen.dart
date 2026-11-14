import 'package:flutter/material.dart';

import '../models/expense.dart';
import '../services/catalog_store.dart';

/// Manage the runtime catalog: categories, sub-categories and participants.
/// Everything added here shows up immediately in the add/edit expense form.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  List<String> _cats = [];
  Map<String, List<String>> _subs = {};
  List<String> _people = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cats = await CatalogStore.getCategories();
    final subs = await CatalogStore.getSubCategories();
    final people = await CatalogStore.getParticipants();
    if (!mounted) return;
    setState(() {
      _cats = cats;
      _subs = subs;
      _people = people;
      _loading = false;
    });
  }

  Future<String?> _prompt(String title, String label) async {
    final ctrl = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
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
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> _addCategory() async {
    final name = await _prompt('新增分类', '分类名称');
    if (name == null) return;
    await CatalogStore.addCategory(name);
    await _load();
  }

  Future<void> _addSub(String category) async {
    final name = await _prompt('为「$category」新增子分类', '子分类名称');
    if (name == null) return;
    await CatalogStore.addSubCategory(category, name);
    await _load();
  }

  Future<void> _addPerson() async {
    final name = await _prompt('新增参与人', '姓名');
    if (name == null) return;
    await CatalogStore.addParticipant(name);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('分类与参与人'),
          bottom: const TabBar(tabs: [
            Tab(text: '分类 / 子分类'),
            Tab(text: '参与人'),
          ]),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                    children: [
                      const Text(
                        '内置分类保留，这里新增的分类会出现在新建/编辑记录的分类下拉里；'
                        '子分类按分类分组，选择后可在表单里点选。',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey, height: 1.5),
                      ),
                      const SizedBox(height: 8),
                      for (final c in _cats)
                        Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.category, size: 18),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(c,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600)),
                                    ),
                                    if (ExpenseCategory.all.contains(c))
                                      const Text('内置',
                                          style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey))
                                    else
                                      IconButton(
                                        icon: const Icon(
                                            Icons.delete_outline,
                                            size: 18),
                                        tooltip: '删除分类',
                                        onPressed: () async {
                                          await CatalogStore.removeCategory(c);
                                          await _load();
                                        },
                                      ),
                                    IconButton(
                                      icon: const Icon(Icons.add, size: 18),
                                      tooltip: '新增子分类',
                                      onPressed: () => _addSub(c),
                                    ),
                                  ],
                                ),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    for (final s
                                        in (_subs[c] ?? const <String>[]))
                                      Chip(
                                        label: Text(s,
                                            style: const TextStyle(
                                                fontSize: 12)),
                                        onDeleted: () async {
                                          await CatalogStore.removeSubCategory(
                                              c, s);
                                          await _load();
                                        },
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                    children: [
                      const Text(
                        '这里保存的参与人会在记账表单里作为快捷选项，不用每次重新输入。',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey, height: 1.5),
                      ),
                      const SizedBox(height: 8),
                      if (_people.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('还没有参与人，点右下角添加',
                              style: TextStyle(color: Colors.grey)),
                        )
                      else
                        for (final p in _people)
                          ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.person)),
                            title: Text(p),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                await CatalogStore.removeParticipant(p);
                                await _load();
                              },
                            ),
                          ),
                    ],
                  ),
                ],
              ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            final choice = await showModalBottomSheet<String>(
              context: context,
              builder: (ctx) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.category),
                      title: const Text('新增分类'),
                      onTap: () => Navigator.pop(ctx, 'cat'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.subdirectory_arrow_right),
                      title: const Text('新增子分类'),
                      onTap: () => Navigator.pop(ctx, 'sub'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.person_add),
                      title: const Text('新增参与人'),
                      onTap: () => Navigator.pop(ctx, 'person'),
                    ),
                  ],
                ),
              ),
            );
            if (choice == 'cat') {
              await _addCategory();
            } else if (choice == 'person') {
              await _addPerson();
            } else if (choice == 'sub') {
              final cat = await showModalBottomSheet<String>(
                context: context,
                builder: (ctx) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final c in _cats)
                        ListTile(
                          title: Text(c),
                          onTap: () => Navigator.pop(ctx, c),
                        ),
                    ],
                  ),
                ),
              );
              if (cat != null) await _addSub(cat);
            }
          },
          icon: const Icon(Icons.add),
          label: const Text('添加'),
        ),
      ),
    );
  }
}
