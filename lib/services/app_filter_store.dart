import 'parse_template_store.dart';

/// Per-app "do not record this" words.
///
/// They are stored as the app's ignore template, so the live notification
/// listener, 待确认通知 and 扫描当前通知 all read exactly the same rule: a
/// notification whose title or body contains one of these words is skipped
/// before anything is parsed. Keeping a single storage means a word added from
/// the scan screen also stops today's new notifications.
class AppFilterStore {
  AppFilterStore._();

  static List<String> _clean(Iterable<String> words) {
    final out = <String>[];
    final seen = <String>{};
    for (final raw in words) {
      final w = raw.trim();
      if (w.isEmpty) continue;
      final key = w.toLowerCase();
      if (!seen.add(key)) continue;
      out.add(w);
    }
    return out;
  }

  /// package -> filter words for every app that has some.
  static Future<Map<String, List<String>>> allByPackage() async {
    final all = await ParseTemplateStore.getAll();
    final map = <String, List<String>>{};
    for (final t in all) {
      if (!t.ignore) continue;
      final pkg = t.package.trim();
      if (pkg.isEmpty || t.ignoreBodyKeywords.isEmpty) continue;
      map.putIfAbsent(pkg, () => []).addAll(t.ignoreBodyKeywords);
    }
    return map;
  }

  /// Words that would filter everything if they were chosen, plus pure
  /// numbers and punctuation: an filter word is matched literally against the
  /// whole notification, so "RM" or "." must never become one.
  static const Set<String> _unusable = {
    'rm', 'myr', 'sgd', 'usd', 'hkd', 'thb', 'idr', 'php', 'vnd', 'cny', 'rmb',
    'eur', 'gbp', 'aud', 'jpy', 'krw', 'brl', 'inr',
  };

  /// Word-like fragments of a notification that make sense as filter words.
  ///
  /// Used by the picker on 扫描当前通知: the user taps the words in the same
  /// way they tap fields on a template, so no typing is needed.
  static List<String> candidates(
    String title,
    String text, {
    Iterable<String> exclude = const [],
  }) {
    final out = <String>[];
    final seen = <String>{};
    final blocked = exclude
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final hasLetter = RegExp(r'[A-Za-z\u4e00-\u9fff]');
    for (final t in ParseTemplateStore.tokenize('$title $text')) {
      final w = t.text.trim();
      if (w.length < 2) continue;
      if (!hasLetter.hasMatch(w)) continue;
      if (RegExp(r'^[0-9.,]+$').hasMatch(w)) continue;
      final key = w.toLowerCase();
      if (_unusable.contains(key)) continue;
      if (blocked.contains(key)) continue;
      if (!seen.add(key)) continue;
      out.add(w);
    }
    return out;
  }

  static Future<List<String>> keywordsFor(String pkg) async {
    final all = await ParseTemplateStore.getAll();
    for (final t in all) {
      if (t.ignore && t.package.trim() == pkg.trim()) {
        return _clean(t.ignoreBodyKeywords);
      }
    }
    return const [];
  }

  /// Replaces the app's filter words. An empty list removes the filter rule
  /// entirely, unless the rule also carries a regex taught in 模板.
  static Future<void> setKeywords(
    String pkg, List<String> words, {
    String label = '',
  }) async {
    final pkgKey = pkg.trim();
    final clean = _clean(words);
    final all = await ParseTemplateStore.getAll();
    final idx =
        all.indexWhere((t) => t.ignore && t.package.trim() == pkgKey);
    if (idx < 0) {
      if (clean.isEmpty) return;
      all.add(ParseTemplate(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        label: label.trim().isEmpty ? pkgKey : label.trim(),
        package: pkgKey,
        ignore: true,
        ignoreBodyKeywords: clean,
      ));
    } else {
      final t = all[idx];
      final updated = t.copyWith(ignoreBodyKeywords: clean);
      final ruleIsEmpty = updated.ignoreBodyKeywords.isEmpty &&
          updated.ignoreTitleKeywords.isEmpty &&
          updated.amountPattern.trim().isEmpty &&
          updated.merchantPattern.trim().isEmpty &&
          updated.shopPattern.trim().isEmpty;
      if (ruleIsEmpty) {
        all.removeAt(idx);
      } else {
        all[idx] = updated;
      }
    }
    await ParseTemplateStore.saveAll(all);
  }

  static Future<void> addWord(
    String pkg,
    String word, {
    String label = '',
  }) async {
    final w = word.trim();
    if (w.isEmpty) return;
    final current = await keywordsFor(pkg);
    await setKeywords(pkg, [...current, w], label: label);
  }

  static Future<void> removeWord(String pkg, String word) async {
    final current = await keywordsFor(pkg);
    await setKeywords(
      pkg,
      current
          .where((e) => e.toLowerCase() != word.trim().toLowerCase())
          .toList(),
    );
  }
}
