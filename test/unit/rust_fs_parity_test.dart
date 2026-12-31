import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_watcher.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:path/path.dart' as p;

FolderExclusion _ex(String pattern, {bool isDirectory = false}) =>
    FolderExclusion(id: pattern, folderId: 'f1', pattern: pattern, isDirectory: isDirectory, createdAt: DateTime.utc(2026));

void main() {
  group('folio_fs differential parity & live watcher verification', () {
    late RustEngineService rustService;

    setUp(() {
      FolioRustEngine.resetForTesting();
      rustService = RustEngineService(config: const RustEngineConfig(useRustFs: true));
      expect(rustService.useRustFs, isTrue, reason: 'Expected compiled libfolio_rust.so with folio_fs');
    });

    test('ExclusionMatcher Rust vs Dart 100% differential parity across edge cases', () {
      final rustFs = rustService.fs!;
      final rules = [
        _ex('node_modules', isDirectory: true),
        _ex('.git', isDirectory: true),
        _ex('build/cache', isDirectory: true),
        _ex('*.tmp'),
        _ex('drafts/**'),
        _ex('**/*.bak'),
        _ex('logs/run_?.txt'),
        _ex(r'private\secrets'),
        _ex('/exact/root_only.md'),
        _ex('report_[1].txt'),
      ];
      final rustRules = [for (final r in rules) RustExclusionRule(pattern: r.pattern, isDirectory: r.isDirectory)];

      final cases = <(String, bool)>[
        ('node_modules', true),
        ('packages/app/node_modules/pkg/index.js', false),
        ('.git/HEAD', false),
        ('build/cache/index.bin', false),
        ('build/output/readme.md', false),
        ('scratch.tmp', false),
        ('nested/dir/scratch.tmp', false),
        ('SCRATCH.TMP', false),
        ('drafts/v1/notes.md', false),
        ('a/b/c/data.bak', false),
        ('root.bak', false),
        ('logs/run_1.txt', false),
        ('logs/run_12.txt', false),
        (r'private\secrets\keys.txt', false),
        ('private/secrets/keys.txt', false),
        ('exact/root_only.md', false),
        ('exact/root_only.md', true),
        ('sub/exact/root_only.md', false),
        ('report_[1].txt', false),
        ('report_1.txt', false),
        ('docs/final.md', false),
      ];

      for (final caseSensitive in [false, true]) {
        final dartMatcher = ExclusionMatcher(rules, caseSensitive: caseSensitive);
        for (final (path, isDir) in cases) {
          final dartAns = dartMatcher.isExcluded(path, isDirectory: isDir);
          final rustAns = rustFs.isExcluded(path, isDirectory: isDir, exclusions: rustRules, caseSensitive: caseSensitive);
          expect(rustAns, dartAns, reason: 'Parity mismatch for path="$path" isDir=$isDir caseSensitive=$caseSensitive');
        }
      }
    });

    test('DesktopFileSystemAdapter Rust parallel scan matches pure-Dart scan 1:1', () async {
      final tempRoot = await Directory.systemTemp.createTemp('folio_r1_scan_parity_');
      addTearDown(() async {
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final docsDir = await Directory(p.join(tempRoot.path, 'docs')).create(recursive: true);
      final nestedDir = await Directory(p.join(docsDir.path, 'sub')).create(recursive: true);
      final gitDir = await Directory(p.join(tempRoot.path, '.git')).create(recursive: true);

      await File(p.join(tempRoot.path, 'readme.md')).writeAsString('# FolioAgent Rust');
      await File(p.join(tempRoot.path, 'scratch.tmp')).writeAsString('ignore');
      await File(p.join(docsDir.path, 'data.csv')).writeAsString('a,b\n1,2\n');
      await File(p.join(gitDir.path, 'HEAD')).writeAsString('ref: refs/heads/main');
      await File(p.join(nestedDir.path, 'raw_document')).writeAsBytes([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x37]);

      if (!Platform.isWindows) {
        await Link(p.join(nestedDir.path, 'cycle_to_root')).create(tempRoot.path);
      }

      final exclusions = [_ex('.git', isDirectory: true), _ex('*.tmp')];
      final locator = DocumentLocator.nativePath(tempRoot.path);

      final dartEntries = (await const DesktopFileSystemAdapter().listFilesRecursively(locator, exclusions: exclusions).toList())
        ..sort((a, b) => a.relativePath.compareTo(b.relativePath));
      final rustEntries = (await DesktopFileSystemAdapter(
        rustEngine: rustService,
      ).listFilesRecursively(locator, exclusions: exclusions).toList())..sort((a, b) => a.relativePath.compareTo(b.relativePath));

      expect(rustEntries.map((e) => e.relativePath).toList(), dartEntries.map((e) => e.relativePath).toList());
      for (var i = 0; i < dartEntries.length; i++) {
        expect(rustEntries[i].locator, dartEntries[i].locator);
        expect(rustEntries[i].fileName, dartEntries[i].fileName);
        expect(rustEntries[i].mimeType, dartEntries[i].mimeType);
        expect(rustEntries[i].fileSize, dartEntries[i].fileSize);
        expect(rustEntries[i].lastModified.millisecondsSinceEpoch ~/ 1000, dartEntries[i].lastModified.millisecondsSinceEpoch ~/ 1000);
      }
    });

    test('Hardware SHA-256 single & parallel batch hashing matches package:crypto and detects moved files', () async {
      final tempRoot = await Directory.systemTemp.createTemp('folio_r1_hash_move_');
      final db = FolioDatabase.inMemory();
      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final fileA = File(p.join(tempRoot.path, 'alpha.md'));
      final fileB = File(p.join(tempRoot.path, 'beta.txt'));
      final contentA = 'FolioAgent hardware SHA-256 parity test — فارسی می\u200Cرود';
      final contentB = 'Second document content for parallel batch hashing';
      await fileA.writeAsString(contentA);
      await fileB.writeAsString(contentB);

      final adapter = DesktopFileSystemAdapter(rustEngine: rustService);
      final expectedA = sha256.convert(utf8.encode(contentA)).toString();
      final expectedB = sha256.convert(utf8.encode(contentB)).toString();

      expect(await adapter.computeSha256(DocumentLocator.nativePath(fileA.path)), expectedA);
      final batch = await adapter.hashFilesBatch([fileA.path, fileB.path]);
      expect(batch[fileA.path], expectedA);
      expect(batch[fileB.path], expectedB);

      // Verify FolderDiscoveryService move detection using Rust batch hashing.
      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final discovery = FolderDiscoveryService(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        fileSystem: adapter,
        rustEngine: rustService,
      );

      final folder = await folderRepo.addFolder(displayName: 'MoveTest', locator: DocumentLocator.nativePath(tempRoot.path));
      final firstScan = await discovery.scanFolder(folder.id);
      expect(firstScan.addedFiles, 2);

      // Persist contentHash on alpha.md as indexing would, then move alpha.md -> moved/alpha_renamed.md.
      final docs = await docRepo.getDocumentsByFolder(folder.id);
      final alphaDoc = docs.firstWhere((d) => d.fileName == 'alpha.md');
      await docRepo.upsertDocuments([alphaDoc.copyWith(contentHash: expectedA, extractionStatus: ExtractionStatus.indexed)]);

      final movedDir = await Directory(p.join(tempRoot.path, 'moved')).create();
      final movedPath = p.join(movedDir.path, 'alpha_renamed.md');
      await fileA.rename(movedPath);

      final rescan = await discovery.scanFolder(folder.id);
      expect(rescan.movedFiles, 1);
      expect(rescan.removedFiles, 0);
      expect(rescan.addedFiles, 0);

      final updatedAlpha = await docRepo.getDocumentById(alphaDoc.id);
      expect(updatedAlpha, isNotNull);
      expect(updatedAlpha!.locator.rawValue, movedPath);
    });

    test('DesktopFileWatcher backed by Rust FolderWatcher filters exclusions and debounces bursts', () async {
      final dir = await Directory.systemTemp.createTemp('folio_r1_rust_watcher_');
      final gitDir = await Directory(p.join(dir.path, '.git')).create(recursive: true);
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final watcher = DesktopFileWatcher(debounceDuration: const Duration(milliseconds: 100), rustEngine: rustService);
      addTearDown(watcher.dispose);

      final folder = IndexedFolder(
        id: 'folder-rust-watch',
        displayName: 'RustWatch',
        locator: DocumentLocator.nativePath(dir.path),
        enabled: true,
        exclusions: [_ex('.git', isDirectory: true), _ex('*.tmp')],
        createdAt: DateTime.utc(2026),
      );

      final batches = <FileWatchBatch>[];
      final sub = watcher.batches.listen(batches.add);
      addTearDown(sub.cancel);

      await watcher.watchFolder(folder);
      expect(watcher.currentSnapshot.activeWatchCount, 1);

      await File(p.join(gitDir.path, 'HEAD')).writeAsString('ref: refs/heads/main');
      await File(p.join(dir.path, 'temp.tmp')).writeAsString('ignore');

      final noteFile = File(p.join(dir.path, 'live.md'));
      await noteFile.writeAsString('v1');
      await noteFile.writeAsString('v2');
      await noteFile.writeAsString('v3');

      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (batches.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }

      expect(batches, isNotEmpty);
      final allEvents = [for (final b in batches) ...b.events];
      expect(allEvents.any((e) => e.locator.rawValue.contains('.git')), isFalse);
      expect(allEvents.any((e) => e.locator.rawValue.endsWith('.tmp')), isFalse);
      expect(allEvents.any((e) => e.locator.rawValue == noteFile.path), isTrue);
    });
  });
}
