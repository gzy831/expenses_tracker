import 'package:flutter/material.dart';

import '../services/parse_template_store.dart';

/// Tap-the-words picker for "filter this app's notifications".
///
/// Same gesture as teaching a template: the notification is shown word by word
/// and the user taps one or more words; those words and everything between them
/// become one phrase. A phrase matches as a substring of `标题 正文`, so
/// 「promo cashback」 only skips that exact wording while 「PARKSON」 skips every
/// PARKSON notice.
///
/// Returns the **complete** keyword list for the app (stored ones minus anything
/// deleted in the dialog, plus everything added), or null when cancelled.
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
  late List<String> _words;
  final Set<int> _selTitle = {};
  final Set<int> _selBody = {};
  final TextEditingController _manual = TextEditingController();

  @override
  void initState() {
    super.initState();
    final seen = <String>{};
    _words = [
      for (final w in widget.existing)
        if (w.trim().isNotEmpty && seen.add(w.trim().toLowerCase())) w.trim()
    ];
  }

  @override
  void dispose() {
    _manual.dispose();
    super.dispose();
  }

  bool _has(String word) =>
      _words.any((e) => e.toLowerCase() == word.trim().toLowerCase());

  void _add(String word) {
    final w = word.trim();
    if (w.isEmpty || _has(w)) return;
    setState(() => _words = [..._words, w]);
  }

  void _remove(String word) {
    setState(() => _words = [
          ..._words.where((e) => e.toLowerCase() != word.trim().toLowerCase())
        ]);
  }

  void _addManual() {
    final raw = _manual.text.trim();
    if (raw.isEmpty) return;
    for (final part in raw.split(RegExp(r'[,，、;；]'))) {
      _add(part);
    }
    _manual.clear();
    setState(() {});
  }

  /// Spans where an existing keyword already occurs in [text].
  List<TextSpanRange> _ranges(String text) {
    final out = <TextSpanRange>[];
    final lower = text.toLowerCase();
    for (final w in _words) {
      final k = w.trim().toLowerCase();
      if (k.isEmpty) continue;
      var i = lower.indexOf(k);
      while (i >= 0) {
        out.add(TextSpanRange(i, i + k.length));
        i = lower.indexOf(k, i + k.length);
      }
    }
    return out;
  }

  /// The phrase covered by the tapped words: first tap to last tap, with the
  /// edge punctuation trimmed and inner whitespace squeezed.
  String _phraseFrom(String text, Set<int> picked) {
    if (picked.isEmpty) return '';
    final toks = ParseTemplateStore.tokenize(text)
        .where((t) => picked.contains(t.start))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    if (toks.isEmpty) return '';
    return text
        .substring(toks.first.start, toks.last.end)
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[\s:,;\-–—]+'), '')
        .replaceAll(RegExp(r'[\s:,;\-–—]+$'), '')
        .trim();
  }

  Widget _panel({
    required String label,
    required String text,
    required Set<int> picked,
  }) {
    if (text.trim().isEmpty) {
      return Text(label == '标题' ? '这条通知没有标题，只有正文可点。' : '没有正文可点。',
          style: const TextStyle(fontSize: 11, color: Colors.grey));
    }
    final tokens = ParseTemplateStore.tokenize(text);
    final ranges = _ranges(text);
    final phrase = _phraseFrom(text, picked);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final t in tokens)
                InkWell(
                  onTap: () => setState(() {
                    if (!picked.remove(t.start)) picked.add(t.start);
                  }),
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                    decoration: BoxDecoration(
                      color: picked.contains(t.start)
                          ? Colors.teal.withValues(alpha: 0.55)
                          : ranges.any((r) => r.containsToken(t))
                              ? Colors.teal.withValues(alpha: 0.2)
                              : Colors.white,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(t.text, style: const TextStyle(fontSize: 13)),
                  ),
                ),
            ],
          ),
        ),
        if (phrase.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text('已选：$phrase',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.teal)),
              ),
              TextButton(
                onPressed: () => setState(picked.clear),
                child: const Text('清空', style: TextStyle(fontSize: 12)),
              ),
              FilledButton.tonalIcon(
                onPressed: () {
                  _add(phrase);
                  setState(picked.clear);
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('加入过滤词', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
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
                '点一个或多个字组成短语，再点「加入过滤词」；标题或正文里出现这个短语，'
                '这个 App 的通知就不再记账。可以一次加多个短语。',
                style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
              ),
              if (widget.title.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                _panel(label: '标题', text: widget.title, picked: _selTitle),
              ],
              const SizedBox(height: 12),
              _panel(label: '正文', text: widget.text, picked: _selBody),
              const SizedBox(height: 12),
              Text('已加 ${_words.length} 个过滤词',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              if (_words.isEmpty)
                const Text('还没有：点上面的词加进来，或在下面手动输入。',
                    style: TextStyle(fontSize: 11, color: Colors.grey))
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final w in _words)
                      InputChip(
                        label: Text(w),
                        visualDensity: VisualDensity.compact,
                        onDeleted: () => _remove(w),
                      ),
                  ],
                ),
              const SizedBox(height: 10),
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
                '注意：别加 RM、to、you 这类每条通知都有的词，否则这个 App 的所有通知都会被跳过。',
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
          onPressed: _words.isEmpty && widget.existing.isEmpty
              ? null
              : () => Navigator.of(context).pop(List<String>.of(_words)),
          child: Text(_words.isEmpty ? '保存（清空）' : '保存（${_words.length} 个）'),
        ),
      ],
    );
  }
}
