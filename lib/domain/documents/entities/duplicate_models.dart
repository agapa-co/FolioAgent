import 'package:folio_agent/domain/documents/entities/indexed_document.dart';

/// How a duplicate group was identified.
enum DuplicateMatchKind {
  /// Byte-for-byte identical files (matching file size + SHA-256).
  exactBinary,

  /// Different binary files (e.g. re-exported PDF or DOCX vs PDF) with identical extracted text.
  exactText,

  /// Documents sharing most of their word shingles with minor edits (e.g. a few words changed).
  nearDuplicate,

  /// Opt-in embedding-based semantic match (e.g. paraphrased or re-OCR'd copies).
  semanticSimilar;

  String get displayLabel => switch (this) {
    DuplicateMatchKind.exactBinary => 'Exact duplicate',
    DuplicateMatchKind.exactText => 'Same text',
    DuplicateMatchKind.nearDuplicate => 'Near-duplicate',
    DuplicateMatchKind.semanticSimilar => 'Semantically similar',
  };

  bool get isExact => this == DuplicateMatchKind.exactBinary || this == DuplicateMatchKind.exactText;
}

/// User-selectable sensitivity preset for near-duplicate and semantic matching.
enum DuplicateSensitivity {
  strict(label: 'Strict (92%)', shortLabel: 'Strict', lexicalThreshold: 0.92, semanticThreshold: 0.95),
  balanced(label: 'Balanced (80%)', shortLabel: 'Balanced', lexicalThreshold: 0.80, semanticThreshold: 0.91),
  broad(label: 'Broad (65%)', shortLabel: 'Broad', lexicalThreshold: 0.65, semanticThreshold: 0.86);

  final String label;
  final String shortLabel;
  final double lexicalThreshold;
  final double semanticThreshold;

  const DuplicateSensitivity({
    required this.label,
    required this.shortLabel,
    required this.lexicalThreshold,
    required this.semanticThreshold,
  });
}

/// One file belonging to a [DuplicateGroup].
class DuplicateMember {
  final IndexedDocument document;
  final String folderName;
  final int wordCount;
  final int? pageCount;

  /// Advisory hint suggesting which copy is newest / most complete. Never auto-deletes.
  final bool isRecommendedKeep;
  final String? keepReason;

  const DuplicateMember({
    required this.document,
    required this.folderName,
    this.wordCount = 0,
    this.pageCount,
    this.isRecommendedKeep = false,
    this.keepReason,
  });

  DuplicateMember copyWith({
    IndexedDocument? document,
    String? folderName,
    int? wordCount,
    int? pageCount,
    bool? isRecommendedKeep,
    String? keepReason,
  }) {
    return DuplicateMember(
      document: document ?? this.document,
      folderName: folderName ?? this.folderName,
      wordCount: wordCount ?? this.wordCount,
      pageCount: pageCount ?? this.pageCount,
      isRecommendedKeep: isRecommendedKeep ?? this.isRecommendedKeep,
      keepReason: keepReason ?? this.keepReason,
    );
  }
}

/// Cluster of 2 or more duplicate or near-duplicate files.
class DuplicateGroup {
  final String id;
  final DuplicateMatchKind matchKind;

  /// Similarity score in `0.0..1.0` (`1.0` for exact binary / exact text).
  final double similarity;
  final List<DuplicateMember> members;

  DuplicateGroup({required this.id, required this.matchKind, required this.similarity, required this.members});

  late final int similarityPercent = (similarity.clamp(0.0, 1.0) * 100).round();

  /// Estimated disk space reclaimable if the user keeps the single recommended copy.
  late final int reclaimableBytes = _computeReclaimableBytes();

  int _computeReclaimableBytes() {
    if (members.length < 2) return 0;
    var total = 0;
    int? kept;
    for (final m in members) {
      total += m.document.fileSize;
      if (kept == null && m.isRecommendedKeep) {
        kept = m.document.fileSize;
      }
    }
    final keptSize = kept ?? members.first.document.fileSize;
    return (total - keptSize).clamp(0, total);
  }

