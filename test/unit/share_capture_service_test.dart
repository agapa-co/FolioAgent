import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/domain/platform/shared_capture.dart';
import 'package:folio_agent/services/parsers/document_parser_registry.dart';
import 'package:folio_agent/services/platform/common/share_capture_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ShareCaptureService', () {
    test('saves shared file and Markdown URL clip into managed Inbox/ and registers Inbox folder', () async {
      final db = FolioDatabase.inMemory();
      final tempRoot = await Directory.systemTemp.createTemp('folio_share_capture_');
      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final stagingDir = Directory(p.join(tempRoot.path, 'staging'))..createSync();
      final inboxDir = Directory(p.join(tempRoot.path, 'Inbox'));
      final stagedCs = File(p.join(stagingDir.path, 'Program.cs'))..writeAsStringSync('Console.WriteLine("Hello");');

      final folderRepo = DriftFolderRepository(db);
      final service = ShareCaptureService(
        folderRepository: folderRepo,
        parserRegistry: DocumentParserRegistry.defaults(),
        inboxDirectoryProvider: () async => inboxDir,
      );
      addTearDown(service.dispose);

      final payload = SharedCapturePayload(
        id: 'share_1',
        sourceApp: 'com.example.browser',
        subject: 'Useful Architecture Note',
        receivedAt: DateTime.utc(2026, 12, 30, 12),
        items: [
          SharedCaptureItem(
            fileName: 'Program.cs',
            mimeType: 'text/x-csharp',
            stagedFilePath: stagedCs.path,
            byteSize: stagedCs.lengthSync(),
          ),
          const SharedCaptureItem(
            fileName: 'clip.md',
            mimeType: 'text/plain',
            sourceUrl: 'https://example.org/spec',
            textContent: 'Offline first architecture checklist.',
          ),
        ],
      );

      final result = await service.saveToFolioInbox(payload);
      expect(result.folderCreated, isTrue);
      expect(result.inboxFolder.displayName, 'Inbox');
      expect(result.savedFilePaths, hasLength(2));

      final savedCs = File(result.savedFilePaths[0]);
      expect(await savedCs.exists(), isTrue);
      expect(await savedCs.readAsString(), contains('Hello'));

      final savedMd = File(result.savedFilePaths[1]);
      final mdContent = await savedMd.readAsString();
      expect(mdContent, contains('source_app: "com.example.browser"'));
      expect(mdContent, contains('source_url: "https://example.org/spec"'));
      expect(mdContent, contains('Offline first architecture checklist.'));

      // Saving a second payload reuses the existing Inbox folder without duplicating it.
      final result2 = await service.saveToFolioInbox(payload);
      expect(result2.folderCreated, isFalse);
      expect(result2.inboxFolder.id, result.inboxFolder.id);
      expect((await folderRepo.getFolders()).length, 1);
    });

    test('buildQuickAskWorkflow extracts shared source file without indexing any folder', () async {
      final db = FolioDatabase.inMemory();
      final tempRoot = await Directory.systemTemp.createTemp('folio_quick_ask_');
      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final stagedFile = File(p.join(tempRoot.path, 'Worker.cs'))..writeAsStringSync('public class Worker { public int Compute() => 42; }');

      final folderRepo = DriftFolderRepository(db);
      final service = ShareCaptureService(folderRepository: folderRepo, parserRegistry: DocumentParserRegistry.defaults());
      addTearDown(service.dispose);

      final workflow = await service.buildQuickAskWorkflow(
        SharedCapturePayload(
          id: 'share_qa',
          receivedAt: DateTime.utc(2026, 12, 30),
          items: [SharedCaptureItem(fileName: 'Worker.cs', mimeType: 'text/x-csharp', stagedFilePath: stagedFile.path)],
        ),
      );

      expect(workflow.conversationTitle, contains('Worker.cs'));
      expect(workflow.prompt, contains('public class Worker'));
      expect(await folderRepo.getFolders(), isEmpty);
    });
  });
}
