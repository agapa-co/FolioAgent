import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/services/ai/agent/agent_evidence.dart';
import 'package:uuid/uuid.dart';

/// Verified citation extraction outcome.
class CitationVerificationResult {
  /// Assistant text with verified consecutive citation numbers (`[1]`, `[2]`,...)
  /// and any hallucinated/out-of-range citation indices removed.
  final String verifiedText;

  /// Verified [AgentCitation] entries strictly backed by real [RetrievedEvidence]
  /// chunks from SQLite, ordered by `citationOrder` (`1..N`).
  final List<AgentCitation> citations;

  /// Any out-of-range / ungrounded citation indices emitted by the model that were
  /// dropped before persistence.
  final List<int> droppedHallucinatedIndices;

  const CitationVerificationResult({required this.verifiedText, required this.citations, this.droppedHallucinatedIndices = const []});
}

/// Stage-7 citation verifier ensuring every rendered and persisted citation maps
/// to an actual retrieved [DocumentChunk].
///
/// - Protects fenced code blocks and inline code spans from citation rewriting.
/// - Recognizes `[1]`, `[1, 3]`, `[Source 2]`, `[Citation 4]` inline markers.
/// - Remaps valid cited indices into clean consecutive order `[1]..[K]` matching
/// the rendered citation cards below the response.
/// - Drops hallucinated / out-of-range citation numbers before persistence.
/// - For small local models in `Document-only` / `Hybrid` mode that answer from
/// retrieved excerpts without emitting `[N]` brackets, attaches only genuinely
/// overlapping retrieved chunks (never fabricating citations on refusals).
class CitationVerifier {
  static const Uuid _uuid = Uuid();

  static final RegExp _citationPattern = RegExp(
    r'\[(?:\s*(?:source|citation)\s*)?(\d+(?:\s*,\s*(?:source\s*|citation\s*)?\d+)*)\s*\]',
    caseSensitive: false,
  );
  static final RegExp _codeSegmentPattern = RegExp(r'```[\s\S]*?```|`[^`\n]+`');
  static final RegExp _refusalPattern = RegExp(
    r'\b(do not contain|does not contain|insufficient evidence|no relevant|not mentioned|cannot find|could not find|no indexed documents?)\b',
    caseSensitive: false,
  );

  static const Set<String> _stopwords = {
    'the',
    'and',
    'for',
    'with',
    'that',
    'this',
    'from',
    'are',
    'was',
    'were',
    'have',
    'has',
    'had',
    'not',
    'but',
    'you',
    'your',
    'about',
    'into',
    'they',
    'their',
    'what',
    'when',
    'where',
    'which',
    'will',
    'can',
    'more',
    'also',
    'than',
    'then',
    'only',
    'such',
    'each',
    'both',
    'used',
    'uses',
    'using',
  };

  const CitationVerifier();

  CitationVerificationResult verify({
    required String rawText,
    required String messageId,
    required EvidenceRegistry evidenceRegistry,
    required AgentMode mode,
    List<RetrievedEvidence>? prioritizedEvidence,
  }) {
    if (rawText.trim().isEmpty) {
      return CitationVerificationResult(verifiedText: rawText, citations: const []);
    }

    final dropped = <int>[];
    final citedOrderByOriginalIndex = <int, int>{};
    final orderedEvidence = <RetrievedEvidence>[];

    // Walk text outside fenced code blocks & inline code so `arr[1]` in code is untouched.
    final out = StringBuffer();
    var cursor = 0;
    for (final codeMatch in _codeSegmentPattern.allMatches(rawText)) {
      if (codeMatch.start > cursor) {
        out.write(
          _rewriteProseSegment(
            rawText.substring(cursor, codeMatch.start),
            evidenceRegistry: evidenceRegistry,
            mode: mode,
            citedOrderByOriginalIndex: citedOrderByOriginalIndex,
            orderedEvidence: orderedEvidence,
            dropped: dropped,
          ),
        );
      }
      out.write(codeMatch.group(0)!);
      cursor = codeMatch.end;
    }
    if (cursor < rawText.length) {
      out.write(
        _rewriteProseSegment(
          rawText.substring(cursor),
          evidenceRegistry: evidenceRegistry,
          mode: mode,
          citedOrderByOriginalIndex: citedOrderByOriginalIndex,
          orderedEvidence: orderedEvidence,
          dropped: dropped,
        ),
      );
    }

    // Small local GGUF fallback: if the model answered from retrieved excerpts
    // without writing `[1]` brackets (and did NOT refuse due to missing evidence),
    // attach strictly overlapping real chunks from the turn's evidence pool.
    if (orderedEvidence.isEmpty &&
        evidenceRegistry.isNotEmpty &&
        mode != AgentMode.generalAssistant &&
        !_refusalPattern.hasMatch(rawText)) {
      final pool = prioritizedEvidence != null && prioritizedEvidence.isNotEmpty ? prioritizedEvidence : evidenceRegistry.items;
      final inferred = _inferOverlappingEvidence(rawText, pool);
      orderedEvidence.addAll(inferred);
    }

    final verifiedCitations = <AgentCitation>[];
    for (var i = 0; i < orderedEvidence.length; i++) {
      final ev = orderedEvidence[i];
      verifiedCitations.add(ev.toAgentCitation(id: _uuid.v4(), messageId: messageId, citationOrder: i + 1));
    }

    final cleanedProse = out
        .toString()
        .replaceAllMapped(RegExp(r' {2,}([.,;:!?])'), (m) => m.group(1)!)
        .replaceAllMapped(RegExp(r' ([.,;:!?])'), (m) => m.group(1)!)
        .replaceAll(RegExp(r' {2,}'), ' ')
        .trim();

    return CitationVerificationResult(
      verifiedText: cleanedProse,
      citations: List.unmodifiable(verifiedCitations),
      droppedHallucinatedIndices: List.unmodifiable(dropped),
    );
  }

