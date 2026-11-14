/// How a template decides the shop name.
enum ShopRuleMode {
  /// Anchor mode: take the text right after (or before) an anchor word, up to
  /// a stop word or a length cap. "at TRIP.COM KLN 00000 000 with ..." with
  /// anchor "at" and stop word "with" yields "TRIP.COM".
  anchor,

  /// Literal mode: if any trigger word appears, use the configured value.
  /// "TRIP.COM" → "trip 旅行社".
  literal,

  /// Self mode: if any trigger word appears, the matched word itself is the
  /// shop name (no text around it is taken).
  self,
}

/// One shop-name rule stored inside a template.
class ShopRule {
  final ShopRuleMode mode;

  /// Words that must appear for [literal] / [self]; for [anchor] the first
  /// entry is the anchor word.
  final List<String> triggers;

  /// Value written into the record for [literal].
  final String value;

  /// Words that end the captured fragment ([anchor] mode only).
  final List<String> stopWords;

  /// Where to look relative to the anchor: after (default) or before.
  final bool after;

  /// Maximum characters captured in [anchor] mode.
  final int maxChars;

  const ShopRule({
    required this.mode,
    this.triggers = const [],
    this.value = '',
    this.stopWords = const ['with', 'on', 'using', 'via', 'from', 'for'],
    this.after = true,
    this.maxChars = 40,
  });

  bool get isUsable => triggers.any((t) => t.trim().isNotEmpty);

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'triggers': triggers,
        'value': value,
        'stopWords': stopWords,
        'after': after,
        'maxChars': maxChars,
      };

  static ShopRule? fromJson(dynamic j) {
    if (j is! Map) return null;
    final rawMode = (j['mode'] ?? '').toString();
    final mode = ShopRuleMode.values.firstWhere(
      (m) => m.name == rawMode,
      orElse: () => ShopRuleMode.anchor,
    );
    List<String> list(dynamic v) => v is List
        ? v.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    final triggers = list(j['triggers']);
    if (triggers.isEmpty) return null;
    return ShopRule(
      mode: mode,
      triggers: triggers,
      value: (j['value'] ?? '').toString(),
      stopWords: list(j['stopWords']),
      after: j['after'] != false,
      maxChars: (j['maxChars'] as num?)?.toInt() ?? 40,
    );
  }
}

/// Applies [ShopRule]s in a fixed priority order and normalises the result.
class ShopRuleEngine {
  ShopRuleEngine._();

  static String resolve(List<ShopRule> rules, String text) {
    if (text.trim().isEmpty) return '';
    // Priority: literal (explicit rename) > self (matched word) > anchor.
    for (final mode in [
      ShopRuleMode.literal,
      ShopRuleMode.self,
      ShopRuleMode.anchor,
    ]) {
      final hits = rules
          .where((r) => r.mode == mode && r.isUsable)
          .toList()
        ..sort((a, b) => _longestTrigger(b).length - _longestTrigger(a).length);
      for (final rule in hits) {
        final out = _apply(rule, text);
        if (out.isNotEmpty) return out;
      }
    }
    return '';
  }

  static String _longestTrigger(ShopRule r) {
    var best = '';
    for (final t in r.triggers) {
      final s = t.trim();
      if (s.length > best.length) best = s;
    }
    return best;
  }

  static String _apply(ShopRule rule, String text) {
    switch (rule.mode) {
      case ShopRuleMode.literal:
        for (final trigger in rule.triggers) {
          if (_containsWord(text, trigger)) {
            final v = rule.value.trim();
            return v.isEmpty ? trigger.trim() : v;
          }
        }
        return '';
      case ShopRuleMode.self:
        for (final trigger in rule.triggers) {
          final m = _findWord(text, trigger);
          if (m != null) return _tidy(m.group(0) ?? '');
        }
        return '';
      case ShopRuleMode.anchor:
        return _anchor(rule, text);
    }
  }

  static String _anchor(ShopRule rule, String text) {
    final anchor = rule.triggers.first.trim();
    if (anchor.isEmpty) return '';
    final m = _findWord(text, anchor);
    if (m == null) return '';

    int start;
    int limit;
    if (rule.after) {
      start = m.end;
      limit = (start + rule.maxChars).clamp(0, text.length);
    } else {
      start = (m.start - rule.maxChars).clamp(0, text.length);
      limit = m.start;
    }

    var fragment = text.substring(start, limit);
    if (rule.after) {
      fragment = _cutAtStopWord(fragment, rule.stopWords);
    } else {
      // Reading backwards: keep the tail that ends right before the anchor.
      final cut = _cutAtStopWordReversed(fragment, rule.stopWords);
      fragment = cut;
    }
    return _tidy(fragment);
  }

  static String _cutAtStopWord(String s, List<String> stopWords) {
    var end = s.length;
    for (final w in stopWords) {
      final t = w.trim();
      if (t.isEmpty) continue;
      final m = RegExp('\\s+${RegExp.escape(t)}\\b', caseSensitive: false)
          .firstMatch(s);
      if (m != null && m.start < end) end = m.start;
      // A stop word that begins the fragment means nothing was captured.
      if (RegExp('^${RegExp.escape(t)}\\b', caseSensitive: false).hasMatch(s)) {
        return '';
      }
    }
    return s.substring(0, end);
  }

  static String _cutAtStopWordReversed(String s, List<String> stopWords) {
    var start = 0;
    for (final w in stopWords) {
      final t = w.trim();
      if (t.isEmpty) continue;
      final matches = RegExp('\\b${RegExp.escape(t)}\\s+', caseSensitive: false)
          .allMatches(s);
      if (matches.isNotEmpty) {
        final m = matches.last;
        if (m.end > start) start = m.end;
      }
    }
    return s.substring(start);
  }

  /// Trims punctuation, keeps a single line, and drops trailing outlet codes
  /// such as "KLN 00000 000" without touching names like "MATAHARI U5 SUBA".
  static String _tidy(String raw) {
    var s = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(RegExp(r'^[\s,;:\-–|]+'), '');
    s = s.replaceAll(RegExp(r'[\s,;:\-–|.]+$'), '');
    if (s.isEmpty) return '';
    final parts = s.split(' ');
    var droppedDigits = false;
    while (parts.length > 1 && RegExp(r'^[0-9]+$').hasMatch(parts.last)) {
      parts.removeLast();
      droppedDigits = true;
    }
    if (droppedDigits && parts.length > 1) {
      // "TRIP.COM KLN 00000 000" -> drop the leftover uppercase city code.
      final last = parts.last;
      if (RegExp(r'^[A-Z]{2,5}$').hasMatch(last)) parts.removeLast();
    }
    s = parts.join(' ').replaceAll(RegExp(r'[\s,;:\-–|.]+$'), '');
    return s;
  }

  static bool _containsWord(String text, String word) =>
      _findWord(text, word) != null;

  /// Case-insensitive, word-boundary match. Falls back to a plain substring
  /// search when the trigger contains characters that break regex words
  /// (e.g. "TRIP.COM").
  static Match? _findWord(String text, String word) {
    final w = word.trim();
    if (w.isEmpty) return null;
    final escaped = RegExp.escape(w);
    final strict = RegExp('(?<![A-Za-z0-9])$escaped(?![A-Za-z0-9])',
        caseSensitive: false);
    final m = strict.firstMatch(text);
    if (m != null) return m;
    final loose = RegExp(escaped, caseSensitive: false);
    return loose.firstMatch(text);
  }
}
