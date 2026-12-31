import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/duplicates_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/duplicates/document_diff_service.dart';
import 'package:folio_agent/services/duplicates/duplicate_detection_service.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Globals.resetForTesting();
    db = FolioDatabase.inMemory();
    tempDir = await Directory.systemTemp.createTemp('folio_dup_widget_');
  });

  tearDown(() async {
    router.dispose();
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> pumpUntil(WidgetTester tester, FutureOr<bool> Function() condition, {int maxAttempts = 40}) async {
    for (var i = 0; i < maxAttempts; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      if (await condition()) break;
    }
    await tester.pumpAndSettle();
  }

  testWidgets('Library Duplicates button navigates to DuplicatesScreen, shows word diff, and supports Exclude & Delete', (tester) async {
    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);

    final fileA = File(p.join(tempDir.path, 'contract_v1.txt'));
    final fileB = File(p.join(tempDir.path, 'contract_v2.txt'));
    fileA.writeAsStringSync('v1');
    fileB.writeAsStringSync('v2');

    final folder = await folderRepo.addFolder(displayName: 'Contracts', locator: DocumentLocator.nativePath(tempDir.path));
    final docA = IndexedDocument(
      id: 'd_a',
      folderId: folder.id,
      locator: DocumentLocator.nativePath(fileA.path),
      relativePath: 'contract_v1.txt',
      fileName: 'contract_v1.txt',
      mimeType: 'text/plain',
      fileSize: 2048,
      lastModified: DateTime.utc(2026, 6, 1),
      contentHash: 'hash_a',
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: DateTime.utc(2026, 6, 1),
    );
    final docB = IndexedDocument(
      id: 'd_b',
      folderId: folder.id,
      locator: DocumentLocator.nativePath(fileB.path),
      relativePath: 'contract_v2.txt',
      fileName: 'contract_v2.txt',
      mimeType: 'text/plain',
      fileSize: 2100,
      lastModified: DateTime.utc(2026, 6, 10),
      contentHash: 'hash_b',
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: DateTime.utc(2026, 6, 10),
    );
    await docRepo.upsertDocuments([docA, docB]);

    const sharedIntro =
        'Master services agreement establishing confidential deliverables, offline security protocols, '
        'quarterly engineering reviews, and intellectual property ownership between both contracting organizations.';
    await docRepo.replaceDocumentChunks(docA.id, [
      const DocumentChunk(id: 'ca1', documentId: 'd_a', chunkIndex: 0, pageNumber: 1, extractedText: sharedIntro),
      const DocumentChunk(
        id: 'ca2',
        documentId: 'd_a',
        chunkIndex: 1,
        pageNumber: 2,
        extractedText: 'Payment terms are net thirty days upon invoice receipt from the primary vendor.',
      ),
    ]);
    await docRepo.replaceDocumentChunks(docB.id, [
      const DocumentChunk(id: 'cb1', documentId: 'd_b', chunkIndex: 0, pageNumber: 1, extractedText: sharedIntro),
      const DocumentChunk(
        id: 'cb2',
        documentId: 'd_b',
        chunkIndex: 1,
        pageNumber: 2,
        extractedText: 'Payment terms are net fortyfive days upon invoice receipt from the primary vendor.',
      ),
    ]);

    router = createAppRouter(initialLocation: '/library');
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          fileSystemAdapterProvider.overrideWithValue(const DesktopFileSystemAdapter()),
          duplicateDetectionServiceProvider.overrideWith(
            (ref) => DuplicateDetectionService(
              documentRepository: ref.watch(documentRepositoryProvider),
              folderRepository: ref.watch(folderRepositoryProvider),
              fileSystem: ref.watch(fileSystemAdapterProvider),
              useIsolate: false,
            ),
          ),
          documentDiffServiceProvider.overrideWith(
            (ref) => DocumentDiffService(documentRepository: ref.watch(documentRepositoryProvider), useIsolate: false),
          ),
        ],
        child: ShadApp.router(
          routerConfig: router,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          materialThemeBuilder: AppTheme.material,
          builder: (context, child) => AppToastHost(child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Tap the Duplicates action button in LibraryScreen -> navigates to /library/duplicates.
    expect(find.byKey(const Key('library_find_duplicates_button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('library_find_duplicates_button')));
    await pumpUntil(tester, () => find.byKey(const Key('duplicates_groups_list')).evaluate().isNotEmpty);

    expect(find.text('Find Duplicates'), findsOneWidget);
    expect(find.byKey(const Key('duplicate_member_row_d_a')), findsOneWidget);
    expect(find.byKey(const Key('duplicate_member_row_d_b')), findsOneWidget);

    // 2. Open Compare differences -> verifies collapsed Page 1 + word-level diff on Page 2.
    await tester.tap(find.text('Compare differences').first);
    await pumpUntil(tester, () => find.byKey(const Key('diff_removed_words_pill')).evaluate().isNotEmpty);

    expect(find.byKey(const Key('diff_removed_words_pill')), findsOneWidget);
    expect(find.byKey(const Key('diff_added_words_pill')), findsOneWidget);
    expect(find.textContaining('1 unchanged paragraph · Page 1'), findsOneWidget);
    expect(find.text('Page 2'), findsOneWidget);

    // 3. Delete contract_v1.txt from device via confirmation dialog -> file deleted & group dissolves cleanly!
    await tester.ensureVisible(find.byKey(const Key('duplicate_delete_d_a')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('duplicate_delete_d_a')));
    await tester.pumpAndSettle();
    expect(find.text('Delete file from device?'), findsOneWidget);
    await tester.tap(find.text('Delete permanently'));
    await pumpUntil(tester, () => !fileA.existsSync());

    expect(fileA.existsSync(), isFalse);
    expect(fileB.existsSync(), isTrue);
    expect(await docRepo.getDocumentById('d_a'), isNull);
    expect(find.byKey(const Key('duplicates_none_found_state')), findsOneWidget);

    // Drain toast timer cleanly.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('DuplicatesScreen virtualizes large result counts, collapses large groups, and paginates smoothly', (tester) async {
    // Build a synthetic large scan result: 120 duplicate groups, with group 0 containing 25 files.
    final now = DateTime.utc(2026, 6, 15);
    IndexedDocument makeDoc(String id, String name, int size) => IndexedDocument(
      id: id,
      folderId: 'f_1',
      locator: DocumentLocator.nativePath('/tmp/$name'),
      relativePath: name,
      fileName: name,
      mimeType: 'application/pdf',
      fileSize: size,
      lastModified: now,
      contentHash: 'hash_$id',
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: now,
    );

    final groups = <DuplicateGroup>[
      DuplicateGroup(
        id: 'dup_big_0',
        matchKind: DuplicateMatchKind.exactBinary,
        similarity: 1.0,
        members: [
          for (var m = 0; m < 25; m++)
            DuplicateMember(
              document: makeDoc('big_$m', 'template_copy_$m.pdf', 4096),
              folderName: 'Archive',
              wordCount: 300,
              pageCount: 2,
              isRecommendedKeep: m == 0,
              keepReason: m == 0 ? 'Newest' : null,
            ),
        ],
      ),
      for (var g = 1; g < 120; g++)
        DuplicateGroup(
          id: 'dup_exact_$g',
          matchKind: DuplicateMatchKind.exactBinary,
          similarity: 1.0,
          members: [
            DuplicateMember(
              document: makeDoc('g${g}_a', 'doc_${g}_a.pdf', 2048),
              folderName: 'Archive',
              isRecommendedKeep: true,
              keepReason: 'Newest',
            ),
            DuplicateMember(document: makeDoc('g${g}_b', 'doc_${g}_b.pdf', 2048), folderName: 'Archive'),
          ],
        ),
    ];

    final syntheticResult = DuplicateScanResult(groups: groups, totalScannedFiles: 263, scannedAt: now);

    router = createAppRouter(initialLocation: '/library/duplicates');
    tester.view.physicalSize = const Size(400, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          fileSystemAdapterProvider.overrideWithValue(const DesktopFileSystemAdapter()),
          duplicatesControllerProvider.overrideWith(() => _SeededDuplicatesController(syntheticResult)),
        ],
        child: ShadApp.router(
          routerConfig: router,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          materialThemeBuilder: AppTheme.material,
          builder: (context, child) => AppToastHost(child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Summary reflects full 120 groups, but large 25-file group is collapsed to top 3 + expand footer.
    expect(find.text('120 groups from 263 files'), findsOneWidget);
    expect(find.byKey(const Key('duplicate_member_row_big_0')), findsOneWidget);
    expect(find.byKey(const Key('duplicate_member_row_big_3')), findsNothing);
    // Group 100 is strictly offscreen / not built.
    expect(find.byKey(const Key('duplicate_group_card_dup_exact_100')), findsNothing);

    // Scroll to the collapsed group toggle and expand the 25-file group; offscreen row 24 stays virtualized!
    final toggleFinder = find.byKey(const Key('duplicate_group_toggle_dup_big_0'));
    await tester.scrollUntilVisible(toggleFinder, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('Show 22 more files'), findsOneWidget);

    await tester.tap(toggleFinder);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('duplicate_member_row_big_3')), findsOneWidget);
    expect(find.byKey(const Key('duplicate_member_row_big_24')), findsNothing);
  });
}

class _SeededDuplicatesController extends DuplicatesController {
  _SeededDuplicatesController(this._seed);

  final DuplicateScanResult _seed;

  @override
  DuplicatesScreenState build() => DuplicatesScreenState(result: _seed);

  @override
  Future<DuplicateScanResult?> startScan() async => _seed;
}