  String _rewriteProseSegment(
    String segment, {
    required EvidenceRegistry evidenceRegistry,
    required AgentMode mode,
    required Map<int, int> citedOrderByOriginalIndex,
    required List<RetrievedEvidence> orderedEvidence,
    required List<int> dropped,
  }) {
    final stripUnbackedNumeric = evidenceRegistry.isNotEmpty || mode == AgentMode.documentOnly;

    return segment.replaceAllMapped(_citationPattern, (match) {
      final full = match.group(0)!;
      final inner = match.group(1)!;
      final isExplicitLabel = full.toLowerCase().contains('source') || full.toLowerCase().contains('citation');

      // Guard against code-like array subscripts such as `items[1] = 2` or `arr[0]`.
      if (!isExplicitLabel && _looksLikeCodeSubscript(segment, match.start, match.end)) {
        return full;
      }

      final numbers = <int>[for (final m in RegExp(r'\d+').allMatches(inner)) ?int.tryParse(m.group(0)!)];
      if (numbers.isEmpty) return full;

      // `[0]` is never a valid 1-based citation index unless explicitly labeled.
      if (!isExplicitLabel && numbers.every((n) => n == 0)) {
        return full;
      }

      if (!stripUnbackedNumeric && !isExplicitLabel) {
        return full;
      }

      final validRemapped = <int>[];
      for (final rawIndex in numbers) {
        final evidence = evidenceRegistry.byIndex(rawIndex);
        if (evidence == null) {
          dropped.add(rawIndex);
          continue;
        }
        var order = citedOrderByOriginalIndex[rawIndex];
        if (order == null) {
          orderedEvidence.add(evidence);
          order = orderedEvidence.length;
          citedOrderByOriginalIndex[rawIndex] = order;
        }
        if (!validRemapped.contains(order)) {
          validRemapped.add(order);
        }
      }

      if (validRemapped.isEmpty) {
        return '';
      }
      return [for (final n in validRemapped) '[$n]'].join();
    });
  }

  static bool _looksLikeCodeSubscript(String text, int start, int end) {
    // Check character immediately after `]`: assignment or member access implies code.
    if (end < text.length) {
      final next = text[end];
      if (next == '=' || next == '(' || next == '{') {
        return true;
      }
    }
    // Check token immediately before `[`: snake_case / camelCase code identifier (e.g. `my_arr[1]`).
    if (start > 0) {
      final before = text.substring(0, start);
      final identMatch = RegExp(r'([A-Za-z_][A-Za-z0-9_]*)$').firstMatch(before);
      if (identMatch != null) {
        final token = identMatch.group(1)!;
        if (token.contains('_')) return true;
      }
    }
    return false;
  }

  static List<RetrievedEvidence> _inferOverlappingEvidence(String answer, List<RetrievedEvidence> pool) {
    final answerTokens = _contentTokens(answer);
    if (answerTokens.length < 3) return const [];

    final matches = <({RetrievedEvidence evidence, int overlap})>[];
    for (final ev in pool) {
      final evTokens = _contentTokens('${ev.fileName} ${ev.heading ?? ''} ${ev.extractedText}');
      var overlap = 0;
      for (final t in answerTokens) {
        if (evTokens.contains(t)) overlap += 1;
      }
      if (overlap >= 2) {
        matches.add((evidence: ev, overlap: overlap));
      }
    }
    matches.sort((a, b) => b.overlap.compareTo(a.overlap));

    // Keep distinct chunks (favoring distinct documents first, up to 6 sources).
    final picked = <RetrievedEvidence>[];
    final seenChunks = <String>{};
    for (final m in matches) {
      if (picked.length >= 6) break;
      if (seenChunks.add(m.evidence.chunkId)) {
        picked.add(m.evidence);
      }
    }
    return picked;
  }

  static Set<String> _contentTokens(String input) {
    final tokens = <String>{};
    for (final m in RegExp(r'[\p{L}\p{N}]{3,}', unicode: true).allMatches(input.toLowerCase())) {
      final w = m.group(0)!;
      if (!_stopwords.contains(w)) {
        tokens.add(w);
      }
    }
    return tokens;
  }
}
