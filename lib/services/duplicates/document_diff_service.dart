import 'dart:isolate';
import 'dart:math' as math;

import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/services/indexing/text_normalizer.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';

/// A single paragraph reconstructed from persisted [DocumentChunk] rows with
/// its original page/heading anchor preserved.
class AnchoredParagraph {
  final String text;
  final String normalizedKey;
  final int? pageNumber;
  final String? heading;

  const AnchoredParagraph({required this.text, required this.normalizedKey, this.pageNumber, this.heading});
}

/// Pure-Dart two-level (paragraph + word) document diff engine (`Isolate.run` safe).
///
/// Reconstructs clean, overlap-trimmed paragraphs from persisted [DocumentChunk]
/// rows so comparing two 100-page PDFs where only a few words changed executes
/// in milliseconds without re-parsing the PDF binaries.
class DocumentDiffService {
  static const int _maxParagraphsForExactLcs = 450;
  static const int _maxWordTokensPerHunk = 1800;

  static final RegExp _wordTokenRegex = RegExp(r'[\p{L}\p{N}]+(?:[’\x27\-][\p{L}\p{N}]+)*', unicode: true);
  static final RegExp _tokenOrSpaceRegex = RegExp(r'[\p{L}\p{N}]+(?:[’\x27\-][\p{L}\p{N}]+)*|\s+|[^\s\p{L}\p{N}]+', unicode: true);

  final IDocumentRepository _documentRepository;
  final RustEngineService? _rustEngine;
  final bool useIsolate;

  const DocumentDiffService({required IDocumentRepository documentRepository, RustEngineService? rustEngine, this.useIsolate = true})
    : _documentRepository = documentRepository,
      _rustEngine = rustEngine;

  /// Loads chunks for [docA] and [docB] and produces a structured [DocumentDiffResult].
  Future<DocumentDiffResult> diffDocuments(IndexedDocument docA, IndexedDocument docB) async {
    final chunksByDoc = await _documentRepository.getChunksForDocuments([docA.id, docB.id]);
    final chunksA = chunksByDoc[docA.id] ?? const <DocumentChunk>[];
    final chunksB = chunksByDoc[docB.id] ?? const <DocumentChunk>[];

    final payload = _DiffPayload(
      chunksA: [
        for (final c in chunksA)
          _ChunkWire(
            text: c.extractedText,
            pageNumber: c.pageNumber,
            heading: c.heading,
            startOffset: c.startOffset,
            endOffset: c.endOffset,
          ),
      ],
      chunksB: [
        for (final c in chunksB)
          _ChunkWire(
            text: c.extractedText,
            pageNumber: c.pageNumber,
            heading: c.heading,
            startOffset: c.startOffset,
            endOffset: c.endOffset,
          ),
      ],
    );

    final rustEnabled = _rustEngine?.useRustAnalytics ?? false;
    final computed = useIsolate
        ? await _computeDiffInIsolate(payload, useRustAnalytics: rustEnabled)
        : _computeDiffWithOptionalRust(payload, analytics: rustEnabled ? _rustEngine?.analytics : null);

    return DocumentDiffResult(
      docA: docA,
      docB: docB,
      similarity: computed.similarity,
      totalAddedWords: computed.totalAddedWords,
      totalRemovedWords: computed.totalRemovedWords,
      totalUnchangedParagraphs: computed.totalUnchangedParagraphs,
      wordCountA: computed.wordCountA,
      wordCountB: computed.wordCountB,
      segments: computed.segments,
      changedPagesA: computed.changedPagesA,
      changedPagesB: computed.changedPagesB,
      truncatedForPerformance: computed.truncatedForPerformance,
    );
  }

  /// Reconstructs clean, overlap-trimmed full text from ordered [chunks].
  static String reconstructFullText(List<DocumentChunk> chunks) {
    if (chunks.isEmpty) return '';
    final paragraphs = _reconstructParagraphs([
      for (final c in chunks)
        _ChunkWire(text: c.extractedText, pageNumber: c.pageNumber, heading: c.heading, startOffset: c.startOffset, endOffset: c.endOffset),
    ]);
    return paragraphs.map((p) => p.text).join('\n\n');
  }

