import 'package:folio_agent/domain/ai/ai.dart';

/// Deterministic Stage-1 RAG query & intent interpretation result.
class QueryAnalysisResult {
  /// Whether upfront scoped search should execute prior to the first LLM call.
  final bool shouldRetrieveUpfront;

  /// One to three focused search queries (keyword-distilled + decomposed sub-queries).
  final List<String> searchQueries;

  /// Explicit indexed document IDs embedded by guided workflows (`document_id: "..."`).
  final List<String> referencedDocumentIds;

  /// Explicit indexed folder IDs embedded by guided workflows (`folder_id: "..."`).
  final List<String> referencedFolderIds;

  /// Explicit document filenames mentioned in the prompt (e.g. `mqtt_spec.pdf`).
  final List<String> mentionedFilenames;

  /// True when the user asks about folder/document inventory rather than content.
  final bool isInventoryQuestion;

  /// True when the user asks about library statistics, file counts, largest/newest files, or indexing status.
  final bool isLibraryStatsQuestion;

  /// True when the user asks to compare multiple documents or topics.
  final bool isComparisonIntent;

  /// True when the prompt looks like a short contextual follow-up ("elaborate on point 2", "translate that").
  final bool isFollowUpQuestion;

  /// True when the prompt refers anaphorically to a document already discussed
  /// in the conversation (e.g. "make a summary of the pdf", "summarize that file",
  /// "what does it say about X?", "open the pdf").
  final bool isAnaphoricDocumentReference;

  /// Optional file type mentioned in an anaphoric reference (e.g. `'pdf'`, `'docx'`, `'xlsx'`).
  final String? referencedFileType;

  /// True when the prompt asks for a summary, overview, or outline.
  final bool wantsSummary;

  const QueryAnalysisResult({
    required this.shouldRetrieveUpfront,
    required this.searchQueries,
    this.referencedDocumentIds = const [],
    this.referencedFolderIds = const [],
    this.mentionedFilenames = const [],
    this.isInventoryQuestion = false,
    this.isLibraryStatsQuestion = false,
    this.isComparisonIntent = false,
    this.isFollowUpQuestion = false,
    this.isAnaphoricDocumentReference = false,
    this.referencedFileType,
    this.wantsSummary = false,
  });
}