  /// Returns a copy with [documentId] removed, or `null` if fewer than 2 members remain.
  DuplicateGroup? withoutDocument(String documentId) {
    final remaining = [
      for (final m in members)
        if (m.document.id != documentId) m,
    ];
    if (remaining.length < 2) return null;
    return DuplicateGroup(id: id, matchKind: matchKind, similarity: similarity, members: remaining);
  }
}

/// Phase reported during a duplicate scan.
enum DuplicateScanPhase { collecting, hashingExact, fingerprinting, semanticAnalysis, clustering, done }

/// Live progress snapshot emitted by duplicate scanning.
class DuplicateScanProgress {
  final DuplicateScanPhase phase;
  final int processedCount;
  final int totalCount;
  final String stageMessage;

  const DuplicateScanProgress({required this.phase, this.processedCount = 0, this.totalCount = 0, required this.stageMessage});

  double? get fraction => totalCount <= 0 ? null : (processedCount / totalCount).clamp(0.0, 1.0);
}

class _DuplicateScanIndex {
  final int exactBinaryGroupCount;
  final int exactTextGroupCount;
  final int nearDuplicateGroupCount;
  final int semanticGroupCount;
  final int totalReclaimableBytes;
  final List<DuplicateGroup> exactGroups;
  final List<DuplicateGroup> nearGroups;
  final List<DuplicateGroup> semanticGroups;
  final Map<String, DuplicateGroup> groupsById;

  const _DuplicateScanIndex({
    required this.exactBinaryGroupCount,
    required this.exactTextGroupCount,
    required this.nearDuplicateGroupCount,
    required this.semanticGroupCount,
    required this.totalReclaimableBytes,
    required this.exactGroups,
    required this.nearGroups,
    required this.semanticGroups,
    required this.groupsById,
  });

  factory _DuplicateScanIndex.build(List<DuplicateGroup> groups) {
    var exactBinary = 0;
    var exactText = 0;
    var near = 0;
    var semantic = 0;
    var reclaimable = 0;
    final exactList = <DuplicateGroup>[];
    final nearList = <DuplicateGroup>[];
    final semanticList = <DuplicateGroup>[];
    final byId = <String, DuplicateGroup>{};

    for (final g in groups) {
      byId[g.id] = g;
      reclaimable += g.reclaimableBytes;
      switch (g.matchKind) {
        case DuplicateMatchKind.exactBinary:
          exactBinary += 1;
          exactList.add(g);
        case DuplicateMatchKind.exactText:
          exactText += 1;
          exactList.add(g);
        case DuplicateMatchKind.nearDuplicate:
          near += 1;
          nearList.add(g);
        case DuplicateMatchKind.semanticSimilar:
          semantic += 1;
          semanticList.add(g);
      }
    }

    return _DuplicateScanIndex(
      exactBinaryGroupCount: exactBinary,
      exactTextGroupCount: exactText,
      nearDuplicateGroupCount: near,
      semanticGroupCount: semantic,
      totalReclaimableBytes: reclaimable,
      exactGroups: exactList,
      nearGroups: nearList,
      semanticGroups: semanticList,
      groupsById: byId,
    );
  }
}

/// Summary output of a completed duplicate scan.
class DuplicateScanResult {
  final List<DuplicateGroup> groups;
  final int totalScannedFiles;
  final bool usedSemanticAnalysis;
  final DuplicateSensitivity sensitivity;
  final DateTime scannedAt;

  DuplicateScanResult({
    required this.groups,
    required this.totalScannedFiles,
    this.usedSemanticAnalysis = false,
    this.sensitivity = DuplicateSensitivity.balanced,
    required this.scannedAt,
  });

  late final _DuplicateScanIndex _index = _DuplicateScanIndex.build(groups);

  int get exactBinaryGroupCount => _index.exactBinaryGroupCount;
  int get exactTextGroupCount => _index.exactTextGroupCount;
  int get nearDuplicateGroupCount => _index.nearDuplicateGroupCount;
  int get semanticGroupCount => _index.semanticGroupCount;