  /// Reconstructs ordered page-anchored paragraphs from raw chunk wire records,
  /// trimming chunk-boundary overlap text cleanly.
  static List<AnchoredParagraph> _reconstructParagraphs(List<_ChunkWire> chunks) {
    if (chunks.isEmpty) return const [];
    final result = <AnchoredParagraph>[];
    String? prevRawText;
    int? prevEndOffset;

    for (final chunk in chunks) {
      var text = chunk.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      if (text.trim().isEmpty) continue;

      if (prevRawText != null) {
        text = _trimChunkOverlap(
          previousText: prevRawText,
          currentText: text,
          previousEndOffset: prevEndOffset,
          currentStartOffset: chunk.startOffset,
        );
      }

      prevRawText = chunk.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      prevEndOffset = chunk.endOffset;

      if (text.trim().isEmpty) continue;

      final rawParts = text.split(RegExp(r'\n\s*\n+'));
      for (final part in rawParts) {
        final trimmed = part.trim();
        if (trimmed.isEmpty) continue;
        // Split very long single-block paragraphs into sentence-sized lines for finer alignment.
        if (trimmed.length > 900) {
          for (final sub in trimmed.split('\n')) {
            final subTrimmed = sub.trim();
            if (subTrimmed.isEmpty) continue;
            result.add(
              AnchoredParagraph(
                text: subTrimmed,
                normalizedKey: _normalizeForComparison(subTrimmed),
                pageNumber: chunk.pageNumber,
                heading: chunk.heading,
              ),
            );
          }
        } else {
          result.add(
            AnchoredParagraph(
              text: trimmed,
              normalizedKey: _normalizeForComparison(trimmed),
              pageNumber: chunk.pageNumber,
              heading: chunk.heading,
            ),
          );
        }
      }
    }
    return result;
  }

  static String _trimChunkOverlap({
    required String previousText,
    required String currentText,
    required int? previousEndOffset,
    required int? currentStartOffset,
  }) {
    if (previousEndOffset != null && currentStartOffset != null && currentStartOffset < previousEndOffset) {
      final overlap = previousEndOffset - currentStartOffset;
      if (overlap > 0 && overlap < currentText.length) {
        return currentText.substring(overlap);
      }
      if (overlap >= currentText.length) {
        return '';
      }
    }

    // Fast anchor-based suffix-prefix overlap probe (handles StructureAwareChunker overlap up to ~240 chars).
    const minOverlap = 24;
    final maxCheck = math.min(240, math.min(previousText.length, currentText.length));
    if (maxCheck >= minOverlap) {
      final anchor = currentText.substring(0, minOverlap);
      var pos = previousText.indexOf(anchor, previousText.length - maxCheck);
      while (pos != -1) {
        final overlapLen = previousText.length - pos;
        if (overlapLen >= minOverlap && overlapLen <= currentText.length) {
          final suffix = previousText.substring(pos);
          if (currentText.startsWith(suffix)) {
            return currentText.substring(overlapLen);
          }
        }
        pos = previousText.indexOf(anchor, pos + 1);
      }
    }
    return currentText;
  }

  static String _normalizeForComparison(String raw) {
    final normalized = const TextNormalizer().normalize(raw).text;
    return normalized.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  }

  static int countWords(String text) => _wordTokenRegex.allMatches(text).length;