/// Pure-Dart Stage-1 query interpreter and decomposer for the 7-stage RAG
/// pipeline.
class RagQueryAnalyzer {
  static final RegExp _docIdPattern = RegExp(r'document_id\s*[:=]\s*"([^"]+)"', caseSensitive: false);
  static final RegExp _folderIdPattern = RegExp(r'folder_id\s*[:=]\s*"([^"]+)"', caseSensitive: false);
  static final RegExp _filenamePattern = RegExp(
    r'([\p{L}\p{N}_./-]+\.(?:pdf|docx|doc|txt|text|log|md|markdown|csv|tsv|xlsx|xlsm|pptx|epub|png|jpg|jpeg|webp|bmp|tif|tiff))',
    caseSensitive: false,
    unicode: true,
  );
  // Matches true library inventory questions ("list my folders", "what files are indexed?")
  // while NOT matching content queries like "what do my documents say about CQRS?".
  static final RegExp _inventoryPattern = RegExp(
    r'^(?:please\s+)?(?:list|show(?:\s+me)?)\s+(?:all\s+)?(?:my\s+)?(?:indexed\s+)?(?:folders?|files?|documents?)\b|'
    r'^(?:what|which)\s+(?:folders?|files?|documents?)\s+(?:do\s+i\s+have|are\s+(?:indexed|in\s+my\s+library))\b',
    caseSensitive: false,
  );
  static final RegExp _libraryStatsPattern = RegExp(
    r'\b(?:how\s+many\s+(?:files?|documents?|pdfs?|folders?|chunks?|pages?)|'
    r'(?:largest|biggest|heaviest|newest|oldest|recent|failed|skipped|pending)\s+(?:files?|documents?)|'
    r'library\s+(?:stats?|statistics|overview|size|status)|total\s+(?:size|files?|documents?))\b',
    caseSensitive: false,
  );
  static final RegExp _followUpPattern = RegExp(
    r'^(?:elaborate|expand|explain\s+(?:more|further|that|this|it)|tell\s+me\s+more|more\s+details?|'
    r'what\s+about\s+(?:that|this|it|point|section|page|\d+)|translate\s+(?:that|this|it)|'
    r'summarize\s+(?:that|this|it)|continue|go\s+on|why\??|how\s+so\??)\b',
    caseSensitive: false,
  );
  static final RegExp _anaphoricDocPattern = RegExp(
    r'\b(?:'
    r'(?:the|this|that|above|previous|same|found)\s+'
    r'(?:pdf|docx?|xlsx?|pptx?|csv|epub|markdown|md|txt|text|spreadsheet|presentation|slides?|document|doc|file|report|paper|article|book|manual|guide|one)'
    r'|(?:these|those|both|the)\s+(?:pdfs?|files?|documents?|docs?|reports?|ones?)'
    r'|(?:pdf|file|document|doc)\s+(?:you\s+(?:just\s+)?found|above|earlier|from\s+earlier)'
    r'|(?:summarize|summarise|explain|read|open|translate|outline|analyze|analyse)\s+(?:it|them|this|that)\b'
    r'|(?:make|give|write|create|generate|provide)\s+(?:me\s+)?a\s+(?:short\s+|brief\s+|detailed\s+)?(?:summary|overview|outline)\s+(?:of\s+)?(?:it|them|this|that)\b'
    r'|what\s+does\s+(?:it|this|that)\s+(?:say|contain|cover|mention)\b'
    r')\b',
    caseSensitive: false,
  );
  static final RegExp _referencedFileTypePattern = RegExp(
    r'\b(?:the|this|that|above|previous|same|found)\s+'
    r'(pdf|docx|doc|xlsx|spreadsheet|excel|pptx|presentation|slides?|csv|epub|markdown|md|txt|text|image|photo|picture)s?\b',
    caseSensitive: false,
  );
  static final RegExp _summaryIntentPattern = RegExp(
    r'\b(?:summarize|summarise|summary|overview|outline|tl;?dr|key\s+points?|main\s+points?|takeaways?)\b',
    caseSensitive: false,
  );
  static final RegExp _comparisonPattern = RegExp(
    r'\b(compare|comparison|differences?|differ|conflicts?|versus|vs\.?)\b',
    caseSensitive: false,
  );
  static final RegExp _boilerplatePattern = RegExp(
    r'\(?\s*(?:document_id|folder_id)\s*[:=]\s*"[^"]+"\s*\)?|with inline citations? \[1\][^\n.]*\.?|using compare_documents:?|call the export_summary tool[^\n.]*\.?',
    caseSensitive: false,
  );

  static const Set<String> _trivialGreetings = {
    'hi',
    'hello',
    'hey',
    'thanks',
    'thank you',
    'ok',
    'okay',
    'bye',
    'good morning',
    'good evening',
  };

  /// Conversational/instruction words stripped when distilling natural-language
  /// questions into crisp FTS5-friendly search queries.
  static const Set<String> _queryStopwords = {
    'a',
    'an',
    'the',
    'and',
    'or',
    'but',
    'in',
    'on',
    'at',
    'to',
    'for',
    'of',
    'with',
    'by',
    'from',
    'as',
    'is',
    'are',
    'was',
    'were',
    'be',
    'been',
    'being',
    'do',
    'does',
    'did',
    'have',
    'has',
    'had',
    'can',
    'could',
    'should',
    'would',
    'will',
    'what',
    'which',
    'who',
    'where',
    'when',
    'why',
    'how',
    'this',
    'that',
    'these',
    'those',
    'my',
    'our',
    'your',
    'all',
    'any',
    'every',
    'everything',
    'across',
    'about',
    'into',
    'say',
    'says',
    'tell',
    'me',
    'please',
    'find',
    'show',
    'give',
    'make',
    'create',
    'write',
    'generate',
    'provide',
    'list',
    'summarize',
    'summarise',
    'summary',
    'overview',
    'outline',
    'read',
    'open',
    'explain',
    'compare',
    'contrast',
    'difference',
    'differences',
    'between',
    'also',
    'pdf',
    'pdfs',
    'document',
    'documents',
    'doc',
    'docs',
    'file',
    'files',
    'folder',
    'folders',
    'indexed',
    'library',
    'source',
    'sources',
    'mention',
    'mentioning',
    'discussing',
    'details',
    'information',
    'latest',
    'report',
    'markdown',
    'export',
  };

