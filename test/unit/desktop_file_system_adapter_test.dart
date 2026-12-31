import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late DesktopFileSystemAdapter adapter;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('folio_agent_fs_test_');
    adapter = const DesktopFileSystemAdapter();
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('DesktopFileSystemAdapter', () {
    test(
      'Given a populated directory with exclusions and symlink loop, When listing recursively, Then skips excluded paths and breaks cycles',
      () async {
        final docsDir = await Directory(p.join(tempRoot.path, 'docs')).create(recursive: true);
        final gitDir = await Directory(p.join(tempRoot.path, '.git')).create(recursive: true);
        final nestedDir = await Directory(p.join(docsDir.path, 'sub')).create(recursive: true);

        await File(p.join(tempRoot.path, 'readme.md')).writeAsString('# FolioAgent');
        await File(p.join(tempRoot.path, 'scratch.tmp')).writeAsString('ignore me');
        await File(p.join(docsDir.path, 'data.csv')).writeAsString('a,b\n1,2\n');
        await File(p.join(gitDir.path, 'HEAD')).writeAsString('ref: refs/heads/main');

        // Create an extensionless PDF magic-header file to verify header MIME sniffing.
        final magicPdf = File(p.join(nestedDir.path, 'raw_document'));
        await magicPdf.writeAsBytes([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x37]); // %PDF-1.7

        // Create a cyclic symlink pointing back to tempRoot (must not loop infinitely).
        if (!Platform.isWindows) {
          await Link(p.join(nestedDir.path, 'cycle_to_root')).create(tempRoot.path);
        }

        final exclusions = [
          FolderExclusion(id: 'e1', folderId: 'f1', pattern: '.git', isDirectory: true, createdAt: DateTime.utc(2026)),
          FolderExclusion(id: 'e2', folderId: 'f1', pattern: '*.tmp', isDirectory: false, createdAt: DateTime.utc(2026)),
        ];

        final entries = await adapter.listFilesRecursively(DocumentLocator.nativePath(tempRoot.path), exclusions: exclusions).toList();
        final relativePaths = entries.map((e) => e.relativePath).toList()..sort();

        expect(relativePaths, equals(['docs/data.csv', 'docs/sub/raw_document', 'readme.md']));

        final byPath = {for (final e in entries) e.relativePath: e};
        expect(byPath['readme.md']!.mimeType, 'text/markdown');
        expect(byPath['docs/data.csv']!.mimeType, 'text/csv');
        expect(byPath['docs/sub/raw_document']!.mimeType, 'application/pdf');
      },
    );

    test(
      'Given existing and missing paths, When checking folder/file access and streaming bytes, Then reports accurate statuses',
      () async {
        final file = File(p.join(tempRoot.path, 'hello.txt'));
        await file.writeAsString('offline document intelligence');

        final folderLocator = DocumentLocator.nativePath(tempRoot.path);
        final fileLocator = DocumentLocator.nativePath(file.path);
        final missingLocator = DocumentLocator.nativePath(p.join(tempRoot.path, 'gone.txt'));

        expect(await adapter.checkFolderAccess(folderLocator), FolderAccessStatus.accessible);
        expect(await adapter.checkFolderAccess(DocumentLocator.nativePath(p.join(tempRoot.path, 'no_dir'))), FolderAccessStatus.missing);
        expect(await adapter.checkFileAvailability(fileLocator), FileAvailabilityStatus.accessible);
        expect(await adapter.checkFileAvailability(missingLocator), FileAvailabilityStatus.missing);

        final bytes = await adapter.openReadStream(fileLocator).expand((chunk) => chunk).toList();
        expect(utf8.decode(bytes), 'offline document intelligence');

        await expectLater(adapter.openReadStream(missingLocator).toList(), throwsA(isA<StorageAccessException>()));
      },
    );
  });
}
