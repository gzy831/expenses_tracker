import 'package:flutter/material.dart';

import '../services/app_filter_store.dart';

/// Tap-the-words picker for "filter this app's notifications".
///
/// Mirrors the way a parse template is taught: every word of the notification
/// is shown and the user taps the ones that should never be recorded again.
/// Several words can be picked at once, and a word that is not in the
/// notification can still be typed.
///
/// Returns the chosen words, or null when the user cancelled.
Future<List<String>?> showFilterWordPicker(
  BuildContext context, {
  required String appLabel,
  required String title,
  required String text,
  required List<String> existing,
}) {
  return showDialog<List<String>>(
    context: context,
    builder: (_) => _FilterWordPicker(
      appLabel: appLabel,
      title: title,
      text: text,
      existing: existing,
    ),
  );
}

class _FilterWordPicker extends StatefulWidget {
  final String appLabel;
  final String title;
  final String text;
  final List<String> existing;

  const _FilterWordPicker({
    required this.appLabel,
    required this.title,
    required this.text,
    required this.existing,
  });

  @override
  State<_FilterWordPicker> createState() => _FilterWordPickerState();
}

class _FilterWordPickerState extends State<_FilterWordPicker> {
  final List<String> _picked = [];
  final TextEditingController _manual = TextEditingController();

  List<String> get _titleWords => AppFilterStore.candidates(
        widget.title,
        '',
        exclude: [...widget.existing, ..._picked],
      );

  List<String> get _bodyWords => AppFilterStore.candidates(
        '',
        widget.text,
        exclude: [...widget.existing, ..._picked],
      );

  @override
  void dispose() {
    _manual.dispose();
    super.dispose();
  }

  bool _pickedContains(String word) =>
      _picked.any((e) => e.toLowerCase() == word.toLowerCase());

  void _toggle(String word) {
    setState(() {
      final idx =
          _picked.indexWhere((e) => e.toLowerCase() == word.toLowerCase());
      if (idx >= 0) {
        _picked.removeAt(idx);
      } else {
        _picked.add(word);
      }
    });
  }

  void _addManual() {
    final raw = _manual.text.trim();
    if (raw.isEmpty) return;
    for (final part in raw.split(RegExp(r'[,，、;；]'))) {
      final w = part.trim();
      if (w.isEmpty) continue;
      if (!_pickedContains(w)) _picked.add(w);
    }
    _manual.clear();
    setState(() {});
  }

  Widget _wordGrid(List<String> words, String emptyHint) {
    if (words.isEmpty) {
      return Text(emptyHint,
          style: const TextStyle(fontSize: 11, color: Colors.grey));
    }
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final w in words)
          InkWell(
            onTap: () => _toggle(w),
            borderRadius: BorderRadius.circular(4),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
              decoration: BoxDecoration(
                color: _pickedContains(w)
                    ? Colors.blueGrey.withValues(alpha: 0.2)
                    : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(w, style: const TextStyle(fontSize: 13)),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final titleWords = _titleWords;
    final bodyWords = _bodyWords;
    return AlertDialog(
      title: Text('给「${widget.appLabel}」加过滤词'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '点一下通知里的词就把它加进来，可以多选（和模板标注一样）。'
                '标题和正文里出现其中任意一个词，这个 App 的通知就不再记账。',
                style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
              ),
              if (widget.title.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('标题',
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                _wordGrid(titleWords, '标题里没有可选的词。'),
              ],
              const SizedBox(height: 12),
              const Text('正文',
                  style:
                      TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              _wordGrid(bodyWords, '正文里没有可选的词，可以在下面手动输入。'),
              if (_picked.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('已选 ${_picked.length} 个',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final w in _picked)
                      InputChip(
                        label: Text(w),
                        onDeleted: () => _toggle(w),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _manual,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: '也可以手动输入，多个用逗号分隔',
                        helperText: '例如 promo、OTP、bill ready；中文词只能手输',
                        helperMaxLines: 2,
                      ),
                      onSubmitted: (_) => _addManual(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: '加入',
                    onPressed: _addManual,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '注意：别选 RM、to、you 这类每条通知都有的词，否则这个 App 的所有通知都会被跳过。',
                style: TextStyle(fontSize: 11, color: Colors.orange, height: 1.4),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消')),
        FilledButton(
          onPressed: _picked.isEmpty
              ? null
              : () => Navigator.of(context).pop(List<String>.of(_picked)),
          child: Text(_picked.isEmpty ? '添加' : '添加 ${_picked.length} 个'),
        ),
      ],
    );
  }
}