  /// Pure static entry point suitable for `Isolate.run`.
  static _ComputedDiff _computeDiff(_DiffPayload payload) {
    final parasA = _reconstructParagraphs(payload.chunksA);
    final parasB = _reconstructParagraphs(payload.chunksB);

    final wordCountA = parasA.fold<int>(0, (sum, p) => sum + countWords(p.text));
    final wordCountB = parasB.fold<int>(0, (sum, p) => sum + countWords(p.text));

    if (parasA.isEmpty && parasB.isEmpty) {
      return const _ComputedDiff(
        similarity: 1.0,
        totalAddedWords: 0,
        totalRemovedWords: 0,
        totalUnchangedParagraphs: 0,
        wordCountA: 0,
        wordCountB: 0,
        segments: [],
        changedPagesA: [],
        changedPagesB: [],
        truncatedForPerformance: false,
      );
    }

    var truncated = false;
    final List<_ParaOp> paraOps;
    if (parasA.length <= _maxParagraphsForExactLcs && parasB.length <= _maxParagraphsForExactLcs) {
      paraOps = _diffParagraphsLcs(parasA, parasB);
    } else {
      truncated = true;
      paraOps = _diffParagraphsWindowed(parasA, parasB);
    }

    final segments = <DiffSegment>[];
    final changedPagesA = <int>{};
    final changedPagesB = <int>{};
    var totalAdded = 0;
    var totalRemoved = 0;
    var totalUnchanged = 0;
    var hunkIndex = 0;

    var i = 0;
    while (i < paraOps.length) {
      if (paraOps[i].op == DiffOp.equal) {
        final unchangedTexts = <String>[];
        int? startPageA;
        int? endPageA;
        int? startPageB;
        int? endPageB;

        while (i < paraOps.length && paraOps[i].op == DiffOp.equal) {
          final a = paraOps[i].paraA!;
          final b = paraOps[i].paraB!;
          unchangedTexts.add(a.text);
          if (a.pageNumber != null) {
            startPageA ??= a.pageNumber;
            endPageA = a.pageNumber;
          }
          if (b.pageNumber != null) {
            startPageB ??= b.pageNumber;
            endPageB = b.pageNumber;
          }
          totalUnchanged += 1;
          i += 1;
        }

        segments.add(
          CollapsedUnchangedBlock(
            paragraphCount: unchangedTexts.length,
            startPageA: startPageA,
            endPageA: endPageA,
            startPageB: startPageB,
            endPageB: endPageB,
            paragraphs: unchangedTexts,
          ),
        );
      } else {
        final deletedParas = <AnchoredParagraph>[];
        final insertedParas = <AnchoredParagraph>[];

        while (i < paraOps.length && paraOps[i].op != DiffOp.equal) {
          if (paraOps[i].op == DiffOp.delete && paraOps[i].paraA != null) {
            deletedParas.add(paraOps[i].paraA!);
          } else if (paraOps[i].op == DiffOp.insert && paraOps[i].paraB != null) {
            insertedParas.add(paraOps[i].paraB!);
          }
          i += 1;
        }

        final textA = deletedParas.map((p) => p.text).join('\n\n');
        final textB = insertedParas.map((p) => p.text).join('\n\n');

        int? pageA;
        for (final p in deletedParas) {
          if (p.pageNumber != null) {
            pageA ??= p.pageNumber;
            changedPagesA.add(p.pageNumber!);
          }
        }
        int? pageB;
        for (final p in insertedParas) {
          if (p.pageNumber != null) {
            pageB ??= p.pageNumber;
            changedPagesB.add(p.pageNumber!);
          }
        }
        final heading =
            deletedParas.map((p) => p.heading).firstWhere((h) => h != null && h.isNotEmpty, orElse: () => null) ??
            insertedParas.map((p) => p.heading).firstWhere((h) => h != null && h.isNotEmpty, orElse: () => null);

        final wordDiff = _diffWords(textA, textB);
        totalAdded += wordDiff.addedWords;
        totalRemoved += wordDiff.removedWords;

        segments.add(
          DiffHunk(
            hunkIndex: hunkIndex++,
            pageA: pageA,
            pageB: pageB,
            heading: heading,
            spans: wordDiff.spans,
            textA: textA,
            textB: textB,
            addedWords: wordDiff.addedWords,
            removedWords: wordDiff.removedWords,
          ),
        );
      }
    }

    final totalWords = math.max(1, math.max(wordCountA, wordCountB));
    final changedWords = math.max(totalAdded, totalRemoved);
    final similarity = (1.0 - (changedWords / totalWords)).clamp(0.0, 1.0);

    final sortedPagesA = changedPagesA.toList()..sort();
    final sortedPagesB = changedPagesB.toList()..sort();

    return _ComputedDiff(
      similarity: similarity,
      totalAddedWords: totalAdded,
      totalRemovedWords: totalRemoved,
      totalUnchangedParagraphs: totalUnchanged,
      wordCountA: wordCountA,
      wordCountB: wordCountB,
      segments: segments,
      changedPagesA: sortedPagesA,
      changedPagesB: sortedPagesB,
      truncatedForPerformance: truncated,
    );
  }

