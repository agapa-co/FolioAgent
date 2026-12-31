/// User recall quality rating for SM-2 spaced repetition review.
enum StudyRating {
  again(1, 'Again'),
  hard(3, 'Hard'),
  good(4, 'Good'),
  easy(5, 'Easy');

  final int quality;
  final String label;

  const StudyRating(this.quality, this.label);
}

/// Cited active-recall flashcard grounded in an indexed document chunk.
class StudyFlashcard {
  final String id;
  final String documentId;
  final String? chunkId;
  final String front;
  final String back;
  final String? hint;
  final DateTime dueAt;
  final double easeFactor;
  final int intervalDays;
  final int repetitions;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Optional hydrated display filename joined from `indexed_documents`.
  final String? documentFileName;

  const StudyFlashcard({
    required this.id,
    required this.documentId,
    this.chunkId,
    required this.front,
    required this.back,
    this.hint,
    required this.dueAt,
    this.easeFactor = 2.5,
    this.intervalDays = 0,
    this.repetitions = 0,
    required this.createdAt,
    required this.updatedAt,
    this.documentFileName,
  });

  bool isDueAt(DateTime now) => !dueAt.isAfter(now);

  StudyFlashcard copyWith({
    String? id,
    String? documentId,
    String? chunkId,
    String? front,
    String? back,
    String? hint,
    DateTime? dueAt,
    double? easeFactor,
    int? intervalDays,
    int? repetitions,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? documentFileName,
  }) {
    return StudyFlashcard(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      chunkId: chunkId ?? this.chunkId,
      front: front ?? this.front,
      back: back ?? this.back,
      hint: hint ?? this.hint,
      dueAt: dueAt ?? this.dueAt,
      easeFactor: easeFactor ?? this.easeFactor,
      intervalDays: intervalDays ?? this.intervalDays,
      repetitions: repetitions ?? this.repetitions,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      documentFileName: documentFileName ?? this.documentFileName,
    );
  }
}

/// Pure-Dart SM-2 spaced-repetition scheduler.
abstract final class Sm2Scheduler {
  static const double minEaseFactor = 1.3;

  static StudyFlashcard review(StudyFlashcard card, StudyRating rating, {DateTime? now}) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    final q = rating.quality;

    var ease = card.easeFactor + (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02));
    if (ease < minEaseFactor) ease = minEaseFactor;

    int nextReps;
    int nextIntervalDays;
    if (q < 3) {
      nextReps = 0;
      nextIntervalDays = 1;
    } else {
      nextReps = card.repetitions + 1;
      if (nextReps == 1) {
        nextIntervalDays = 1;
      } else if (nextReps == 2) {
        nextIntervalDays = 6;
      } else {
        nextIntervalDays = (card.intervalDays * ease).round().clamp(1, 3650);
      }
      if (rating == StudyRating.hard) {
        nextIntervalDays = (nextIntervalDays * 0.8).round().clamp(1, 3650);
      } else if (rating == StudyRating.easy) {
        nextIntervalDays = (nextIntervalDays * 1.3).round().clamp(1, 3650);
      }
    }

    return card.copyWith(
      repetitions: nextReps,
      intervalDays: nextIntervalDays,
      easeFactor: double.parse(ease.toStringAsFixed(3)),
      dueAt: timestamp.add(Duration(days: nextIntervalDays)),
      updatedAt: timestamp,
    );
  }

  /// Formats flashcards into Anki-importable TSV (`Front\tBack\tTags`).
  static String exportToAnkiTsv(List<StudyFlashcard> cards) {
    final buf = StringBuffer();
    for (final card in cards) {
      final front = _sanitizeTsvField(card.front);
      final backParts = <String>[
        card.back.trim(),
        if (card.hint != null && card.hint!.trim().isNotEmpty) 'Hint: ${card.hint!.trim()}',
        if (card.documentFileName != null && card.documentFileName!.isNotEmpty) 'Source: ${card.documentFileName}',
      ];
      final back = _sanitizeTsvField(backParts.join('\n\n'));
      final tag = card.documentFileName != null ? 'folioagent ${card.documentFileName!.replaceAll(RegExp(r'\s+'), '_')}' : 'folioagent';
      buf.writeln('$front\t$back\t$tag');
    }
    return buf.toString();
  }

  /// Formats flashcards into Anki-importable RFC-4180 CSV (`Front,Back,Hint,Source,DocumentId,ChunkId`).
  static String exportToAnkiCsv(List<StudyFlashcard> cards) {
    final buf = StringBuffer()..writeln('Front,Back,Hint,Source,DocumentId,ChunkId');
    for (final card in cards) {
      buf.writeln(
        [
          _escapeCsv(card.front),
          _escapeCsv(card.back),
          _escapeCsv(card.hint ?? ''),
          _escapeCsv(card.documentFileName ?? ''),
          _escapeCsv(card.documentId),
          _escapeCsv(card.chunkId ?? ''),
        ].join(','),
      );
    }
    return buf.toString();
  }

  /// Formats flashcards into a clean Markdown study deck with `folio://` source anchors.
  static String exportToMarkdown(List<StudyFlashcard> cards, {String title = 'FolioAgent Study Deck'}) {
    final buf = StringBuffer()
      ..writeln('# $title')
      ..writeln();
    for (var i = 0; i < cards.length; i++) {
      final c = cards[i];
      buf.writeln('## Card ${i + 1}');
      buf.writeln('**Q:** ${c.front.trim()}');
      buf.writeln();
      buf.writeln('**A:** ${c.back.trim()}');
      if (c.hint != null && c.hint!.trim().isNotEmpty) {
        buf.writeln();
        buf.writeln('> Hint: ${c.hint!.trim()}');
      }
      final sourceLabel = c.documentFileName ?? c.documentId;
      buf.writeln();
      buf.writeln('_Source: [$sourceLabel](folio://viewer/${Uri.encodeComponent(c.documentId)})_');
      buf.writeln();
    }
    return buf.toString();
  }

  static String _sanitizeTsvField(String raw) => raw.replaceAll('\t', ' ').replaceAll('\r\n', '<br>').replaceAll('\n', '<br>');

  static String _escapeCsv(String raw) {
    if (raw.contains(',') || raw.contains('"') || raw.contains('\n') || raw.contains('\r')) {
      return '"${raw.replaceAll('"', '""')}"';
    }
    return raw;
  }
}

/// Repository port for persisted [StudyFlashcard] decks.
abstract interface class IStudyFlashcardRepository {
  Stream<List<StudyFlashcard>> watchAllFlashcards();
  Future<List<StudyFlashcard>> getAllFlashcards();
  Future<List<StudyFlashcard>> getDueFlashcards({DateTime? now});
  Future<List<StudyFlashcard>> getFlashcardsForDocument(String documentId);
  Future<void> upsertFlashcards(List<StudyFlashcard> cards);
  Future<void> deleteFlashcard(String id);
}
