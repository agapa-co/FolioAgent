import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/documents_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Library large file list performance & pagination', () {
    test('SQL-level statusFilter, limit, count, and skipped OCR count work accurately', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);

      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final now = DateTime.utc(2026, 6, 1, 12);

      final folder = await folderRepo.addFolder(displayName: 'BigFolder', locator: DocumentLocator.nativePath('/big'));

      final docs = <IndexedDocument>[
        for (var i = 0; i < 250; i++)
          IndexedDocument(
            id: 'doc_$i',
            folderId: folder.id,
            locator: DocumentLocator.nativePath('/big/file_$i.pdf'),
            relativePath: 'file_$i.pdf',
            fileName: 'file_${i.toString().padLeft(3, '0')}.pdf',
            mimeType: 'application/pdf',
            fileSize: 1024 + i,
            lastModified: now.subtract(Duration(minutes: i)),
            extractionStatus: switch (i % 5) {
              0 => ExtractionStatus.indexed,
              1 => ExtractionStatus.pending,
              2 => ExtractionStatus.indexing,
              3 => ExtractionStatus.failed,
              _ => ExtractionStatus.skipped,
            },
            errorMessage: i % 5 == 4 ? (i % 10 == 4 ? 'Scanned PDF requires OCR' : 'Exceeds size limit') : null,
          ),
      ];
      await docRepo.upsertDocuments(docs);

      // Total count & limited query
      expect(await docRepo.watchDocumentCount().first, 250);
      final page1 = await docRepo.watchDocuments(limit: 50).first;
      expect(page1.length, 50);
      expect(page1.first.id, 'doc_0');

      // Pending statusFilter includes both pending (50) and indexing (50) = 100
      expect(await docRepo.watchDocumentCount(statusFilter: ExtractionStatus.pending).first, 100);
      final pendingPage = await docRepo.watchDocuments(statusFilter: ExtractionStatus.pending, limit: 20).first;
      expect(pendingPage.length, 20);
      expect(
        pendingPage.every((d) => d.extractionStatus == ExtractionStatus.pending || d.extractionStatus == ExtractionStatus.indexing),
        isTrue,
      );

      // Skipped OCR count excludes "size limit" rows: 50 skipped rows, half (25) are OCR-eligible.
      expect(await docRepo.watchSkippedOcrDocumentCount().first, 25);
    });

    testWidgets('Given 350 files, LibraryScreen virtualizes rows and paginates incrementally', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);

      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final now = DateTime.utc(2026, 6, 1, 12);

      final folder = await folderRepo.addFolder(displayName: 'Archive', locator: DocumentLocator.nativePath('/archive'));

      const totalFiles = 350;
      await docRepo.upsertDocuments([
        for (var i = 0; i < totalFiles; i++)
          IndexedDocument(
            id: 'doc_$i',
            folderId: folder.id,
            locator: DocumentLocator.nativePath('/archive/report_$i.md'),
            relativePath: 'report_$i.md',
            fileName: 'report_${i.toString().padLeft(3, '0')}.md',
            mimeType: 'text/markdown',
            fileSize: 2048,
            lastModified: now.subtract(Duration(seconds: i)),
            extractionStatus: ExtractionStatus.indexed,
          ),
      ]);

      final router = createAppRouter(initialLocation: '/documents');
      addTearDown(router.dispose);
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [folioDatabaseProvider.overrideWithValue(db)],
          child: App(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Header shows the full SQL count (350 files).
      expect(find.text('$totalFiles files'), findsOneWidget);

      // Virtualization check: far fewer SettingsTile widgets are built than even a single page (100).
      final builtTiles = tester.widgetList(find.byType(SettingsTile)).length;
      expect(builtTiles, greaterThan(0));
      expect(builtTiles, lessThan(40));

      // First item is visible, 349th item is not built.
      expect(find.byKey(const Key('document_row_doc_0')), findsOneWidget);
      expect(find.byKey(const Key('document_row_doc_349')), findsNothing);

      // Verify provider initially loaded only kDocumentListPageSize (100) rows.
      final container = ProviderScope.containerOf(tester.element(find.byType(App)));
      expect(container.read(filteredDocumentsProvider).asData?.value.length, kDocumentListPageSize);

      // Trigger loadMore -> window grows to 200 without flashing skeleton.
      container.read(documentListLimitProvider.notifier).loadMore();
      await tester.pumpAndSettle();
      expect(container.read(filteredDocumentsProvider).asData?.value.length, kDocumentListPageSize * 2);

      // Debounced filename filter narrows results and resets pagination window.
      await tester.enterText(find.byKey(const Key('documents_filter_input')), 'report_349');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(find.text('1 file'), findsOneWidget);
      expect(find.byKey(const Key('document_row_doc_349')), findsOneWidget);
      expect(container.read(documentListLimitProvider), kDocumentListPageSize);
    });
  });
}
