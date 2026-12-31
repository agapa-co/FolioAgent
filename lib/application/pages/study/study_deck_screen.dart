import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/ai/entities/study_flashcard.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/services/ai/orchestration/flashcard_generator_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Active Recall & Spaced-Repetition Study Deck screen.
///
/// Displays cited SM-2 flashcards grounded in verified `chunkId` anchors with
/// flip-to-reveal review, Again/Hard/Good/Easy ratings, jump-to-source citation,
/// offline generation from indexed documents, and Anki `.tsv`/`.csv`/Markdown export.
class StudyDeckScreen extends ConsumerStatefulWidget {
  const StudyDeckScreen({super.key});

  @override
  ConsumerState<StudyDeckScreen> createState() => _StudyDeckScreenState();
}

class _StudyDeckScreenState extends ConsumerState<StudyDeckScreen> {
  bool _showAnswer = false;
  bool _showHint = false;
  bool _onlyDue = true;
  int _activeIndex = 0;

  Future<void> _rateCard(StudyFlashcard card, StudyRating rating) async {
    final updated = Sm2Scheduler.review(card, rating);
    await ref.read(studyFlashcardRepositoryProvider).upsertFlashcards([updated]);
    if (!mounted) return;
    setState(() {
      _showAnswer = false;
      _showHint = false;
      _activeIndex = 0;
    });
    showAppToast('Scheduled next review in ${updated.intervalDays}d', type: ToastificationType.success);
  }

  Future<void> _generateFromLibrary() async {
    final docRepo = ref.read(documentRepositoryProvider);
    final cardRepo = ref.read(studyFlashcardRepositoryProvider);
    final docs = (await docRepo.getAllDocuments()).take(5).toList();
    if (docs.isEmpty) {
      showAppToast('Index at least one document before generating study cards', type: ToastificationType.warning);
      return;
    }
    final generated = <StudyFlashcard>[];
    for (final doc in docs) {
      final chunks = await docRepo.getDocumentChunks(doc.id);
      generated.addAll(FlashcardGeneratorService.generateOfflineFromChunks(document: doc, chunks: chunks, maxCards: 3));
    }
    if (generated.isEmpty) {
      showAppToast('No text chunks available for flashcard generation', type: ToastificationType.warning);
      return;
    }
    await cardRepo.upsertFlashcards(generated);
    showAppToast('Generated ${generated.length} cited study flashcards', type: ToastificationType.success);
  }

  Future<void> _exportDeck(List<StudyFlashcard> cards, String format) async {
    if (cards.isEmpty) return;
    final saver = ref.read(markdownFileSaverProvider);
    final (String filename, String content) = switch (format) {
      'tsv' => ('folio_anki_deck.tsv', Sm2Scheduler.exportToAnkiTsv(cards)),
      'csv' => ('folio_anki_deck.csv', Sm2Scheduler.exportToAnkiCsv(cards)),
      _ => ('folio_study_deck.md', Sm2Scheduler.exportToMarkdown(cards)),
    };
    final saved = await saver(suggestedName: filename, content: content);
    if (saved != null && saved.isNotEmpty) {
      showAppToast('Exported ${cards.length} cards to $saved', type: ToastificationType.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final allCards = ref.watch(studyFlashcardsProvider).asData?.value ?? const [];
    final now = DateTime.now().toUtc();
    final dueCards = [
      for (final c in allCards)
        if (c.isDueAt(now)) c,
    ];
    final deck = _onlyDue ? dueCards : allCards;
    final currentCard = deck.isEmpty ? null : deck[_activeIndex.clamp(0, deck.length - 1)];

    return Scaffold(
      key: const Key('study_deck_screen'),
      backgroundColor: colors.ground,
      appBar: AppBar(
        backgroundColor: colors.ground,
        title: Text('Study Deck', style: textTheme.titleLarge),
        actions: [
          IconButton(
            key: const Key('study_generate_offline_button'),
            tooltip: 'Generate cards from indexed docs',
            icon: const Icon(Icons.auto_awesome_rounded),
            onPressed: () => unawaited(_generateFromLibrary()),
          ),
          if (allCards.isNotEmpty)
            PopupMenuButton<String>(
              key: const Key('study_export_menu'),
              tooltip: 'Export deck',
              icon: const Icon(Icons.download_rounded),
              onSelected: (fmt) => unawaited(_exportDeck(allCards, fmt)),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'tsv', child: Text('Export Anki (.tsv)')),
                PopupMenuItem(value: 'csv', child: Text('Export Anki (.csv)')),
                PopupMenuItem(value: 'md', child: Text('Export Markdown (.md)')),
              ],
            ),
        ],
      ),
      body: CenteredPageBody(
        child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 48),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusPill(label: '${dueCards.length} due', tone: StatusPillTone.primary, filled: _onlyDue),
                StatusPill(label: '${allCards.length} total', tone: StatusPillTone.neutral),
                ShadButton.ghost(
                  size: ShadButtonSize.sm,
                  onPressed: () => setState(() {
                    _onlyDue = !_onlyDue;
                    _activeIndex = 0;
                    _showAnswer = false;
                    _showHint = false;
                  }),
                  child: Text(_onlyDue ? 'Show all cards' : 'Show due only'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (currentCard == null)
              DecoratedBox(
                decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
                child: EmptyState(
                  key: const Key('study_deck_empty_state'),
                  icon: Icons.school_rounded,
                  title: allCards.isEmpty ? 'No flashcards yet' : 'All due cards reviewed',
                  subtitle: allCards.isEmpty
                      ? 'Generate cited active-recall flashcards offline from your indexed library or via the AI Assistant.'
                      : 'Great work! Switch to "Show all cards" to review ahead of schedule.',
                  action: ShadButton(onPressed: () => unawaited(_generateFromLibrary()), child: const Text('Generate from library')),
                ),
              )
            else
              DecoratedBox(
                key: const Key('study_active_card'),
                decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          StatusPill(
                            label: 'Card ${(_activeIndex.clamp(0, deck.length - 1)) + 1} / ${deck.length}',
                            tone: StatusPillTone.neutral,
                          ),
                          const Spacer(),
                          ShadButton.ghost(
                            size: ShadButtonSize.sm,
                            leading: const Icon(Icons.description_rounded, size: AppIconSize.inline),
                            onPressed: () => context.push('/viewer/${Uri.encodeComponent(currentCard.documentId)}'),
                            child: Text(currentCard.documentFileName ?? 'Open source'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Text(currentCard.front, style: textTheme.headlineSmall),
                      if (currentCard.hint != null && currentCard.hint!.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        if (_showHint)
                          Text(
                            'Hint: ${currentCard.hint!}',
                            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontStyle: FontStyle.italic),
                          )
                        else
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ShadButton.ghost(
                              size: ShadButtonSize.sm,
                              onPressed: () => setState(() => _showHint = true),
                              child: const Text('Show hint'),
                            ),
                          ),
                      ],
                      const SizedBox(height: 20),
                      if (!_showAnswer)
                        ShadButton(
                          key: const Key('study_reveal_answer_button'),
                          onPressed: () => setState(() => _showAnswer = true),
                          child: const Text('Reveal answer'),
                        )
                      else ...[
                        Divider(color: colors.border),
                        const SizedBox(height: 12),
                        Text(currentCard.back, style: textTheme.bodyLarge),
                        const SizedBox(height: 24),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final rating in StudyRating.values)
                              ShadButton.secondary(
                                key: Key('study_rate_${rating.name}'),
                                size: ShadButtonSize.sm,
                                onPressed: () => unawaited(_rateCard(currentCard, rating)),
                                child: Text(rating.label),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