  /// Standard O(M*N) LCS paragraph alignment for up to 450 paragraphs per doc.
  static List<_ParaOp> _diffParagraphsLcs(List<AnchoredParagraph> a, List<AnchoredParagraph> b) {
    final m = a.length;
    final n = b.length;

    // Trim matching prefix & suffix first so nearly-identical 400-paragraph PDFs run in O(N)!
    var prefix = 0;
    while (prefix < m && prefix < n && a[prefix].normalizedKey == b[prefix].normalizedKey) {
      prefix += 1;
    }
    var suffix = 0;
    while (suffix < (m - prefix) && suffix < (n - prefix) && a[m - 1 - suffix].normalizedKey == b[n - 1 - suffix].normalizedKey) {
      suffix += 1;
    }

    final ops = <_ParaOp>[for (var k = 0; k < prefix; k++) _ParaOp(DiffOp.equal, paraA: a[k], paraB: b[k])];

    final midA = a.sublist(prefix, m - suffix);
    final midB = b.sublist(prefix, n - suffix);
    final mm = midA.length;
    final nn = midB.length;

    if (mm == 0) {
      for (final p in midB) {
        ops.add(_ParaOp(DiffOp.insert, paraB: p));
      }
    } else if (nn == 0) {
      for (final p in midA) {
        ops.add(_ParaOp(DiffOp.delete, paraA: p));
      }
    } else {
      final stride = nn + 1;
      final dp = List<int>.filled((mm + 1) * stride, 0);
      for (var i = mm - 1; i >= 0; i--) {
        final keyA = midA[i].normalizedKey;
        for (var j = nn - 1; j >= 0; j--) {
          if (keyA == midB[j].normalizedKey) {
            dp[i * stride + j] = dp[(i + 1) * stride + (j + 1)] + 1;
          } else {
            final down = dp[(i + 1) * stride + j];
            final right = dp[i * stride + (j + 1)];
            dp[i * stride + j] = down >= right ? down : right;
          }
        }
      }

      var i = 0;
      var j = 0;
      while (i < mm && j < nn) {
        if (midA[i].normalizedKey == midB[j].normalizedKey) {
          ops.add(_ParaOp(DiffOp.equal, paraA: midA[i], paraB: midB[j]));
          i += 1;
          j += 1;
        } else if (dp[(i + 1) * stride + j] >= dp[i * stride + (j + 1)]) {
          ops.add(_ParaOp(DiffOp.delete, paraA: midA[i]));
          i += 1;
        } else {
          ops.add(_ParaOp(DiffOp.insert, paraB: midB[j]));
          j += 1;
        }
      }
      while (i < mm) {
        ops.add(_ParaOp(DiffOp.delete, paraA: midA[i++]));
      }
      while (j < nn) {
        ops.add(_ParaOp(DiffOp.insert, paraB: midB[j++]));
      }
    }

    for (var k = 0; k < suffix; k++) {
      ops.add(_ParaOp(DiffOp.equal, paraA: a[m - suffix + k], paraB: b[n - suffix + k]));
    }
    return ops;
  }

