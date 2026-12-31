import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/core/widgets/overlays/quick_search_overlay.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/external_consent_dialog.dart';
import 'package:folio_agent/application/pages/graph/knowledge_graph_screen.dart';
import 'package:folio_agent/application/pages/library/activity_timeline_screen.dart';
import 'package:folio_agent/application/pages/study/study_deck_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/audio_transcript_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/email_web_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/panels/knowledge_annotation_panel.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/ai/entities/ephemeral_attachment.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/indexed_document.dart';
import 'package:folio_agent/domain/platform/i_speech_to_text_engine.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/services/parsers/text/web_email_parsers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapWithApp(Widget child, FolioDatabase db) {
  return ProviderScope(
    overrides: [folioDatabaseProvider.overrideWithValue(db)],
    child: ShadApp(themeMode: ThemeMode.light, theme: AppTheme.lightTheme, materialThemeBuilder: AppTheme.material, home: child),
  );
}

void main() {
  group('Widget Smoke Tests — Viewers, Active Reading, Study Deck, Graph, Activity & Vision Consent', () {
    testWidgets('EmailWebViewerScreen & AudioTranscriptViewerScreen render cleanly', (tester) async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final doc = IndexedDocument(
        id: 'd1',
        folderId: 'f1',
        locator: DocumentLocator.nativePath('/tmp/mail.eml'),
        relativePath: 'mail.eml',
        fileName: 'mail.eml',
        mimeType: 'message/rfc822',
        fileSize: 512,
        lastModified: DateTime.utc(2026),
      );

      await tester.pumpWidget(
        _wrapWithApp(
          EmailWebViewerScreen(
            document: doc,
            folderName: 'Inbox',
            model: const WebEmailDocumentModel(
              isEmail: true,
              title: 'Quarterly Review',
              encoding: 'utf-8',
              rawText: 'Body text',
              emailMessages: [
                EmailMessageModel(
                  subject: 'Quarterly Review',
                  from: 'alice@example.com',
                  to: 'bob@example.com',
                  attachments: ['report.pdf'],
                  bodyBlocks: [WebEmailTextBlock(text: 'Offline sanitized email body.', startOffset: 0, endOffset: 29)],
                ),
              ],
            ),
          ),
          db,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('email_web_viewer_screen')), findsOneWidget);
      expect(find.text('Offline sanitized email body.'), findsOneWidget);

      await tester.pumpWidget(
        _wrapWithApp(
          AudioTranscriptViewerScreen(
            document: doc,
            folderName: 'Voice',
            durationMs: 15000,
            waveformPeaks: const [0.3, 0.8, 0.4, 0.6],
            segments: const [
              AudioTranscriptSegment(startMs: 0, endMs: 7000, text: 'First voice segment.'),
              AudioTranscriptSegment(startMs: 7000, endMs: 15000, text: 'Second voice segment.'),
            ],
          ),
          db,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('audio_transcript_viewer_screen')), findsOneWidget);
      expect(find.text('First voice segment.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('audio_segment_1')));
      await tester.pump();
      expect(find.text('00:07 / 00:15'), findsOneWidget);
    });

    testWidgets('KnowledgeAnnotationPanel, StudyDeckScreen, KnowledgeGraphScreen, ActivityTimeline & Vision Consent render cleanly', (
      tester,
    ) async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final doc = IndexedDocument(
        id: 'd1',
        folderId: 'f1',
        locator: DocumentLocator.nativePath('/tmp/spec.md'),
        relativePath: 'spec.md',
        fileName: 'spec.md',
        mimeType: 'text/markdown',
        fileSize: 120,
        lastModified: DateTime.utc(2026),
      );

      await tester.pumpWidget(_wrapWithApp(Scaffold(body: KnowledgeAnnotationPanel(document: doc)), db));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('knowledge_annotation_panel')), findsOneWidget);

      await tester.pumpWidget(_wrapWithApp(const StudyDeckScreen(), db));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('study_deck_screen')), findsOneWidget);

      await tester.pumpWidget(_wrapWithApp(const KnowledgeGraphScreen(), db));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('knowledge_graph_screen')), findsOneWidget);

      await tester.pumpWidget(_wrapWithApp(const ActivityTimelineScreen(), db));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activity_timeline_screen')), findsOneWidget);

      await tester.pumpWidget(_wrapWithApp(const Scaffold(body: QuickSearchOverlay()), db));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quick_search_overlay')), findsOneWidget);

      // Verify ExternalVisionConsentDialog displays exact image count, resolution, and host
      bool? approved;
      await tester.pumpWidget(
        _wrapWithApp(
          Builder(
            builder: (ctx) => Scaffold(
              body: ShadButton(
                key: const Key('trigger_vision_consent'),
                onPressed: () async {
                  approved = await showExternalVisionConsentDialog(
                    ctx,
                    providerName: 'OpenAI Vision',
                    endpoint: 'https://api.openai.com/v1',
                    images: [
                      ChatImageAttachment(label: 'Slide 3', mimeType: 'image/png', bytes: Uint8List(2048), width: 1280, height: 720),
                    ],
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
          db,
        ),
      );
      await tester.tap(find.byKey(const Key('trigger_vision_consent')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('external_vision_consent_dialog')), findsOneWidget);
      expect(find.textContaining('1 image → api.openai.com'), findsOneWidget);
      expect(find.textContaining('1280x720 px'), findsOneWidget);
      await tester.tap(find.byKey(const Key('external_vision_consent_cancel')));
      await tester.pumpAndSettle();
      expect(approved, isFalse);
    });
  });
}