  int get totalExactGroups => _index.exactBinaryGroupCount + _index.exactTextGroupCount;
  int get totalSimilarGroups => _index.nearDuplicateGroupCount + _index.semanticGroupCount;

  int get totalReclaimableBytes => _index.totalReclaimableBytes;

  List<DuplicateGroup> get exactGroups => _index.exactGroups;
  List<DuplicateGroup> get nearGroups => _index.nearGroups;
  List<DuplicateGroup> get semanticGroups => _index.semanticGroups;

  DuplicateGroup? groupById(String id) => _index.groupsById[id];

  /// Returns an updated result after removing [documentId] from all groups.
  DuplicateScanResult withoutDocument(String documentId) {
    final nextGroups = <DuplicateGroup>[];
    for (final group in groups) {
      final updated = group.withoutDocument(documentId);
      if (updated != null) {
        nextGroups.add(updated);
      }
    }
    return DuplicateScanResult(
      groups: nextGroups,
      totalScannedFiles: totalScannedFiles,
      usedSemanticAnalysis: usedSemanticAnalysis,
      sensitivity: sensitivity,
      scannedAt: scannedAt,
    );
  }
}

/// Cooperative cancellation token for long-running duplicate scans.
class DuplicateScanCancellationToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }
}

/// Word-level diff operation.
enum DiffOp { equal, delete, insert }

/// A contiguous span of text inside a changed paragraph hunk.
class WordDiffSpan {
  final DiffOp op;
  final String text;

  const WordDiffSpan({required this.op, required this.text});
}

/// Element of a document comparison timeline (either a changed hunk or a collapsed unchanged run).
sealed class DiffSegment {
  const DiffSegment();
}

/// A changed passage between File A and File B with word-level inline highlights and page anchors.
class DiffHunk extends DiffSegment {
  final int hunkIndex;
  final int? pageA;
  final int? pageB;
  final String? heading;
  final List<WordDiffSpan> spans;
  final String textA;
  final String textB;
  final int addedWords;
  final int removedWords;

  const DiffHunk({
    required this.hunkIndex,
    this.pageA,
    this.pageB,
    this.heading,
    required this.spans,
    required this.textA,
    required this.textB,
    required this.addedWords,
    required this.removedWords,
  });
}

/// A run of identical paragraphs collapsed by default in "Changes only" view.
class CollapsedUnchangedBlock extends DiffSegment {
  final int paragraphCount;
  final int? startPageA;
  final int? endPageA;
  final int? startPageB;
  final int? endPageB;
  final List<String> paragraphs;

  const CollapsedUnchangedBlock({
    required this.paragraphCount,
    this.startPageA,
    this.endPageA,
    this.startPageB,
    this.endPageB,
    required this.paragraphs,
  });

  String get pageRangeLabel {
    final start = startPageA ?? startPageB;
    final end = endPageA ?? endPageB;
    if (start == null) return '';
    if (end == null || end == start) return 'Page $start';
    return 'Pages $start–$end';
  }
}

/// Full structured diff result between two documents (`docA` vs `docB`).
class DocumentDiffResult {
  final IndexedDocument docA;
  final IndexedDocument docB;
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

  const DocumentDiffResult({
    required this.docA,
    required this.docB,
    required this.similarity,
    required this.totalAddedWords,
    required this.totalRemovedWords,
    required this.totalUnchangedParagraphs,
    required this.wordCountA,
    required this.wordCountB,
    required this.segments,
    this.changedPagesA = const [],
    this.changedPagesB = const [],
    this.truncatedForPerformance = false,
  });

  List<DiffHunk> get hunks => segments.whereType<DiffHunk>().toList();

  bool get hasTextDifferences => hunks.isNotEmpty;

  bool get areBothPdfs => docA.fileExtension == 'pdf' && docB.fileExtension == 'pdf';
}
