/// Semantic classification of a parsed inline Search Query DSL token.
enum SearchDslTokenKind { type, ext, folder, tag, collection, after, before, size, has, excluded, phrase }

/// Individual structured token recognized inside a raw user search string.
class SearchDslToken {
  final SearchDslTokenKind kind;
  final String raw;
  final String key;
  final String value;

  const SearchDslToken({required this.kind, required this.raw, required this.key, required this.value});

  /// Compact user-facing label (e.g. `type:pdf`, `size:>10mb`, `-draft`).
  String get displayLabel => kind == SearchDslTokenKind.excluded ? '-$value' : '$key:$value';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SearchDslToken && other.kind == kind && other.raw == raw && other.key == key && other.value == value;

  @override
  int get hashCode => Object.hash(kind, raw, key, value);
}

/// Structured result produced by [SearchQueryDslParser.parse].
///
/// Operators and `-excluded` terms are separated cleanly from [freeText] and
/// [semanticQueryText] so structured syntax never pollutes semantic embeddings
/// or FTS5 keyword queries.
class ParsedSearchDsl {
  final String rawQuery;

  /// Remaining searchable text (terms + quoted exact phrases) with all DSL
  /// operators and `-excluded` terms stripped.
  final String freeText;

  /// Clean text suitable for dense embedding encoding (free terms + exact phrases,
  /// without quotes or operators).
  final String semanticQueryText;

  final List<String> exactPhrases;
  final Set<String> excludedTerms;
  final Set<String> fileTypes;
  final Set<String> folderTerms;
  final Set<String> tags;
  final Set<String> collections;
  final DateTime? modifiedAfter;
  final DateTime? modifiedBefore;
  final int? minFileSizeBytes;
  final int? maxFileSizeBytes;
  final Set<String> hasFlags;
  final List<SearchDslToken> tokens;

  const ParsedSearchDsl({
    required this.rawQuery,
    required this.freeText,
    required this.semanticQueryText,
    this.exactPhrases = const [],
    this.excludedTerms = const {},
    this.fileTypes = const {},
    this.folderTerms = const {},
    this.tags = const {},
    this.collections = const {},
    this.modifiedAfter,
    this.modifiedBefore,
    this.minFileSizeBytes,
    this.maxFileSizeBytes,
    this.hasFlags = const {},
    this.tokens = const [],
  });

  bool get hasOperators =>
      fileTypes.isNotEmpty ||
      folderTerms.isNotEmpty ||
      tags.isNotEmpty ||
      collections.isNotEmpty ||
      modifiedAfter != null ||
      modifiedBefore != null ||
      minFileSizeBytes != null ||
      maxFileSizeBytes != null ||
      hasFlags.isNotEmpty ||
      excludedTerms.isNotEmpty;

  bool get isCompletelyEmpty => freeText.trim().isEmpty && !hasOperators;
}

/// Pure-Dart inline Search Query DSL parser.
///
/// Supported grammar:
/// - `type:pdf` / `ext:md,rs,cs`
/// - `folder:Specs` / `folder:"Specs/v2"`
/// - `tag:architecture` / `collection:"Q4 Audit"`
/// - `after:YYYY-MM-DD` / `before:YYYY-MM-DD`
/// - `size:>10mb` / `size:<500kb` / `size:>=1gb` / `size:<=200b`
/// - `has:notes` / `has:highlights` / `has:bookmarks`
/// - `"exact phrase"` and `-excluded` / `-"excluded phrase"`
class SearchQueryDslParser {
  static final RegExp _datePattern = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$');
  static final RegExp _sizePattern = RegExp(r'^(>=|<=|>|<)?\s*(\d+(?:\.\d+)?)\s*(b|kb|k|mb|m|gb|g)?$', caseSensitive: false);

  const SearchQueryDslParser();

