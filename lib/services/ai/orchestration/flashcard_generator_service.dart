import 'dart:convert';

import 'package:folio_agent/domain/ai/entities/study_flashcard.dart';
import 'package:folio_agent/domain/documents/entities/document_chunk.dart';
import 'package:folio_agent/domain/documents/entities/indexed_document.dart';
import 'package:uuid/uuid.dart';

/// Generates cited active-recall [StudyFlashcard] decks and structured Study Guides
/// grounded in verified `chunkId` anchors.
class FlashcardGeneratorService {
  static const Uuid _uuid = Uuid();

  /// Parses LLM-generated JSON or Q:/A: markdown flashcards and verifies/anchors
  /// each card to a valid [DocumentChunk] ID from [chunks].
  static List<StudyFlashcard> parseFlashcardsFromModelOutput({
    required String rawOutput,
    required IndexedDocument document,
    required List<DocumentChunk> chunks,
    DateTime? now,
  }) {
    final ts = (now ?? DateTime.now()).toUtc();
    final chunkIds = {for (final c in chunks) c.id};
    final fallbackChunkId = chunks.isNotEmpty ? chunks.first.id : null;
    final cards = <StudyFlashcard>[];

    // Strategy 1: JSON array (`[{"front": "...", "back": "...", "hint": "...", "chunkId": "..."}]`)
    final jsonStart = rawOutput.indexOf('[');
    final jsonEnd = rawOutput.lastIndexOf(']');
    if (jsonStart >= 0 && jsonEnd > jsonStart) {
      try {
        final decoded = jsonDecode(rawOutput.substring(jsonStart, jsonEnd + 1));
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final front = (item['front'] ?? item['question'] ?? '').toString().trim();
            final back = (item['back'] ?? item['answer'] ?? '').toString().trim();
            final hint = item['hint']?.toString().trim();
            final rawChunk = item['chunkId']?.toString().trim();
            if (front.isEmpty || back.isEmpty) continue;
            final verifiedChunkId = (rawChunk != null && chunkIds.contains(rawChunk)) ? rawChunk : fallbackChunkId;
            cards.add(
              StudyFlashcard(
                id: _uuid.v4(),
                documentId: document.id,
                chunkId: verifiedChunkId,
                front: front,
                back: back,
                hint: (hint != null && hint.isNotEmpty) ? hint : null,
                dueAt: ts,
                createdAt: ts,
                updatedAt: ts,
                documentFileName: document.fileName,
              ),
            );
          }
        }
      } catch (_) {}
    }

    if (cards.isNotEmpty) return cards;

    // Strategy 2: Q:... / A:... blocks
    final qaRe = RegExp(
      r'(?:^|\n)\s*(?:\*\*)?Q(?:\d+)?(?:\*\*)?:\s*(.+?)\n\s*(?:\*\*)?A(?:\d+)?(?:\*\*)?:\s*(.+?)(?=\n\s*(?:\*\*)?Q|\s*$)',
      dotAll: true,
    );
    for (final m in qaRe.allMatches(rawOutput)) {
      final front = m.group(1)?.trim() ?? '';
      final back = m.group(2)?.trim() ?? '';
      if (front.isEmpty || back.isEmpty) continue;
      cards.add(
        StudyFlashcard(
          id: _uuid.v4(),
          documentId: document.id,
          chunkId: fallbackChunkId,
          front: front,
          back: back,
          dueAt: ts,
          createdAt: ts,
          updatedAt: ts,
          documentFileName: document.fileName,
        ),
      );
    }

    return cards;
  }

  /// Deterministically generates offline cited study flashcards directly from indexed
  /// document chunks (zero LLM required), preserving exact `chunkId` anchors.
  static List<StudyFlashcard> generateOfflineFromChunks({
    required IndexedDocument document,
    required List<DocumentChunk> chunks,
    int maxCards = 12,
    DateTime? now,
  }) {
    final ts = (now ?? DateTime.now()).toUtc();
    final cards = <StudyFlashcard>[];

    for (final chunk in chunks) {
      if (cards.length >= maxCards) break;
      final text = chunk.extractedText.trim();
      if (text.length < 24) continue;
      final heading = chunk.heading?.trim();
      final firstSentenceEnd = text.indexOf(RegExp(r'[.!?]\s'));
      final summary = firstSentenceEnd > 20
          ? text.substring(0, firstSentenceEnd + 1)
          : (text.length > 260 ? '${text.substring(0, 257)}...' : text);
      final front = (heading != null && heading.isNotEmpty)
          ? 'What are the key points covered under "$heading" in ${document.fileName}?'
          : 'Summarize section ${chunk.chunkIndex + 1} of ${document.fileName}.';
      final hint = chunk.pageNumber != null
          ? 'See Page ${chunk.pageNumber}'
          : (heading != null && heading.isNotEmpty ? 'Section: $heading' : null);
      cards.add(
        StudyFlashcard(
          id: _uuid.v4(),
          documentId: document.id,
          chunkId: chunk.id,
          front: front,
          back: summary,
          hint: hint,
          dueAt: ts,
          createdAt: ts,
          updatedAt: ts,
          documentFileName: document.fileName,
        ),
      );
    }
    return cards;
  }
}
