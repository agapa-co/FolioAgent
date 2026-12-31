import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/application/core/widgets/layout/app_shell.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFolderPicker implements IFolderPicker {
  _FakeFolderPicker(this.results);

  final List<PickedFolder> results;

  @override
  Future<PickedFolder?> pickFolder({String? dialogTitle, DocumentLocator? initialLocator}) async => results.isEmpty ? null : results.first;

  @override
  Future<List<PickedFolder>> pickFolders({String? dialogTitle}) async => results;
}

class _FakeFileSystemAdapter implements IFileSystemAdapter {
  _FakeFileSystemAdapter({Map<String, List<FileEntryMetadata>>? filesByFolder}) : _filesByFolder = filesByFolder ?? {};

  final Map<String, List<FileEntryMetadata>> _filesByFolder;

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async => FileAvailabilityStatus.accessible;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    final matcher = ExclusionMatcher(exclusions);
    final entries = _filesByFolder[folderLocator.rawValue] ?? const [];
    for (final entry in entries) {
      if (!matcher.isExcluded(entry.relativePath)) {
        yield entry;
      }
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async => null;

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {}
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late _FakeFileSystemAdapter fakeFs;
  late _FakeFolderPicker fakePicker;

  const folderPath = '/workspace/notes';
  final folderLocator = DocumentLocator.nativePath(folderPath);
  final sampleEntries = [
    FileEntryMetadata(
      locator: DocumentLocator.nativePath('/workspace/notes/architecture.md'),
      relativePath: 'architecture.md',
      fileName: 'architecture.md',
      mimeType: 'text/markdown',
      fileSize: 2048,
      lastModified: DateTime.utc(2026, 3, 1),
    ),
    FileEntryMetadata(
      locator: DocumentLocator.nativePath('/workspace/notes/draft.tmp'),
      relativePath: 'draft.tmp',
      fileName: 'draft.tmp',
      mimeType: 'application/octet-stream',
      fileSize: 512,
      lastModified: DateTime.utc(2026, 3, 2),
    ),
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/search');
    fakeFs = _FakeFileSystemAdapter(filesByFolder: {folderPath: sampleEntries});
    fakePicker = _FakeFolderPicker([PickedFolder(locator: folderLocator, displayName: 'Notes')]);
  });

  tearDown(() async {
    router.dispose();
    await db.close();
  });

