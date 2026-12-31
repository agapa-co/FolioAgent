import 'dart:math' as math;

import 'package:folio_agent/domain/documents/documents.dart';

/// Result of resolving explicit filenames mentioned in a user prompt against
/// the user's indexed FolioAgent library.
class ExplicitFileResolution {
  /// Indexed documents (`ExtractionStatus.indexed`) explicitly targeted by the prompt.
  final List<IndexedDocument> resolvedIndexedDocuments;

  /// Matching library documents whose extraction status is NOT `indexed`
  /// (e.g. `pending`, `indexing`, `failed`, `skipped`).
  final List<IndexedDocument> unindexedMatchingDocuments;

  /// Explicit filenames mentioned in the prompt that did not match any document in the library.
  final List<String> missingFilenames;

  /// Closest indexed filename suggestions for [missingFilenames].
  final List<String> suggestions;

  /// All explicit filename tokens/phrases recognized in the prompt.
  final List<String> matchedMentions;

  const ExplicitFileResolution({
    this.resolvedIndexedDocuments = const [],
    this.unindexedMatchingDocuments = const [],
    this.missingFilenames = const [],
    this.suggestions = const [],
    this.matchedMentions = const [],
  });

  /// True whenever the prompt explicitly named one or more files.
  bool get hasExplicitFileTarget =>
      resolvedIndexedDocuments.isNotEmpty || unindexedMatchingDocuments.isNotEmpty || missingFilenames.isNotEmpty;

  /// True when every explicitly named file failed to resolve to an indexed document.
  bool get hasOnlyUnavailableTargets =>
      resolvedIndexedDocuments.isEmpty && (unindexedMatchingDocuments.isNotEmpty || missingFilenames.isNotEmpty);

  Set<String> get lockedDocumentIds => {for (final d in resolvedIndexedDocuments) d.id};
}

/// Resolves explicit filenames mentioned in natural-language prompts (including
/// filenames with spaces, relative paths, Unicode/RTL characters, and quoted or
/// backticked names) against FolioAgent's indexed library so single-file and
/// multi-file prompts process *only* the requested file(s).
class ExplicitFileResolver {
  static const Set<String> supportedExtensions = {
    'pdf',
    'docx',
    'doc',
    'txt',
    'text',
    'log',
    'md',
    'markdown',
    'mdown',
    'mkd',
    'csv',
    'tsv',
    'xlsx',
    'xlsm',
    'pptx',
    'epub',
    'png',
    'jpg',
    'jpeg',
    'webp',
    'bmp',
    'tif',
    'tiff',
  };

  static final String _extGroup = supportedExtensions.join('|');

  /// Matches quoted or backticked filenames that may include spaces & Unicode:
  /// `"Q4 Financial Report.pdf"`, `'گزارش ۱۴۰۴.docx'`, `` `my notes.md` ``.
  static final RegExp _quotedFilenamePattern = RegExp(
    '(?:["\'`«])([^"\'`»\\n]{1,220}\\.(?:$_extGroup))(?:["\'`»])',
    caseSensitive: false,
    unicode: true,
  );

  /// Matches unquoted single-token or path-like filenames (including Unicode letters/digits).
  static final RegExp _tokenFilenamePattern = RegExp(
    r'(?:^|[\s(\[{,:;])([\p{L}\p{N}_./\\-]+\.(?:' + _extGroup + r'))(?=$|[\s)\]},;:!?])',
    caseSensitive: false,
    unicode: true,
  );

  const ExplicitFileResolver();