  /// Fast linear/windowed fallback for huge documents (>450 paragraphs) using
  /// hash-indexed lookahead synchronization.
  static List<_ParaOp> _diffParagraphsWindowed(List<AnchoredParagraph> a, List<AnchoredParagraph> b) {
    const lookahead = 40;
    final ops = <_ParaOp>[];
    var i = 0;
    var j = 0;
    while (i < a.length && j < b.length) {
      if (a[i].normalizedKey == b[j].normalizedKey) {
        ops.add(_ParaOp(DiffOp.equal, paraA: a[i], paraB: b[j]));
        i += 1;
        j += 1;
        continue;
      }

      // Look ahead in B for a[i], and in A for b[j], taking the closer sync point.
      var matchB = -1;
      for (var kb = j + 1; kb < math.min(b.length, j + lookahead); kb++) {
        if (b[kb].normalizedKey == a[i].normalizedKey) {
          matchB = kb;
          break;
        }
      }
      var matchA = -1;
      for (var ka = i + 1; ka < math.min(a.length, i + lookahead); ka++) {
        if (a[ka].normalizedKey == b[j].normalizedKey) {
          matchA = ka;
          break;
        }
      }

      if (matchB != -1 && (matchA == -1 || (matchB - j) <= (matchA - i))) {
        while (j < matchB) {
          ops.add(_ParaOp(DiffOp.insert, paraB: b[j++]));
        }
      } else if (matchA != -1) {
        while (i < matchA) {
          ops.add(_ParaOp(DiffOp.delete, paraA: a[i++]));
        }
      } else {
        ops.add(_ParaOp(DiffOp.delete, paraA: a[i++]));
        ops.add(_ParaOp(DiffOp.insert, paraB: b[j++]));
      }
    }
    while (i < a.length) {
      ops.add(_ParaOp(DiffOp.delete, paraA: a[i++]));
    }
    while (j < b.length) {
      ops.add(_ParaOp(DiffOp.insert, paraB: b[j++]));
    }
    return ops;
  }

  /// Word-level diff inside a changed hunk, preserving spacing & punctuation.
  static ({List<WordDiffSpan> spans, int addedWords, int removedWords}) _diffWords(String textA, String textB) {
    if (textA.isEmpty && textB.isEmpty) {
      return (spans: const [], addedWords: 0, removedWords: 0);
    }
    if (textA.isEmpty) {
      return (spans: [WordDiffSpan(op: DiffOp.insert, text: textB)], addedWords: countWords(textB), removedWords: 0);
    }
    if (textB.isEmpty) {
      return (spans: [WordDiffSpan(op: DiffOp.delete, text: textA)], addedWords: 0, removedWords: countWords(textA));
    }

    final tokensA = _tokenizePreservingLayout(textA);
    final tokensB = _tokenizePreservingLayout(textB);

    if (tokensA.length > _maxWordTokensPerHunk || tokensB.length > _maxWordTokensPerHunk) {
      return (
        spans: [
          WordDiffSpan(op: DiffOp.delete, text: textA),
          WordDiffSpan(op: DiffOp.insert, text: textB),
        ],
        addedWords: countWords(textB),
        removedWords: countWords(textA),
      );
    }

    final m = tokensA.length;
    final n = tokensB.length;

    var prefix = 0;
    while (prefix < m && prefix < n && tokensA[prefix].norm == tokensB[prefix].norm) {
      prefix += 1;
    }
    var suffix = 0;
    while (suffix < (m - prefix) && suffix < (n - prefix) && tokensA[m - 1 - suffix].norm == tokensB[n - 1 - suffix].norm) {
      suffix += 1;
    }

    final rawSpans = <WordDiffSpan>[];
    var added = 0;
    var removed = 0;

    void push(DiffOp op, _LayoutToken token) {
      if (op == DiffOp.insert && token.isWord) added += 1;
      if (op == DiffOp.delete && token.isWord) removed += 1;
      if (rawSpans.isNotEmpty && rawSpans.last.op == op) {
        final prev = rawSpans.removeLast();
        rawSpans.add(WordDiffSpan(op: op, text: '${prev.text}${token.raw}'));
      } else {
        rawSpans.add(WordDiffSpan(op: op, text: token.raw));
      }
    }

    for (var k = 0; k < prefix; k++) {
      push(DiffOp.equal, tokensB[k]);
    }

    final midA = tokensA.sublist(prefix, m - suffix);
    final midB = tokensB.sublist(prefix, n - suffix);
    final mm = midA.length;
    final nn = midB.length;

    if (mm == 0) {
      for (final tok in midB) {
        push(DiffOp.insert, tok);
      }
    } else if (nn == 0) {
      for (final tok in midA) {
        push(DiffOp.delete, tok);
      }
    } else {
      final stride = nn + 1;
      final dp = List<int>.filled((mm + 1) * stride, 0);
      for (var i = mm - 1; i >= 0; i--) {
        final normA = midA[i].norm;
        for (var j = nn - 1; j >= 0; j--) {
          if (normA == midB[j].norm) {
            dp[i * stride + j] = dp[(i + 1) * stride + (j + 1)] + 1;
          } else {
            final down = dp[(i + 1) * stride + j];
            final right = dp[i * stride + (j + 1)];
            dp[i * stride + j] = down >= right ? down : right;
          }
        }
      }

      var i = 0;
      var j = 0;
      while (i < mm && j < nn) {
        if (midA[i].norm == midB[j].norm) {
          push(DiffOp.equal, midB[j]);
          i += 1;
          j += 1;
        } else if (dp[(i + 1) * stride + j] >= dp[i * stride + (j + 1)]) {
          push(DiffOp.delete, midA[i]);
          i += 1;
        } else {
          push(DiffOp.insert, midB[j]);
          j += 1;
        }
      }
      while (i < mm) {
        push(DiffOp.delete, midA[i++]);
      }
      while (j < nn) {
        push(DiffOp.insert, midB[j++]);
      }
    }

    for (var k = 0; k < suffix; k++) {
      push(DiffOp.equal, tokensB[n - suffix + k]);
    }

    return (spans: rawSpans, addedWords: added, removedWords: removed);
  }

