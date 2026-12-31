import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/core/widgets/overlays/command_palette_dialog.dart';
import 'package:folio_agent/application/core/widgets/overlays/quick_capture_sheet.dart';
import 'package:folio_agent/application/pages/viewer/formats/code_viewer_screen.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/shared_capture.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/viewer/viewer_workspace_provider.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('UX Widgets & Source Code Viewer', () {
    testWidgets('CodeViewerScreen renders C# source with language badge, sticky symbol, and outline', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const source = '''
namespace Acme.Billing;

public class InvoiceService
{
    public decimal Total(decimal a, decimal b) => a + b;
}
''';
      final doc = IndexedDocument(
        id: 'doc_cs',
        folderId: 'f1',
        locator: DocumentLocator.nativePath('/tmp/InvoiceService.cs'),
        relativePath: 'InvoiceService.cs',
        fileName: 'InvoiceService.cs',
        mimeType: 'text/x-csharp',
        fileSize: source.length,
        lastModified: DateTime.utc(2026, 12, 30),
      );
      final lang = SourceCodeLanguageRegistry.detect(fileName: 'InvoiceService.cs')!;

      await tester.pumpWidget(
        ShadApp(
          theme: AppTheme.lightTheme,
          materialThemeBuilder: AppTheme.material,
          home: CodeViewerScreen(
            document: doc,
            folderName: 'Workspace',
            rawText: source,
            encoding: 'utf-8',
            language: lang,
            onOpenExternally: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('code_viewer_screen')), findsOneWidget);
      expect(find.text('C#'), findsOneWidget);
      expect(find.byKey(const Key('code_viewer_sticky_scope')), findsOneWidget);
      expect(find.byKey(const Key('code_viewer_outline_toggle')), findsOneWidget);

      await tester.tap(find.byKey(const Key('code_viewer_outline_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('code_viewer_symbol_outline')), findsOneWidget);
      expect(find.text('class InvoiceService'), findsOneWidget);
    });

    test('ViewerWorkspaceNotifier manages tabs, reorder, close/reopen, split, diff, and sync scroll', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(viewerWorkspaceProvider.notifier);
      final tabA = notifier.openDocument(documentId: 'doc_a', title: 'Alpha.cs', fileExtension: 'cs');
      final tabB = notifier.openDocument(documentId: 'doc_b', title: 'Beta.md', fileExtension: 'md');

      expect(container.read(viewerWorkspaceProvider).tabs, hasLength(2));
      expect(container.read(viewerWorkspaceProvider).activeTab?.tabId, tabB.tabId);

      notifier.reorderTabs(0, 2);
      expect(container.read(viewerWorkspaceProvider).tabs.first.tabId, tabB.tabId);

      notifier.toggleSplitMode();
      expect(container.read(viewerWorkspaceProvider).isSplitMode, isTrue);
      expect(container.read(viewerWorkspaceProvider).secondaryTab?.tabId, tabA.tabId);

      notifier.toggleSyncScroll();
      expect(container.read(viewerWorkspaceProvider).syncScrollEnabled, isTrue);

      notifier.toggleDiffCompareMode();
      expect(container.read(viewerWorkspaceProvider).isDiffCompareMode, isTrue);

      notifier.closeTab(tabB.tabId);
      expect(container.read(viewerWorkspaceProvider).tabs, hasLength(1));
      expect(container.read(viewerWorkspaceProvider).canReopenClosedTab, isTrue);

      notifier.reopenClosedTab();
      expect(container.read(viewerWorkspaceProvider).tabs, hasLength(2));
    });

    testWidgets('Global Command Palette filters commands and responds to keyboard navigation', (tester) async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: Center(
                child: ElevatedButton(onPressed: () => showCommandPaletteDialog(context), child: const Text('Open Palette')),
              ),
            ),
          ),
          GoRoute(path: '/settings/:slug', builder: (_, _) => const SizedBox.shrink()),
          GoRoute(path: '/library/duplicates', builder: (_, _) => const SizedBox.shrink()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [folioDatabaseProvider.overrideWithValue(db)],
          child: ShadApp.router(theme: AppTheme.lightTheme, materialThemeBuilder: AppTheme.material, routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Palette'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('command_palette_dialog')), findsOneWidget);
      expect(find.byKey(const Key('command_palette_result_count')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('command_palette_input')), 'toggle theme');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('command_palette_item_toggle_theme')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('command_palette_dialog')), findsNothing);
    });

    testWidgets('QuickCaptureSheet presents both Quick Ask AI and Save to Folio Inbox actions', (tester) async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);

      final payload = SharedCapturePayload(
        id: 'test_share',
        sourceApp: 'com.example.mail',
        receivedAt: DateTime.utc(2026, 12, 30),
        items: const [SharedCaptureItem(fileName: 'Architecture.pdf', mimeType: 'application/pdf', textContent: 'Spec summary')],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [folioDatabaseProvider.overrideWithValue(db)],
          child: ShadApp(
            theme: AppTheme.lightTheme,
            materialThemeBuilder: AppTheme.material,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showQuickCaptureSheet(context, payload: payload),
                    child: const Text('Show Capture'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Show Capture'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('quick_capture_sheet')), findsOneWidget);
      expect(find.text('Architecture.pdf'), findsOneWidget);
      expect(find.text('Shared from com.example.mail'), findsOneWidget);
      expect(find.byKey(const Key('quick_capture_ask_ai_button')), findsOneWidget);
      expect(find.byKey(const Key('quick_capture_save_inbox_button')), findsOneWidget);
    });
  });
}