  /// Resolves explicit file mentions in [rawPrompt] against [libraryDocuments].
  ExplicitFileResolution resolve({
    required String rawPrompt,
    required List<IndexedDocument> libraryDocuments,
    Set<String> preferredFolderIds = const {},
  }) {
    final trimmed = rawPrompt.trim();
    if (trimmed.isEmpty) return const ExplicitFileResolution();

    final promptLower = trimmed.toLowerCase();
    final matchedIndexed = <String, IndexedDocument>{};
    final matchedUnindexed = <String, IndexedDocument>{};
    final matchedMentions = <String>[];
    final missingFilenames = <String>[];

    // Sort library candidates longest-name-first so "Q4 Financial Report.pdf" wins over "Report.pdf".
    final sortedLibrary = List<IndexedDocument>.of(libraryDocuments)
      ..sort((a, b) {
        final byLen = b.fileName.length.compareTo(a.fileName.length);
        if (byLen != 0) return byLen;
        final aPref = preferredFolderIds.contains(a.folderId) ? 0 : 1;
        final bPref = preferredFolderIds.contains(b.folderId) ? 0 : 1;
        return aPref.compareTo(bPref);
      });

    // 1. Direct library-aware full-filename & relative-path scan (handles unquoted spaces & Unicode!).
    for (final doc in sortedLibrary) {
      final nameLower = doc.fileName.toLowerCase();
      final relLower = doc.relativePath.replaceAll(r'\', '/').toLowerCase();
      final matchedRel = relLower.length > nameLower.length && _containsWithBoundary(promptLower, relLower);
      final matchedName = _containsWithBoundary(promptLower, nameLower);
      if (matchedRel || matchedName) {
        if (doc.extractionStatus == ExtractionStatus.indexed) {
          matchedIndexed[doc.id] = doc;
        } else {
          matchedUnindexed[doc.id] = doc;
        }
        final mention = matchedRel ? doc.relativePath : doc.fileName;
        if (!matchedMentions.any((m) => m.toLowerCase() == mention.toLowerCase())) {
          matchedMentions.add(mention);
        }
      }
    }

    // 2. Extract explicit regex mentions (quoted/backticked + token) to catch filenames
    // not present in the library (so we report them honestly instead of falling back).
    final explicitCandidates = <String>[];
    void addCandidate(String raw) {
      final cleaned = raw.trim().replaceAll(r'\', '/');
      if (cleaned.isEmpty) return;
      if (!explicitCandidates.any((c) => c.toLowerCase() == cleaned.toLowerCase())) {
        explicitCandidates.add(cleaned);
      }
    }

    for (final m in _quotedFilenamePattern.allMatches(trimmed)) {
      final g = m.group(1);
      if (g != null) addCandidate(g);
    }
    for (final m in _tokenFilenamePattern.allMatches(trimmed)) {
      final g = m.group(1);
      if (g != null) addCandidate(g);
    }

    for (final candidate in explicitCandidates) {
      final candLower = candidate.toLowerCase();
      final candBase = candLower.contains('/') ? candLower.split('/').last : candLower;

      // Skip if this token is merely a trailing substring of a multi-word matched filename
      // (e.g., "Report.pdf" inside already-matched "Q4 Financial Report.pdf").
      final alreadyCovered = matchedMentions.any((m) {
        final mLower = m.toLowerCase();
        return mLower == candLower || mLower.endsWith('/$candLower') || mLower.endsWith(' $candLower');
      });
      if (alreadyCovered) continue;

      final matchingDocs = _findMatchingDocs(candidate, sortedLibrary, preferredFolderIds: preferredFolderIds);
      if (matchingDocs.isNotEmpty) {
        for (final doc in matchingDocs) {
          if (doc.extractionStatus == ExtractionStatus.indexed) {
            matchedIndexed[doc.id] = doc;
          } else {
            matchedUnindexed[doc.id] = doc;
          }
        }
        matchedMentions.add(candidate);
      } else {
        // Ignore common URL-like hostnames or malformed tokens without a real filename stem.
        if (candBase.startsWith('.') || candBase.contains('://')) continue;
        missingFilenames.add(candidate);
      }
    }

    // If preferredFolderIds matched at least one indexed doc AND another folder also had
    // an identically named doc, narrow duplicate basenames to the active conversation scope.
    var finalIndexed = matchedIndexed.values.toList();
    if (preferredFolderIds.isNotEmpty && finalIndexed.length > 1) {
      final inScope = finalIndexed.where((d) => preferredFolderIds.contains(d.folderId)).toList();
      if (inScope.isNotEmpty) {
        finalIndexed = inScope;
      }
    }

    final suggestions = missingFilenames.isEmpty
        ? const <String>[]
        : _suggestClosestFilenames(missingFilenames, libraryDocuments, maxSuggestions: 4);

    return ExplicitFileResolution(
      resolvedIndexedDocuments: List.unmodifiable(finalIndexed),
      unindexedMatchingDocuments: List.unmodifiable(matchedUnindexed.values.toList()),
      missingFilenames: List.unmodifiable(missingFilenames),
      suggestions: List.unmodifiable(suggestions),
      matchedMentions: List.unmodifiable(matchedMentions),
    );
  }

  /// Strips explicitly matched filenames from [rawPrompt] so inside-file topic
  /// search queries focus on the user's actual question rather than the filename itself.
  static String stripMentionedFilenames(String rawPrompt, List<String> mentions) {
    var result = rawPrompt;
    final ordered = List<String>.of(mentions)..sort((a, b) => b.length.compareTo(a.length));
    for (final mention in ordered) {
      final escaped = RegExp.escape(mention);
      result = result.replaceAll(RegExp('["\'`«]?$escaped["\'`»]?', caseSensitive: false), ' ');
    }
    return result.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static List<IndexedDocument> _findMatchingDocs(
    String candidate,
    List<IndexedDocument> library, {
    required Set<String> preferredFolderIds,
  }) {
    final norm = candidate.trim().replaceAll(r'\', '/').toLowerCase();
    final exactRel = <IndexedDocument>[];
    final exactName = <IndexedDocument>[];

    for (final doc in library) {
      final rel = doc.relativePath.replaceAll(r'\', '/').toLowerCase();
      final name = doc.fileName.toLowerCase();
      if (rel == norm || rel.endsWith('/$norm')) {
        exactRel.add(doc);
      } else if (name == norm) {
        exactName.add(doc);
      }
    }

    final hits = exactRel.isNotEmpty ? exactRel : exactName;
    if (hits.length > 1 && preferredFolderIds.isNotEmpty) {
      final scoped = hits.where((d) => preferredFolderIds.contains(d.folderId)).toList();
      if (scoped.isNotEmpty) return scoped;
    }
    return hits;
  }

  static bool _containsWithBoundary(String haystack, String needle) {
    if (needle.isEmpty || needle.length > haystack.length) return false;
    var index = haystack.indexOf(needle);
    while (index != -1) {
      final beforeOk = index == 0 || !_isWordChar(haystack.codeUnitAt(index - 1));
      final afterPos = index + needle.length;
      final afterOk = afterPos >= haystack.length || !_isWordChar(haystack.codeUnitAt(afterPos));
      if (beforeOk && afterOk) return true;
      index = haystack.indexOf(needle, index + 1);
    }
    return false;
  }

  static bool _isWordChar(int codeUnit) {
    // ASCII letters/digits/underscore or non-ASCII letters/digits.
    if (codeUnit >= 0x30 && codeUnit <= 0x39) return true; // 0-9
    if (codeUnit >= 0x41 && codeUnit <= 0x5A) return true; // A-Z
    if (codeUnit >= 0x61 && codeUnit <= 0x7A) return true; // a-z
    if (codeUnit == 0x5F) return true; // _
    if (codeUnit > 0x7F) {
      // Treat non-ASCII punctuation like « » ، ؛ as boundaries.
      if (codeUnit == 0x00AB || codeUnit == 0x00BB || codeUnit == 0x060C || codeUnit == 0x061B || codeUnit == 0x061F) {
        return false;
      }
      return true;
    }
    return false;
  }

  static List<String> _suggestClosestFilenames(List<String> missing, List<IndexedDocument> library, {required int maxSuggestions}) {
    if (library.isEmpty) return const [];
    final scored = <({String fileName, double score})>[];
    final seenNames = <String>{};

    for (final doc in library) {
      if (!seenNames.add(doc.fileName.toLowerCase())) continue;
      var best = double.infinity;
      final docLower = doc.fileName.toLowerCase();
      final docStem = _stemOf(docLower);

      for (final miss in missing) {
        final missLower = miss.toLowerCase().split('/').last;
        final missStem = _stemOf(missLower);
        if (docLower.contains(missStem) || missLower.contains(docStem)) {
          best = math.min(best, 0.15);
          continue;
        }
        final dist = _levenshtein(missLower, docLower);
        final normDist = dist / math.max(1, math.max(missLower.length, docLower.length));
        best = math.min(best, normDist);
      }

      if (best <= 0.55) {
        scored.add((fileName: doc.fileName, score: best));
      }
    }

    scored.sort((a, b) => a.score.compareTo(b.score));
    return [for (final s in scored.take(maxSuggestions)) s.fileName];
  }

  static String _stemOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    var curr = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      final ca = a.codeUnitAt(i - 1);
      for (var j = 1; j <= b.length; j++) {
        final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = math.min(math.min(del, ins), sub);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }
}