  static List<_LayoutToken> _tokenizePreservingLayout(String text) {
    final tokens = <_LayoutToken>[];
    for (final match in _tokenOrSpaceRegex.allMatches(text)) {
      final raw = match.group(0)!;
      final isSpace = raw.trim().isEmpty;
      final isWord = !isSpace && _wordTokenRegex.hasMatch(raw);
      final norm = isSpace ? ' ' : raw.toLowerCase();
      tokens.add(_LayoutToken(raw: raw, norm: norm, isWord: isWord));
    }
    return tokens;
  }
}

class _ChunkWire {
  final String text;
  final int? pageNumber;
  final String? heading;
  final int? startOffset;
  final int? endOffset;

  const _ChunkWire({required this.text, this.pageNumber, this.heading, this.startOffset, this.endOffset});
}

class _DiffPayload {
  final List<_ChunkWire> chunksA;
  final List<_ChunkWire> chunksB;

  const _DiffPayload({required this.chunksA, required this.chunksB});
}

class _ParaOp {
  final DiffOp op;
  final AnchoredParagraph? paraA;
  final AnchoredParagraph? paraB;

  const _ParaOp(this.op, {this.paraA, this.paraB});
}

class _LayoutToken {
  final String raw;
  final String norm;
  final bool isWord;

  const _LayoutToken({required this.raw, required this.norm, required this.isWord});
}

class _ComputedDiff {
  final double similarity;
  final int totalAddedWords;
  final int totalRemovedWords;
  final int totalUnchangedParagraphs;
  final int wordCountA;
  final int wordCountB;
  final List<DiffSegment> segments;
  final List<int> changedPagesA;
  final List<int> changedPagesB;
  final bool truncatedForPerformance;

  const _ComputedDiff({
    required this.similarity,
    required this.totalAddedWords,
    required this.totalRemovedWords,
    required this.totalUnchangedParagraphs,
    required this.wordCountA,
    required this.wordCountB,
    required this.segments,
    required this.changedPagesA,
    required this.changedPagesB,
    required this.truncatedForPerformance,
  });
}

/// Top-level isolate launcher so `Isolate.run` only captures pure sendable [payload]
/// and never closes over an enclosing instance or outer method context.
Future<_ComputedDiff> _computeDiffInIsolate(_DiffPayload payload, {required bool useRustAnalytics}) {
  return Isolate.run(() {
    if (useRustAnalytics) {
      final engine = FolioRustEngine.tryLoad();
      if (engine != null) {
        return _computeDiffWithOptionalRust(payload, analytics: FolioRustAnalytics(engine));
      }
    }
    return DocumentDiffService._computeDiff(payload);
  });
}