  const RagQueryAnalyzer();

  QueryAnalysisResult analyze(String rawPrompt, {required AgentMode mode}) {
    final trimmed = rawPrompt.trim();
    if (trimmed.isEmpty) {
      return const QueryAnalysisResult(shouldRetrieveUpfront: false, searchQueries: []);
    }

    final docIds = <String>[
      for (final m in _docIdPattern.allMatches(trimmed))
        if (m.group(1) != null && m.group(1)!.trim().isNotEmpty) m.group(1)!.trim(),
    ];
    final folderIds = <String>[
      for (final m in _folderIdPattern.allMatches(trimmed))
        if (m.group(1) != null && m.group(1)!.trim().isNotEmpty) m.group(1)!.trim(),
    ];
    final filenames = {
      for (final m in _filenamePattern.allMatches(trimmed))
        if (m.group(1) != null && m.group(1)!.trim().isNotEmpty) m.group(1)!.trim(),
    }.toList();

    final lower = trimmed.toLowerCase();
    final isInventory = _inventoryPattern.hasMatch(lower) && docIds.isEmpty;
    final isStats = _libraryStatsPattern.hasMatch(lower) && docIds.isEmpty && filenames.isEmpty;
    final isComparison = _comparisonPattern.hasMatch(lower) || docIds.length >= 2;
    final isGreeting = _trivialGreetings.contains(lower.replaceAll(RegExp(r'[!.?]+$'), '').trim());
    final isFollowUp = docIds.isEmpty && filenames.isEmpty && trimmed.length <= 90 && _followUpPattern.hasMatch(lower);
    final isAnaphoricDoc = docIds.isEmpty && filenames.isEmpty && _anaphoricDocPattern.hasMatch(lower);
    final fileTypeMatch = _referencedFileTypePattern.firstMatch(lower);
    final referencedFileType = _normalizeReferencedFileType(fileTypeMatch?.group(1));
    final wantsSummary = _summaryIntentPattern.hasMatch(lower);

    final bool shouldRetrieveUpfront;
    switch (mode) {
      case AgentMode.documentOnly:
        shouldRetrieveUpfront = true;
      case AgentMode.hybrid:
        shouldRetrieveUpfront = !isGreeting || docIds.isNotEmpty || folderIds.isNotEmpty || filenames.isNotEmpty;
      case AgentMode.generalAssistant:
        shouldRetrieveUpfront = docIds.isNotEmpty || folderIds.isNotEmpty || filenames.isNotEmpty;
    }

    if (!shouldRetrieveUpfront) {
      return QueryAnalysisResult(
        shouldRetrieveUpfront: false,
        searchQueries: const [],
        referencedDocumentIds: docIds,
        referencedFolderIds: folderIds,
        mentionedFilenames: filenames,
        isInventoryQuestion: isInventory,
        isLibraryStatsQuestion: isStats,
        isComparisonIntent: isComparison,
        isFollowUpQuestion: isFollowUp,
        isAnaphoricDocumentReference: isAnaphoricDoc,
        referencedFileType: referencedFileType,
        wantsSummary: wantsSummary,
      );
    }

    final cleaned = _cleanForSearch(trimmed);
    final queries = _decomposeQueries(cleaned, filenames: filenames, isComparison: isComparison);

    return QueryAnalysisResult(
      shouldRetrieveUpfront: true,
      searchQueries: queries,
      referencedDocumentIds: docIds,
      referencedFolderIds: folderIds,
      mentionedFilenames: filenames,
      isInventoryQuestion: isInventory,
      isLibraryStatsQuestion: isStats,
      isComparisonIntent: isComparison,
      isFollowUpQuestion: isFollowUp,
      isAnaphoricDocumentReference: isAnaphoricDoc,
      referencedFileType: referencedFileType,
      wantsSummary: wantsSummary,
    );
  }