  Future<void> pumpFolioApp(
    WidgetTester tester, {
    required Size size,
    TextDirection textDirection = TextDirection.ltr,
    String initialLocation = '/search',
  }) async {
    router.dispose();
    router = createAppRouter(initialLocation: initialLocation);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          folderPickerProvider.overrideWithValue(fakePicker),
          fileSystemAdapterProvider.overrideWithValue(fakeFs),
        ],
        child: Directionality(
          textDirection: textDirection,
          child: App(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Adaptive AppShell navigation', () {
    testWidgets('Given compact width (< 720dp), When switching Dock tabs, Then renders floating Dock and hides sidebar', (tester) async {
      await pumpFolioApp(tester, size: const Size(390, 844));

      expect(find.byKey(const Key('compact_navigation_dock')), findsOneWidget);
      expect(find.byKey(const Key('expanded_navigation_sidebar')), findsNothing);
      expect(find.byKey(const Key('search_empty_state')), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Library'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('documents_no_folders_state')), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Assistant'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant_empty_state')), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Settings'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_category_general')), findsOneWidget);
      expect(find.byKey(const Key('settings_category_ai')), findsOneWidget);
    });

    testWidgets('Given expanded width (>= 720dp), When navigating sidebar, Then displays all 4 sections and hides Dock', (tester) async {
      await pumpFolioApp(tester, size: const Size(1280, 800));

      expect(find.byKey(const Key('expanded_navigation_sidebar')), findsOneWidget);
      expect(find.byKey(const Key('compact_navigation_dock')), findsNothing);

      for (var i = 0; i < 4; i++) {
        expect(find.byKey(Key('sidebar_nav_$i')), findsOneWidget);
      }

      await tester.tap(find.byKey(const Key('sidebar_nav_${AppBranchIndex.library}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('documents_no_folders_state')), findsOneWidget);

      await tester.tap(find.byKey(const Key('library_tab_folders')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('folders_empty_state')), findsOneWidget);

      await tester.tap(find.byKey(const Key('sidebar_nav_${AppBranchIndex.settings}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_category_models')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('models_empty_state')), findsOneWidget);
    });

    testWidgets(
      'Given expanded sidebar, When collapsing and expanding via toggle button, Then switches cleanly to icon-only rail and navigates without overflow',
      (tester) async {
        await pumpFolioApp(tester, size: const Size(1280, 800));

        final sidebarFinder = find.byKey(const Key('expanded_navigation_sidebar'));
        expect(tester.getSize(sidebarFinder).width, 236);
        expect(find.descendant(of: sidebarFinder, matching: find.text('FolioAgent')), findsOneWidget);
        expect(find.descendant(of: sidebarFinder, matching: find.text('Search')), findsOneWidget);
        expect(find.descendant(of: sidebarFinder, matching: find.text('Library')), findsOneWidget);
        expect(find.descendant(of: sidebarFinder, matching: find.text('Collapse')), findsOneWidget);

        // Collapse sidebar to icon-only rail.
        await tester.tap(find.byKey(const Key('sidebar_collapse_toggle')));
        await tester.pumpAndSettle();

        expect(tester.getSize(sidebarFinder).width, AppLayout.collapsedNavigationRailWidth);
        expect(find.descendant(of: sidebarFinder, matching: find.byType(Text)), findsNothing);
        expect(find.byIcon(Icons.keyboard_double_arrow_right_rounded), findsOneWidget);
        for (var i = 0; i < 4; i++) {
          expect(find.byKey(Key('sidebar_nav_$i')), findsOneWidget);
        }

        // Navigate across tabs while collapsed (icon-only mode).
        await tester.tap(find.byKey(const Key('sidebar_nav_${AppBranchIndex.library}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('documents_no_folders_state')), findsOneWidget);

        await tester.tap(find.byKey(const Key('sidebar_nav_${AppBranchIndex.assistant}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('assistant_empty_state')), findsOneWidget);

        // Expand sidebar back to full width.
        await tester.tap(find.byKey(const Key('sidebar_collapse_toggle')));
        await tester.pumpAndSettle();

        expect(tester.getSize(sidebarFinder).width, 236);
        expect(find.descendant(of: sidebarFinder, matching: find.text('FolioAgent')), findsOneWidget);
        expect(find.descendant(of: sidebarFinder, matching: find.text('Library')), findsOneWidget);
        expect(find.descendant(of: sidebarFinder, matching: find.text('Collapse')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Given persisted collapsed preference, When launching on desktop, Then restores icon-only sidebar and toggles with Ctrl+B',
      (tester) async {
        SharedPreferences.setMockInitialValues({'sidebar_collapsed': true});
        await pumpFolioApp(tester, size: const Size(1280, 800));

        final sidebarFinder = find.byKey(const Key('expanded_navigation_sidebar'));
        expect(tester.getSize(sidebarFinder).width, AppLayout.collapsedNavigationRailWidth);
        expect(find.descendant(of: sidebarFinder, matching: find.byType(Text)), findsNothing);

        // Focus an element inside the shell and toggle with Ctrl+B.
        await tester.tap(find.byKey(const Key('sidebar_nav_${AppBranchIndex.search}')));
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyB);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyB);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(tester.getSize(sidebarFinder).width, 236);
        expect(find.descendant(of: sidebarFinder, matching: find.text('FolioAgent')), findsOneWidget);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('sidebar_collapsed'), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('Given collapsed sidebar in RTL and short viewport, When rendering, Then lays out without overflow', (tester) async {
      SharedPreferences.setMockInitialValues({'sidebar_collapsed': true});
      await pumpFolioApp(tester, size: const Size(800, 420), textDirection: TextDirection.rtl);

      final sidebarFinder = find.byKey(const Key('expanded_navigation_sidebar'));
      expect(tester.getSize(sidebarFinder).width, AppLayout.collapsedNavigationRailWidth);
      expect(find.descendant(of: sidebarFinder, matching: find.byType(Text)), findsNothing);
      expect(find.byKey(const Key('sidebar_collapse_toggle')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Library & Settings workflows', () {
    testWidgets(
      'Given LibraryScreen, When adding folder, configuring exclusions, browsing files, toggling enabled, and removing, Then persists every step',
      (tester) async {
        await pumpFolioApp(tester, size: const Size(1280, 800), initialLocation: '/folders');

        expect(find.byKey(const Key('folders_empty_state')), findsOneWidget);

        // Add folder via picker -> discovers 2 files.
        await tester.tap(find.byKey(const Key('folders_add_button')));
        await tester.pumpAndSettle();

        expect(find.text('Notes'), findsOneWidget);
        expect(find.text('Healthy'), findsOneWidget);
        expect(find.textContaining('2 files · 2.5 KB'), findsOneWidget);

        // Open Exclusions dialog via folder overflow menu and exclude `*.tmp` -> rescan drops discovered files to 1.
        final folders = await db.foldersDao.getAllFolders();
        final folderId = folders.single.id;

        await tester.tap(find.byKey(Key('folder_more_$folderId')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('folder_exclusions_$folderId')));
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('exclusion_pattern_input')), '*.tmp');
        await tester.tap(find.byKey(const Key('exclusion_add_button')));
        await tester.pumpAndSettle();

        expect(find.text('*.tmp'), findsOneWidget);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(find.textContaining('1 file · 2.0 KB'), findsOneWidget);

        // Switch to Files tab and inspect detail pane.
        await tester.tap(find.byKey(const Key('library_tab_files')));
        await tester.pumpAndSettle();

        expect(find.text('architecture.md'), findsOneWidget);
        expect(find.text('draft.tmp'), findsNothing);

        await tester.tap(find.text('architecture.md'));
        await tester.pumpAndSettle();

        expect(find.text('Original accessible'), findsOneWidget);
        expect(find.text('/workspace/notes/architecture.md'), findsOneWidget);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();

        // Return to Folders tab, disable switch, then remove with confirmation dialog.
        await tester.tap(find.byKey(const Key('library_tab_folders')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(Key('folder_switch_$folderId')));
        await tester.pumpAndSettle();
        expect(find.text('Paused'), findsOneWidget);

        await tester.tap(find.byKey(Key('folder_more_$folderId')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('folder_remove_$folderId')));
        await tester.pumpAndSettle();
        expect(find.text('Remove folder from index?'), findsOneWidget);

        await tester.tap(find.widgetWithText(GestureDetector, 'Remove').last);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('folders_empty_state')), findsOneWidget);
        expect(await db.foldersDao.getAllFolders(), isEmpty);

        // Drain any active AppToastHost auto-dismiss timer before teardown.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      },
    );

    testWidgets('Given SettingsScreen, When switching Light/Dark theme modes and animations, Then updates theme cleanly', (tester) async {
      await pumpFolioApp(tester, size: const Size(1280, 800), initialLocation: '/settings');

      await tester.tap(find.byKey(const Key('theme_mode_dark')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('theme_mode_light')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings_animations_switch')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings_category_ai')));
      await tester.pumpAndSettle();
      expect(find.text('Offline-first mode'), findsOneWidget);
      expect(find.text('External AI providers'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('Given RTL directionality on compact and expanded layouts, When rendering core screens, Then lays out without overflow', (
      tester,
    ) async {
      await pumpFolioApp(tester, size: const Size(390, 844), textDirection: TextDirection.rtl);
      expect(find.byKey(const Key('compact_navigation_dock')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await pumpFolioApp(tester, size: const Size(1280, 800), textDirection: TextDirection.rtl, initialLocation: '/settings');
      expect(find.byKey(const Key('expanded_navigation_sidebar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Given multi-level branch navigation, When back is pressed repeatedly, Then steps back one level at a time before double-back exit',
      (tester) async {
        var systemPopCount = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.pop') {
            systemPopCount++;
          }
          return null;
        });
        addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

        await pumpFolioApp(tester, size: const Size(390, 844), initialLocation: '/search');
        expect(router.state.uri.path, '/search');

        // Navigate Search -> Settings -> Library.
        await tester.tap(find.byIcon(Icons.settings_rounded));
        await tester.pumpAndSettle();
        expect(router.state.uri.path, '/settings');

        await tester.tap(find.byIcon(Icons.folder_copy_rounded));
        await tester.pumpAndSettle();
        expect(router.state.uri.path, '/library');

        // First back press: Library -> Settings.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.state.uri.path, '/settings');
        expect(systemPopCount, 0);

        // Second back press: Settings -> Search.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.state.uri.path, '/search');
        expect(systemPopCount, 0);

        // Third back press on Search: shows exit confirmation toast, does NOT close app.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.state.uri.path, '/search');
        expect(find.text('Press back again to exit'), findsOneWidget);
        expect(systemPopCount, 0);

        // Fourth back press within window: exits app.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(systemPopCount, 1);

        // Drain any active toast timer before teardown.
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Given exit confirmation toast on Search, When window expires before second back, Then shows toast again instead of exiting',
      (tester) async {
        var systemPopCount = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.pop') {
            systemPopCount++;
          }
          return null;
        });
        addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

        await pumpFolioApp(tester, size: const Size(390, 844), initialLocation: '/search');

        // First back on Search -> shows toast.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Press back again to exit'), findsOneWidget);
        expect(systemPopCount, 0);

        // Wait past the 2-second confirmation window.
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('Press back again to exit'), findsNothing);

        // Next back press should NOT exit; it should show the confirmation toast again.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Press back again to exit'), findsOneWidget);
        expect(systemPopCount, 0);

        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      },
    );

    testWidgets('Given Settings sub-page opened on compact layout, When AppBar back button is tapped, Then returns to Settings hub', (
      tester,
    ) async {
      await pumpFolioApp(tester, size: const Size(390, 844), initialLocation: '/search');

      await tester.tap(find.byIcon(Icons.settings_rounded));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/settings');

      await tester.tap(find.byKey(const Key('settings_category_models')));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/settings/models');
      expect(find.byKey(const Key('compact_navigation_dock')), findsNothing);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/settings');
      expect(find.byKey(const Key('compact_navigation_dock')), findsOneWidget);
    });

    testWidgets(
      'Given medium viewport between phone and desktop, When opening Settings, Then collapses category rail into inner drawer to give full room to content',
      (tester) async {
        await pumpFolioApp(tester, size: const Size(800, 700), initialLocation: '/settings');

        // Outer app navigation sidebar is visible, but the inline Settings category rail is collapsed
        // so the active Settings content gets the full remaining pane width (576dp instead of 328dp).
        expect(find.byKey(const Key('expanded_navigation_sidebar')), findsOneWidget);
        expect(find.byKey(const Key('settings_category_rail')), findsNothing);
        expect(find.byKey(const Key('settings_open_menu_button')), findsOneWidget);
        expect(find.byKey(const Key('theme_mode_dark')), findsOneWidget);

        final contentBox = tester.getRect(find.byType(CenteredListView).first);
        expect(contentBox.width, greaterThanOrEqualTo(550));

        // Open inner Settings menu drawer and switch to Local Models.
        await tester.tap(find.byKey(const Key('settings_open_menu_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings_category_drawer')), findsOneWidget);
        expect(find.byKey(const Key('settings_category_models')), findsOneWidget);

        await tester.tap(find.byKey(const Key('settings_category_models')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('models_empty_state')), findsOneWidget);
        expect(find.byKey(const Key('settings_category_drawer')), findsNothing);
        expect(find.byKey(const Key('settings_open_menu_button')), findsOneWidget);

        // Open inner Settings menu drawer from Local Models and switch to AI & Providers.
        await tester.tap(find.byKey(const Key('settings_open_menu_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_category_ai')));
        await tester.pumpAndSettle();
        expect(find.text('Offline-first mode'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('Given short and RTL medium viewports, When using Settings inner menu, Then lays out without overflow', (tester) async {
      await pumpFolioApp(tester, size: const Size(800, 420), textDirection: TextDirection.rtl, initialLocation: '/settings');

      expect(find.byKey(const Key('settings_category_rail')), findsNothing);
      expect(find.byKey(const Key('settings_open_menu_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_open_menu_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_category_drawer')), findsOneWidget);

      final backupCategory = find.byKey(const Key('settings_category_backup'));
      await tester.ensureVisible(backupCategory);
      await tester.pumpAndSettle();
      await tester.tap(backupCategory);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_backup_export_tile')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Given Settings hub, When navigating between Search & OCR, Local Models, and AI Memory, Then avoids duplicate settings controls and opens matching model tabs',
      (tester) async {
        await pumpFolioApp(tester, size: const Size(1280, 800), initialLocation: '/settings');

        // AI & Providers -> Manage saved memories hides duplicate toggle switches inside the dialog.
        await tester.tap(find.byKey(const Key('settings_category_ai')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings_memory_enabled_switch')), findsOneWidget);
        await tester.tap(find.byKey(const Key('settings_manage_memories_tile')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('memory_manager_dialog')), findsOneWidget);
        expect(find.byKey(const Key('memory_dialog_enabled_switch')), findsNothing);
        expect(find.byKey(const Key('memory_dialog_external_switch')), findsNothing);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        // Search & OCR -> OCR models & language packs jumps directly to Local Models -> OCR without duplicated OCR settings.
        await tester.tap(find.byKey(const Key('settings_category_search-ocr')));
        await tester.pumpAndSettle();
        final searchOcrScroll = find.byType(Scrollable).last;
        await tester.scrollUntilVisible(find.byKey(const Key('settings_ocr_install_packs_tile')), 200, scrollable: searchOcrScroll);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_ocr_install_packs_tile')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('models_ocr_section')), findsOneWidget);
        expect(find.byKey(const Key('models_ocr_open_settings_button')), findsNothing);
        expect(find.byKey(const Key('models_ocr_import_button')), findsNothing);
        expect(find.byKey(const Key('models_ocr_custom_url_button')), findsNothing);
        expect(find.byKey(const Key('models_import_traineddata_button')), findsOneWidget);
        expect(find.byKey(const Key('models_custom_url_ocr_button')), findsOneWidget);

        // Search & OCR -> Embedding model jumps directly back to Local Models -> Embedding.
        await tester.tap(find.byKey(const Key('settings_category_search-ocr')));
        await tester.pumpAndSettle();
        final searchOcrScroll2 = find.byType(Scrollable).last;
        await tester.scrollUntilVisible(find.byKey(const Key('settings_reembed_library_tile')), 200, scrollable: searchOcrScroll2);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_reembed_library_tile')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('models_ocr_section')), findsNothing);
        expect(find.byKey(const Key('models_import_onnx_button')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