  static ParsedSearchDsl parse(String rawQuery) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) {
      return ParsedSearchDsl(rawQuery: rawQuery, freeText: '', semanticQueryText: '');
    }

    final freeParts = <String>[];
    final semanticParts = <String>[];
    final exactPhrases = <String>[];
    final excludedTerms = <String>{};
    final fileTypes = <String>{};
    final folderTerms = <String>{};
    final tags = <String>{};
    final collections = <String>{};
    final hasFlags = <String>{};
    final tokens = <SearchDslToken>[];

    DateTime? modifiedAfter;
    DateTime? modifiedBefore;
    int? minFileSizeBytes;
    int? maxFileSizeBytes;

    final len = trimmed.length;
    var i = 0;

    while (i < len) {
      while (i < len && _isSpace(trimmed.codeUnitAt(i))) {
        i += 1;
      }
      if (i >= len) break;

      final tokenStart = i;

      // Excluded quoted phrase: -"some phrase"
      if (trimmed.codeUnitAt(i) == 0x2D && i + 1 < len && trimmed.codeUnitAt(i + 1) == 0x22) {
        final closeIdx = trimmed.indexOf('"', i + 2);
        final phrase = (closeIdx == -1 ? trimmed.substring(i + 2) : trimmed.substring(i + 2, closeIdx)).trim();
        i = closeIdx == -1 ? len : closeIdx + 1;
        if (phrase.isNotEmpty) {
          excludedTerms.add(phrase);
          tokens.add(
            SearchDslToken(kind: SearchDslTokenKind.excluded, raw: trimmed.substring(tokenStart, i), key: '-', value: '"$phrase"'),
          );
        }
        continue;
      }

      // Quoted exact phrase: "some phrase"
      if (trimmed.codeUnitAt(i) == 0x22) {
        final closeIdx = trimmed.indexOf('"', i + 1);
        final phrase = (closeIdx == -1 ? trimmed.substring(i + 1) : trimmed.substring(i + 1, closeIdx)).trim();
        i = closeIdx == -1 ? len : closeIdx + 1;
        if (phrase.isNotEmpty) {
          exactPhrases.add(phrase);
          freeParts.add('"$phrase"');
          semanticParts.add(phrase);
        }
        continue;
      }

      // Read key or word up to whitespace (allowing quoted value after `:`, e.g. folder:"Specs/v2").
      var colonIdx = -1;
      var j = i;
      while (j < len && !_isSpace(trimmed.codeUnitAt(j))) {
        if (trimmed.codeUnitAt(j) == 0x3A && colonIdx == -1) {
          colonIdx = j;
          // If the character immediately after `:` is `"`, advance past closing quote.
          if (j + 1 < len && trimmed.codeUnitAt(j + 1) == 0x22) {
            final closeQ = trimmed.indexOf('"', j + 2);
            j = closeQ == -1 ? len : closeQ + 1;
            break;
          }
        }
        j += 1;
      }

      final rawToken = trimmed.substring(tokenStart, j);
      i = j;

      // Check for key:value DSL operator.
      if (colonIdx > tokenStart && colonIdx < j - 1) {
        final key = trimmed.substring(tokenStart, colonIdx).toLowerCase();
        var value = trimmed.substring(colonIdx + 1, j).trim();
        if (value.startsWith('"') && value.endsWith('"') && value.length >= 2) {
          value = value.substring(1, value.length - 1).trim();
        } else if (value.startsWith('"')) {
          value = value.substring(1).trim();
        }

        if (value.isNotEmpty) {
          switch (key) {
            case 'type' || 'ext':
              final parts = value
                  .split(',')
                  .map((s) => s.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), ''))
                  .where((s) => s.isNotEmpty)
                  .toList();
              if (parts.isNotEmpty) {
                fileTypes.addAll(parts);
                tokens.add(
                  SearchDslToken(
                    kind: key == 'ext' ? SearchDslTokenKind.ext : SearchDslTokenKind.type,
                    raw: rawToken,
                    key: key,
                    value: parts.join(','),
                  ),
                );
                continue;
              }
            case 'folder' || 'in' || 'path':
              folderTerms.add(value);
              tokens.add(SearchDslToken(kind: SearchDslTokenKind.folder, raw: rawToken, key: 'folder', value: value));
              continue;
            case 'tag':
              final parts = value.split(',').map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty);
              for (final p in parts) {
                tags.add(p);
                tokens.add(SearchDslToken(kind: SearchDslTokenKind.tag, raw: rawToken, key: 'tag', value: p));
              }
              continue;
            case 'collection' || 'col':
              collections.add(value.toLowerCase());
              tokens.add(SearchDslToken(kind: SearchDslTokenKind.collection, raw: rawToken, key: 'collection', value: value));
              continue;
            case 'after' || 'since':
              final parsedDate = _parseDateBound(value, endOfDay: false);
              if (parsedDate != null) {
                modifiedAfter = parsedDate;
                tokens.add(SearchDslToken(kind: SearchDslTokenKind.after, raw: rawToken, key: 'after', value: value));
                continue;
              }
            case 'before' || 'until':
              final parsedDate = _parseDateBound(value, endOfDay: true);
              if (parsedDate != null) {
                modifiedBefore = parsedDate;
                tokens.add(SearchDslToken(kind: SearchDslTokenKind.before, raw: rawToken, key: 'before', value: value));
                continue;
              }
            case 'size':
              final sizeParsed = _parseSizeExpr(value);
              if (sizeParsed != null) {
                if (sizeParsed.minBytes != null) {
                  minFileSizeBytes = sizeParsed.minBytes;
                }
                if (sizeParsed.maxBytes != null) {
                  maxFileSizeBytes = sizeParsed.maxBytes;
                }
                tokens.add(SearchDslToken(kind: SearchDslTokenKind.size, raw: rawToken, key: 'size', value: value));
                continue;
              }
            case 'has':
              final flag = value.toLowerCase();
              if (flag == 'notes' ||
                  flag == 'note' ||
                  flag == 'highlights' ||
                  flag == 'highlight' ||
                  flag == 'bookmarks' ||
                  flag == 'bookmark') {
                final normalizedFlag = switch (flag) {
                  'note' => 'notes',
                  'highlight' => 'highlights',
                  'bookmark' => 'bookmarks',
                  _ => flag,
                };
                hasFlags.add(normalizedFlag);
                tokens.add(SearchDslToken(kind: SearchDslTokenKind.has, raw: rawToken, key: 'has', value: normalizedFlag));
                continue;
              }
          }
        }
      }

      // Negated single term: `-draft` (ignore lone `-` or negative numbers like `-42`).
      if (rawToken.startsWith('-') && rawToken.length >= 2) {
        final candidate = rawToken.substring(1);
        final startsWithLetter = RegExp(r'^[\p{L}_]', unicode: true).hasMatch(candidate);
        if (startsWithLetter) {
          excludedTerms.add(candidate);
          tokens.add(SearchDslToken(kind: SearchDslTokenKind.excluded, raw: rawToken, key: '-', value: candidate));
          continue;
        }
      }

      freeParts.add(rawToken);
      semanticParts.add(rawToken);
    }

    return ParsedSearchDsl(
      rawQuery: rawQuery,
      freeText: freeParts.join(' '),
      semanticQueryText: semanticParts.join(' '),
      exactPhrases: List.unmodifiable(exactPhrases),
      excludedTerms: Set.unmodifiable(excludedTerms),
      fileTypes: Set.unmodifiable(fileTypes),
      folderTerms: Set.unmodifiable(folderTerms),
      tags: Set.unmodifiable(tags),
      collections: Set.unmodifiable(collections),
      modifiedAfter: modifiedAfter,
      modifiedBefore: modifiedBefore,
      minFileSizeBytes: minFileSizeBytes,
      maxFileSizeBytes: maxFileSizeBytes,
      hasFlags: Set.unmodifiable(hasFlags),
      tokens: List.unmodifiable(tokens),
    );
  }

  static DateTime? _parseDateBound(String raw, {required bool endOfDay}) {
    final match = _datePattern.firstMatch(raw.trim());
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final dt = endOfDay ? DateTime.utc(year, month, day, 23, 59, 59, 999) : DateTime.utc(year, month, day);
    if (dt.year != year || dt.month != month || dt.day != day) return null;
    return dt;
  }

  static ({int? minBytes, int? maxBytes})? _parseSizeExpr(String raw) {
    final match = _sizePattern.firstMatch(raw.trim());
    if (match == null) return null;
    final op = match.group(1) ?? '>=';
    final number = double.tryParse(match.group(2)!);
    if (number == null || number.isNaN || number < 0) return null;
    final unit = (match.group(3) ?? 'b').toLowerCase();
    final multiplier = switch (unit) {
      'k' || 'kb' => 1024,
      'm' || 'mb' => 1024 * 1024,
      'g' || 'gb' => 1024 * 1024 * 1024,
      _ => 1,
    };
    final bytes = (number * multiplier).round();
    return switch (op) {
      '>' => (minBytes: bytes + 1, maxBytes: null),
      '>=' => (minBytes: bytes, maxBytes: null),
      '<' => (minBytes: null, maxBytes: bytes > 0 ? bytes - 1 : 0),
      '<=' => (minBytes: null, maxBytes: bytes),
      _ => (minBytes: bytes, maxBytes: null),
    };
  }

  static bool _isSpace(int code) => code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;
}