  static String? _normalizeReferencedFileType(String? raw) {
    final lower = raw?.trim().toLowerCase();
    if (lower == null || lower.isEmpty) return null;
    return switch (lower) {
      'pdf' => 'pdf',
      'docx' || 'doc' => 'docx',
      'xlsx' || 'spreadsheet' || 'excel' => 'xlsx',
      'pptx' || 'presentation' || 'slide' || 'slides' => 'pptx',
      'csv' => 'csv',
      'epub' => 'epub',
      'markdown' || 'md' => 'md',
      'txt' || 'text' => 'txt',
      'image' || 'photo' || 'picture' => 'image',
      _ => lower,
    };
  }

  /// Extracts content-bearing search terms (preserving quoted phrases and technical
  /// identifiers) so SQLite FTS5 AND-queries match natural-language questions accurately.
  static String distillSearchQuery(String input, {int maxTerms = 8}) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return '';

    // Preserve explicit quoted phrases verbatim.
    final quotedPhrases = <String>[];
    final withoutQuotes = trimmed.replaceAllMapped(RegExp(r'"([^"]+)"'), (m) {
      final inner = m.group(1)?.trim() ?? '';
      if (inner.isNotEmpty) quotedPhrases.add('"$inner"');
      return ' ';
    });

    final kept = <String>[...quotedPhrases];
    final seen = <String>{for (final p in quotedPhrases) p.toLowerCase()};

    for (final match in RegExp(r'[\p{L}\p{N}][\p{L}\p{N}_./-]*', unicode: true).allMatches(withoutQuotes)) {
      final token = match.group(0)!;
      final lower = token.toLowerCase();
      if (token.length < 2) continue;
      if (_queryStopwords.contains(lower)) continue;
      if (seen.add(lower)) {
        kept.add(token);
        if (kept.length >= maxTerms) break;
      }
    }

    if (kept.isEmpty) {
      return _trimQueryLength(trimmed, maxWords: maxTerms);
    }
    return kept.join(' ');
  }

  String _cleanForSearch(String prompt) {
    final withoutMeta = prompt.replaceAll(_boilerplatePattern, ' ');
    return withoutMeta.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  List<String> _decomposeQueries(String cleaned, {required List<String> filenames, required bool isComparison}) {
    final queries = <String>[];
    void addUnique(String candidate) {
      final norm = candidate.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (norm.length < 2) return;
      final lower = norm.toLowerCase();
      if (!queries.any((q) => q.toLowerCase() == lower)) {
        queries.add(norm);
      }
    }

    // 1. Decompose multi-question prompts (`...?...?`) into focused distilled queries.
    if (cleaned.contains('?')) {
      final parts = cleaned.split('?');
      for (final part in parts) {
        if (queries.length >= 3) break;
        final distilled = distillSearchQuery(part, maxTerms: 6);
        if (distilled.length >= 2) {
          addUnique(distilled);
        }
      }
    }

    // 2. Decompose explicit comparison clauses (`X vs Y`, `compare X and Y`).
    if (isComparison && queries.length < 3) {
      final vsSplit = cleaned.split(RegExp(r'\b(?:vs\.?|versus|and also)\b', caseSensitive: false));
      if (vsSplit.length >= 2) {
        for (final clause in vsSplit) {
          if (queries.length >= 3) break;
          final distilled = distillSearchQuery(clause, maxTerms: 6);
          if (distilled.length >= 2) {
            addUnique(distilled);
          }
        }
      }
    }

    // 3. Ensure primary distilled query is present.
    if (queries.length < 3 && cleaned.isNotEmpty) {
      final primary = distillSearchQuery(cleaned, maxTerms: 8);
      if (primary.isNotEmpty) {
        addUnique(primary);
      }
    }

    // 4. Mentioned filenames get targeted lookup if space remains.
    for (final name in filenames) {
      if (queries.length >= 3) break;
      addUnique(name);
    }

    return queries.take(3).toList();
  }

  static String _trimQueryLength(String input, {required int maxWords}) {
    final words = input.split(RegExp(r'\s+'));
    if (words.length <= maxWords) return input;
    return words.take(maxWords).join(' ');
  }
}
