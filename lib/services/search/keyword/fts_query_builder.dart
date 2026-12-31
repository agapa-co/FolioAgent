/// Parsed representation of a raw user search string safe for SQLite FTS5
/// `MATCH` execution and UI match highlighting.
class ParsedKeywordQuery {
  /// Exact quoted phrases (e.g. `"transaction log"`).
  final List<String> phrases;

  /// Standalone words, numbers, and technical identifiers (e.g. `ERR-404`, `v2.1.0`, `broker`).
  final List<String> terms;

  /// Safe SQLite FTS5 `MATCH` expression, or `null` if the query has no searchable tokens.
  final String? ftsMatchExpression;

  /// Ordered needles (longest first) for excerpt centering and match highlighting.
  final List<String> highlightNeedles;

  const ParsedKeywordQuery({required this.phrases, required this.terms, required this.ftsMatchExpression, required this.highlightNeedles});

  bool get isEmpty => ftsMatchExpression == null || ftsMatchExpression!.isEmpty;

  /// All terms and phrases required to match when evaluating filename hits.
  List<String> get allMatchTerms => [...phrases, ...terms];
}

/// Converts arbitrary user input into a safe, injection-free SQLite FTS5
/// `MATCH` query supporting exact phrases, prefix/word search, numbers,
/// technical identifiers (`ERR-404`, `v2.1.0`, `2026-12-06`), and multilingual
/// Unicode scripts.
class FtsQueryBuilder {
  static final RegExp _simpleWordOrNumber = RegExp(r'^[\p{L}\p{N}]+$', unicode: true);
  static final RegExp _hasSearchableChar = RegExp(r'[\p{L}\p{N}]', unicode: true);

  const FtsQueryBuilder();

  ParsedKeywordQuery parse(String rawQuery, {Set<String> excludedTerms = const {}}) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) {
      return const ParsedKeywordQuery(phrases: [], terms: [], ftsMatchExpression: null, highlightNeedles: []);
    }

    final phrases = <String>[];
    final terms = <String>[];
    final ftsClauses = <String>[];

    final len = trimmed.length;
    var i = 0;

    while (i < len) {
      // Skip whitespace
      while (i < len && _isSpace(trimmed.codeUnitAt(i))) {
        i += 1;
      }
      if (i >= len) break;

      if (trimmed.codeUnitAt(i) == 0x22) {
        // Quoted phrase: read until matching closing quote or end of input.
        final start = i + 1;
        final closeIdx = trimmed.indexOf('"', start);
        final phraseRaw = closeIdx == -1 ? trimmed.substring(start) : trimmed.substring(start, closeIdx);
        i = closeIdx == -1 ? len : closeIdx + 1;

        final phrase = phraseRaw.trim();
        if (phrase.isNotEmpty && _hasSearchableChar.hasMatch(phrase)) {
          phrases.add(phrase);
          ftsClauses.add('"${_escapeFtsQuotes(phrase)}"');
        }
        continue;
      }

      // Unquoted token
      final start = i;
      while (i < len && !_isSpace(trimmed.codeUnitAt(i)) && trimmed.codeUnitAt(i) != 0x22) {
        i += 1;
      }
      final rawToken = trimmed.substring(start, i);
      final token = _trimEdgePunctuation(rawToken);
      if (token.isEmpty || !_hasSearchableChar.hasMatch(token)) continue;

      terms.add(token);
      final escaped = _escapeFtsQuotes(token);

      if (_simpleWordOrNumber.hasMatch(token)) {
        // Pure alphanumeric/Unicode word or number: quote to guard reserved keywords
        // (`AND`/`OR`/`NOT`/`NEAR`) and enable prefix matching for 2+ char tokens.
        ftsClauses.add(token.length >= 2 ? '"$escaped"*' : '"$escaped"');
      } else {
        // Technical identifier with separators (e.g. `ERR-404`, `v2.1.0`, `2026-12-06`,
        // `mqtt_broker`, `user@host`): quoting makes FTS5 `unicode61` require the
        // constituent tokens in exact adjacent order without syntax errors.
        ftsClauses.add('"$escaped"');
      }
    }

    if (ftsClauses.isEmpty) {
      return const ParsedKeywordQuery(phrases: [], terms: [], ftsMatchExpression: null, highlightNeedles: []);
    }

    for (final rawExcluded in excludedTerms) {
      final clean = _trimEdgePunctuation(rawExcluded.trim());
      if (clean.isEmpty || !_hasSearchableChar.hasMatch(clean)) continue;
      final escaped = _escapeFtsQuotes(clean);
      ftsClauses.add('NOT "$escaped"');
    }

    final uniqueNeedles = <String>{...phrases, ...terms}.toList()..sort((a, b) => b.length.compareTo(a.length));

    return ParsedKeywordQuery(phrases: phrases, terms: terms, ftsMatchExpression: ftsClauses.join(' '), highlightNeedles: uniqueNeedles);
  }

  static String _escapeFtsQuotes(String input) => input.replaceAll('"', '""');

  static String _trimEdgePunctuation(String token) {
    // Strip wrapping brackets/quotes/punctuation like `(broker),` while preserving
    // internal identifier separators (`ERR-404`, `v2.1.0`, `C++`, `foo_bar`).
    var start = 0;
    var end = token.length;
    while (start < end && _isEdgePunctuation(token.codeUnitAt(start))) {
      start += 1;
    }
    while (end > start && _isEdgePunctuation(token.codeUnitAt(end - 1))) {
      end -= 1;
    }
    return token.substring(start, end);
  }

  static bool _isEdgePunctuation(int code) {
    return code == 0x28 || // (
        code == 0x29 || // )
        code == 0x5B || // [
        code == 0x5D || // ]
        code == 0x7B || // {
        code == 0x7D || // }
        code == 0x2C || // ,
        code == 0x3B || // ;
        code == 0x3A || // :
        code == 0x21 || // !
        code == 0x3F || // ?
        code == 0x27 || // '
        code == 0x60 || // `
        code == 0x2A || // *
        code == 0x5E; // ^
  }

  static bool _isSpace(int code) => code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;
}