_ComputedDiff _computeDiffWithOptionalRust(_DiffPayload payload, {FolioRustAnalytics? analytics}) {
  if (analytics == null) {
    return DocumentDiffService._computeDiff(payload);
  }
  try {
    final raw = analytics.computeDocumentDiffJson({
      'chunksA': [
        for (final c in payload.chunksA)
          {'text': c.text, 'pageNumber': ?c.pageNumber, 'heading': ?c.heading, 'startOffset': ?c.startOffset, 'endOffset': ?c.endOffset},
      ],
      'chunksB': [
        for (final c in payload.chunksB)
          {'text': c.text, 'pageNumber': ?c.pageNumber, 'heading': ?c.heading, 'startOffset': ?c.startOffset, 'endOffset': ?c.endOffset},
      ],
    });
    return _decodeRustComputedDiff(raw);
  } catch (_) {
    return DocumentDiffService._computeDiff(payload);
  }
}

_ComputedDiff _decodeRustComputedDiff(Map<String, dynamic> map) {
  final segments = <DiffSegment>[];
  for (final rawSeg in (map['segments'] as List<dynamic>? ?? const [])) {
    final seg = rawSeg as Map<String, dynamic>;
    final kind = seg['kind'] as String?;
    if (kind == 'unchanged') {
      segments.add(
        CollapsedUnchangedBlock(
          paragraphCount: (seg['paragraphCount'] as num).toInt(),
          startPageA: (seg['startPageA'] as num?)?.toInt(),
          endPageA: (seg['endPageA'] as num?)?.toInt(),
          startPageB: (seg['startPageB'] as num?)?.toInt(),
          endPageB: (seg['endPageB'] as num?)?.toInt(),
          paragraphs: [for (final p in (seg['paragraphs'] as List<dynamic>? ?? const [])) p as String],
        ),
      );
    } else if (kind == 'hunk') {
      final spans = <WordDiffSpan>[
        for (final s in (seg['spans'] as List<dynamic>? ?? const []))
          WordDiffSpan(
            op: switch ((s as Map<String, dynamic>)['op'] as String?) {
              'insert' => DiffOp.insert,
              'delete' => DiffOp.delete,
              _ => DiffOp.equal,
            },
            text: s['text'] as String? ?? '',
          ),
      ];
      segments.add(
        DiffHunk(
          hunkIndex: (seg['hunkIndex'] as num).toInt(),
          pageA: (seg['pageA'] as num?)?.toInt(),
          pageB: (seg['pageB'] as num?)?.toInt(),
          heading: seg['heading'] as String?,
          spans: spans,
          textA: seg['textA'] as String? ?? '',
          textB: seg['textB'] as String? ?? '',
          addedWords: (seg['addedWords'] as num?)?.toInt() ?? 0,
          removedWords: (seg['removedWords'] as num?)?.toInt() ?? 0,
        ),
      );
    }
  }
  return _ComputedDiff(
    similarity: (map['similarity'] as num?)?.toDouble() ?? 1.0,
    totalAddedWords: (map['totalAddedWords'] as num?)?.toInt() ?? 0,
    totalRemovedWords: (map['totalRemovedWords'] as num?)?.toInt() ?? 0,
    totalUnchangedParagraphs: (map['totalUnchangedParagraphs'] as num?)?.toInt() ?? 0,
    wordCountA: (map['wordCountA'] as num?)?.toInt() ?? 0,
    wordCountB: (map['wordCountB'] as num?)?.toInt() ?? 0,
    segments: segments,
    changedPagesA: [for (final p in (map['changedPagesA'] as List<dynamic>? ?? const [])) (p as num).toInt()],
    changedPagesB: [for (final p in (map['changedPagesB'] as List<dynamic>? ?? const [])) (p as num).toInt()],
    truncatedForPerformance: map['truncatedForPerformance'] as bool? ?? false,
  );
}
