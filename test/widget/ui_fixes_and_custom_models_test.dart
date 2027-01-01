import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/models/model_catalog_entry.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('UI fixes, ShadSelect sizing, mobile Dock overlays, and custom models', () {
    late FolioDatabase db;
    late Directory tempRoot;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Globals.init();
      tempRoot = await Directory.systemTemp.createTemp('folio_ui_fixes_');
      db = FolioDatabase.inMemory();
    });

    tearDown(() async {
      await db.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    Future<void> pumpFolioApp(WidgetTester tester, {required String initialLocation, Size size = const Size(390, 844)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final router = createAppRouter(initialLocation: initialLocation, navigatorKey: GlobalKey<NavigatorState>());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [folioDatabaseProvider.overrideWithValue(db), modelStorageRootProvider.overrideWithValue(() async => tempRoot)],
          child: App(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('ShadSelect popup menu expands beyond a narrow auto-sized trigger', (tester) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String selected = 'Off';
      await tester.pumpWidget(
        ShadApp(
          theme: AppTheme.lightTheme,
          materialThemeBuilder: AppTheme.material,
          home: Scaffold(
            body: Align(
              alignment: AlignmentDirectional.topStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.all(16),
                child: ShadSelect<String>(
                  key: const Key('narrow_select'),
                  initialValue: selected,
                  selectedOptionBuilder: (_, v) => Text(v),
                  options: const [
                    ShadOption(value: 'Off', child: Text('Off')),
                    ShadOption(value: '24h', child: Text('Every 24 hours in background')),
                  ],
                  onChanged: (v) {
                    if (v != null) selected = v;
                  },
                ),
              ),
            ),
          ),
        ),
      );

      final triggerWidth = tester.getSize(find.byKey(const Key('narrow_select'))).width;
      await tester.tap(find.byKey(const Key('narrow_select')));
      await tester.pumpAndSettle();

      final longOptionFinder = find.text('Every 24 hours in background');
      expect(longOptionFinder, findsOneWidget);
      final menuItemWidth = tester.getSize(find.ancestor(of: longOptionFinder, matching: find.byType(PopupMenuItem<String>))).width;
      expect(menuItemWidth, greaterThan(triggerWidth));
    });

    testWidgets('Search screen shows Scan & Index button when folders exist', (tester) async {
      final folderDir = Directory('${tempRoot.path}/notes')..createSync(recursive: true);
      await DriftFolderRepository(db).addFolder(displayName: 'Notes', locator: DocumentLocator.nativePath(folderDir.path));

      await pumpFolioApp(tester, initialLocation: '/search', size: const Size(390, 844));
      expect(find.byKey(const Key('search_scan_and_index_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('search_scan_and_index_button')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Mobile AI Assistant drawer and composer dropdown render above floating Dock', (tester) async {
      final now = DateTime.now().toUtc();
      await db.conversationsDao.upsertConversation(
        AgentConversationsCompanion.insert(
          id: 'conv_1',
          title: 'Test Conversation',
          createdAt: now,
          updatedAt: now,
          agentMode: const Value('hybrid'),
        ),
      );

      await pumpFolioApp(tester, initialLocation: '/assistant', size: const Size(390, 844));
      expect(find.byKey(const Key('compact_navigation_dock')), findsOneWidget);

      // Open composer mode dropdown -> option must be hittable above the Dock.
      await tester.tap(find.byKey(const Key('chat_mode_menu')));
      await tester.pumpAndSettle();
      final docOnlyKey = Key('chat_mode_${AgentMode.documentOnly.storageKey}');
      expect(find.byKey(docOnlyKey), findsOneWidget);
      await tester.tap(find.byKey(docOnlyKey));
      await tester.pumpAndSettle();

      // Open conversations drawer -> overlay drawer and Clear all history button must be hittable above Dock.
      await tester.tap(find.byKey(const Key('chat_open_drawer_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat_conversations_overlay_drawer')), findsOneWidget);
      final clearAllBtn = find.byKey(const Key('chat_clear_all_history_button'));
      expect(clearAllBtn, findsOneWidget);

      // Tapping Clear all history opens the confirm dialog (proves Dock is NOT intercepting taps!).
      await tester.tap(clearAllBtn);
      await tester.pumpAndSettle();
      expect(find.text('Clear all conversation history?'), findsOneWidget);
    });

    testWidgets('ModelsScreen shows PaddleOCR-VL 1.8 and custom Import + URL actions across all 4 roles', (tester) async {
      await pumpFolioApp(tester, initialLocation: '/settings/models', size: const Size(1280, 800));

      // Embedding tab
      expect(find.byKey(const Key('models_import_onnx_button')), findsOneWidget);
      expect(find.byKey(const Key('models_custom_url_onnx_button')), findsOneWidget);

      // Chat LLM tab
      await tester.ensureVisible(find.byKey(const Key('models_role_chatLlm')));
      await tester.tap(find.byKey(const Key('models_role_chatLlm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('models_import_gguf_button')), findsOneWidget);
      expect(find.byKey(const Key('models_custom_url_button')), findsOneWidget);

      // Reranker tab
      await tester.ensureVisible(find.byKey(const Key('models_role_reranker')));
      await tester.tap(find.byKey(const Key('models_role_reranker')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('models_import_onnx_button')), findsOneWidget);
      expect(find.byKey(const Key('models_custom_url_onnx_button')), findsOneWidget);

      // OCR tab
      await tester.ensureVisible(find.byKey(const Key('models_role_ocr')));
      await tester.tap(find.byKey(const Key('models_role_ocr')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('models_active_ocr_status_card')), findsOneWidget);
      expect(find.byKey(const Key('models_active_ocr_name')), findsOneWidget);
      expect(find.byKey(const Key('models_import_traineddata_button')), findsOneWidget);
      expect(find.byKey(const Key('models_custom_url_ocr_button')), findsOneWidget);
      expect(find.byKey(const Key('ocr_tier_filter_all')), findsOneWidget);
      for (final tier in OcrHardwareTier.values) {
        expect(find.byKey(Key('ocr_tier_filter_${tier.name}')), findsOneWidget);
        expect(find.byKey(Key('ocr_tier_group_${tier.name}')), findsOneWidget);
      }
      expect(find.byKey(Key('catalog_model_${VlmOcrCatalog.paddleOcrVl18GgufId}')), findsOneWidget);
      expect(find.byKey(Key('catalog_model_${VlmOcrCatalog.lightOnOcr34bGgufId}')), findsOneWidget);
      expect(find.byKey(Key('catalog_model_${VlmOcrCatalog.qwen3527bOcrGgufId}')), findsOneWidget);
      expect(find.textContaining('PaddleOCR-VL 1.8'), findsOneWidget);

      // Tapping a tier pill filters down to that tier cleanly.
      await tester.ensureVisible(find.byKey(const Key('ocr_tier_filter_high')));
      await tester.tap(find.byKey(const Key('ocr_tier_filter_high')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ocr_tier_group_high')), findsOneWidget);
      expect(find.byKey(const Key('ocr_tier_group_ultra')), findsNothing);
      expect(find.byKey(Key('catalog_model_${VlmOcrCatalog.lightOnOcr34bGgufId}')), findsOneWidget);
      expect(find.byKey(Key('catalog_model_${VlmOcrCatalog.chandraOcr2GgufId}')), findsOneWidget);
    });

    testWidgets('Accent color selector works in General Settings and toasts stay inverse monochrome', (tester) async {
      await pumpFolioApp(tester, initialLocation: '/settings/general', size: const Size(412, 844));
      expect(find.byKey(const Key('settings_accent_color_selector')), findsOneWidget);

      await tester.tap(find.byKey(const Key('accent_preset_cobalt')));
      await tester.pumpAndSettle();

      // Verify AppToastCard uses inverse monochrome foreground/background even under Cobalt accent.
      await tester.pumpWidget(
        ShadApp(
          theme: AppTheme.lightThemeFor(AppAccentColor.cobalt),
          materialThemeBuilder: AppTheme.material,
          home: const Scaffold(
            body: Center(child: AppToastCard(message: 'Saved')),
          ),
        ),
      );
      final container = tester.widget<Container>(find.descendant(of: find.byType(AppToastCard), matching: find.byType(Container)));
      final decoration = container.decoration! as BoxDecoration;
      expect(decoration.color, AppTheme.lightThemeFor(AppAccentColor.cobalt).colorScheme.foreground);
    });
  });
}
