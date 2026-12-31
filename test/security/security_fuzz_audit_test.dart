import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/agent/tools/controlled_tool_executor.dart';
import 'package:folio_agent/services/models/inspectors/gguf_inspector.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/keyword/fts_keyword_search_engine.dart';
import 'package:folio_agent/services/search/hybrid_search_engine.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';
import 'package:path/path.dart' as p;

Uint8List _zipWithEntries(List<({String name, List<int> data})> entries, {bool compress = true}) {
  final archive = Archive();
  for (final e in entries) {
    archive.addFile(ArchiveFile(e.name, e.data.length, Uint8List.fromList(e.data)));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive, level: compress ? DeflateLevel.bestCompression : DeflateLevel.none));
}

Uint8List _le32(int v) => (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
Uint8List _le64(int v) => (ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List();

Uint8List _ggufString(String s) {
  final b = utf8.encode(s);
  return Uint8List.fromList([..._le64(b.length), ...b]);
}

void main() {
  group('Adversarial Parser Fuzz & Boundary Audit', () {
    test('Rejects malformed, truncated, binary-spoofed, and encrypted PDF payloads without crashing', () async {
      const parser = PdfDocumentParser();
      final samples = <Uint8List>[
        Uint8List(0),
        Uint8List.fromList(utf8.encode('<html><body>not a pdf</body></html>')),
        Uint8List.fromList(utf8.encode('%PDF-1.7\n%corrupt_truncated_body')),
        Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34, 0, 0, 0xFF, 0xFE]),
      ];
      for (final bytes in samples) {
        await expectLater(
          () => parser.parse(DocumentParseInput(fileName: 'evil.pdf', mimeType: 'application/pdf', bytes: bytes, locator: '/tmp/evil.pdf')),
          throwsA(isA<DocumentParseException>()),
        );
      }
    });

    test('Blocks ZIP path traversal, >5000 entry bombs, OLE2 encrypted files, and extreme zip bombs across DOCX/XLSX/PPTX/EPUB', () async {
      final traversalZip = _zipWithEntries([(name: '../outside/evil.xml', data: utf8.encode('<x/>'))], compress: false);
      final tooManyEntriesZip = _zipWithEntries([
        for (var i = 0; i < 5005; i++) (name: 'word/e_$i.xml', data: const [65]),
      ], compress: false);
      // 4 MB of zeroes compresses to ~4 KB (~1000x ratio > maxSuspiciousCompressionRatio 150x).
      final ratioBombZip = _zipWithEntries([
        (name: 'word/document.xml', data: Uint8List(4 * 1024 * 1024)),
        (name: 'xl/sharedStrings.xml', data: Uint8List(4 * 1024 * 1024)),
        (name: 'ppt/slides/slide1.xml', data: Uint8List(4 * 1024 * 1024)),
        (name: 'OEBPS/ch1.xhtml', data: Uint8List(4 * 1024 * 1024)),
      ]);
      final ole2Header = Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0]);

      final docx = DocxDocumentParser();
      final xlsx = XlsxDocumentParser();
      final pptx = PptxDocumentParser();
      final epub = EpubDocumentParser();

      expect(
        () => SafeZipArchive.open(traversalZip, format: 'docx', formatLabel: 'DOCX', maxBytes: 1024 * 1024),
        throwsA(isA<DocumentParseException>()),
      );
      expect(
        () => SafeZipArchive.open(tooManyEntriesZip, format: 'docx', formatLabel: 'DOCX', maxBytes: 10 * 1024 * 1024),
        throwsA(isA<DocumentParseException>()),
      );
      expect(
        () => SafeZipArchive.open(ole2Header, format: 'docx', formatLabel: 'DOCX', maxBytes: 1024 * 1024),
        throwsA(isA<DocumentParseException>()),
      );

      for (final (parser, name, mime) in [
        (docx as IDocumentParser, 'bomb.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
        (xlsx as IDocumentParser, 'bomb.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
        (pptx as IDocumentParser, 'bomb.pptx', 'application/vnd.openxmlformats-officedocument.presentationml.presentation'),
        (epub as IDocumentParser, 'bomb.epub', 'application/epub+zip'),
      ]) {
        await expectLater(
          () async => parser.parse(DocumentParseInput(fileName: name, mimeType: mime, bytes: ratioBombZip, locator: '/tmp/$name')),
          throwsA(isA<DocumentParseException>()),
        );
      }
    });

    test('Handles binary NUL injection, invalid UTF-8, and huge single-line TXT & CSV safely', () {
      const txt = TxtDocumentParser();
      const csv = CsvDocumentParser();

      final binarySpoof = Uint8List.fromList([0x7F, 0x45, 0x4C, 0x46, 0x00, 0x00, 0x00, 0xFF, 0xFE, 0x00]);
      expect(
        () => txt.parse(DocumentParseInput(fileName: 'fake.txt', mimeType: 'text/plain', bytes: binarySpoof, locator: '/tmp/fake.txt')),
        throwsA(isA<DocumentParseException>()),
      );

      // Invalid UTF-8 bytes in a valid text file decode losslessly via Latin-1/replacement without crashing.
      final invalidUtf8 = Uint8List.fromList([72, 101, 108, 108, 111, 0xFF, 0xFE, 32, 87, 111, 114, 108, 100]);
      final decodedTxt = txt.parse(
        DocumentParseInput(fileName: 'latin.txt', mimeType: 'text/plain', bytes: invalidUtf8, locator: '/tmp/latin.txt'),
      );
      expect(decodedTxt.rawText, contains('Hello'));

      // Huge single-line TXT & CSV stay bounded and complete quickly.
      final hugeLine = Uint8List.fromList(utf8.encode('token ' * 40000));
      final parsedHugeTxt = txt.parse(
        DocumentParseInput(fileName: 'huge.txt', mimeType: 'text/plain', bytes: hugeLine, locator: '/tmp/huge.txt'),
      );
      expect(parsedHugeTxt.blocks, isNotEmpty);

      final hugeCellCsv = Uint8List.fromList(utf8.encode('col1,col2\n"${'x' * (CsvDocumentParser.maxCellLength + 100)}",ok\n'));
      expect(
        () => csv.parse(DocumentParseInput(fileName: 'huge.csv', mimeType: 'text/csv', bytes: hugeCellCsv, locator: '/tmp/huge.csv')),
        throwsA(isA<DocumentParseException>()),
      );
    });

    test('DesktopFileSystemAdapter breaks self-loop, mutual A<->B, and broken symlink cycles without infinite recursion', () async {
      final root = await Directory.systemTemp.createTemp('folio_symlink_fuzz_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });

      final subA = await Directory(p.join(root.path, 'a')).create();
      final subB = await Directory(p.join(root.path, 'b')).create();
      await File(p.join(subA.path, 'real.txt')).writeAsString('safe note');
      try {
        await Link(p.join(subA.path, 'loop_self')).create(subA.path);
        await Link(p.join(subA.path, 'to_b')).create(subB.path);
        await Link(p.join(subB.path, 'back_to_a')).create(subA.path);
        await Link(p.join(root.path, 'dangling_link.txt')).create(p.join(root.path, 'does_not_exist.txt'));
      } on FileSystemException {
        return;
      }

      const fs = DesktopFileSystemAdapter();
      final entries = await fs.listFilesRecursively(DocumentLocator.nativePath(root.path)).toList();
      expect(entries.map((e) => e.fileName).toList(), ['real.txt']);
    });

    test('ControlledToolExecutor & DocumentLocator reject path traversal, unknown tools, and unapproved exports', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final engine = HybridSearchEngine(
        keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: DriftEmbeddingRepository(db)),
        embeddingProviderResolver: () => null,
      );
      final executor = ControlledToolExecutor(
        hybridSearchEngine: engine,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        rankingConfigReader: () => const SearchRankingConfig(),
      );

      // Unknown / shell-injection-named tool -> throws ToolPermissionDeniedException.
      await expectLater(
        () => executor.execute(const AgentToolInvocation(callId: '1', toolName: 'exec_shell; rm -rf /', arguments: {})),
        throwsA(isA<ToolPermissionDeniedException>()),
      );

      // Path traversal / null-byte doc IDs -> throws ToolPermissionDeniedException.
      for (final evilId in const ['../../etc/passwd', 'doc\x00evil', r'C:\Windows\System32\cmd.exe']) {
        await expectLater(
          () => executor.execute(AgentToolInvocation(callId: '2', toolName: 'get_document_metadata', arguments: {'document_id': evilId})),
          throwsA(isA<ToolPermissionDeniedException>()),
        );
      }

      // Unapproved export_summary -> denied.
      await expectLater(
        () => executor.execute(
          const AgentToolInvocation(
            callId: '3',
            toolName: 'export_summary',
            arguments: {'title': 'Report', 'content': 'Secret', 'suggested_filename': 'safe.md'},
          ),
          onApprovalRequired: (_, _) async => false,
        ),
        throwsA(isA<ToolPermissionDeniedException>()),
      );

      // Export with traversal filename -> rejected BEFORE approval dialog!
      var prompted = false;
      await expectLater(
        () => executor.execute(
          const AgentToolInvocation(
            callId: '4',
            toolName: 'export_summary',
            arguments: {'title': 'Report', 'content': 'Safe text', 'suggested_filename': '../outside.md'},
          ),
          onApprovalRequired: (_, _) async {
            prompted = true;
            return true;
          },
        ),
        throwsA(isA<ToolPermissionDeniedException>()),
      );
      expect(prompted, isFalse);

      // Whitespace-only or empty locator rejected.
      expect(() => DocumentLocator.nativePath('   '), throwsArgumentError);
    });

    test('GgufInspector rejects bad magic, truncated headers, and deeply nested arrays', () async {
      const inspector = GgufInspector();

      await expectLater(
        () => inspector.inspectBytes(Uint8List.fromList(utf8.encode('<html>Not GGUF</html>'))),
        throwsA(isA<ModelCompatibilityException>()),
      );

      final truncatedKv = BytesBuilder()
        ..add(utf8.encode('GGUF'))
        ..add(_le32(3))
        ..add(_le64(0))
        ..add(_le64(1))
        ..add(_ggufString('general.architecture'))
        ..add(_le32(8))
        ..add(_le64(999999));
      await expectLater(() => inspector.inspectBytes(truncatedKv.toBytes()), throwsA(isA<ModelCompatibilityException>()));

      // Deeply nested GGUF arrays (> maxArrayNestingDepth) -> throws cleanly instead of stack overflow.
      final nested = BytesBuilder()
        ..add(utf8.encode('GGUF'))
        ..add(_le32(3))
        ..add(_le64(0))
        ..add(_le64(1))
        ..add(_ggufString('general.nested_bomb'))
        ..add(_le32(9)); // array
      for (var d = 0; d < GgufInspector.maxArrayNestingDepth + 2; d++) {
        nested.add(_le32(9));
        nested.add(_le64(1));
      }
      nested.add(_le32(4));
      nested.add(_le64(0));
      await expectLater(() => inspector.inspectBytes(nested.toBytes()), throwsA(isA<ModelCompatibilityException>()));
    });

    test('OcrLanguagePackManager rejects HTML error pages imported as .traineddata', () async {
      final db = FolioDatabase.inMemory();
      final root = await Directory.systemTemp.createTemp('folio_ocr_sec_');
      addTearDown(() async {
        await db.close();
        if (await root.exists()) await root.delete(recursive: true);
      });

      final htmlFile = File(p.join(root.path, 'fas.traineddata'));
      await htmlFile.writeAsString('<!DOCTYPE html><html>401 Unauthorized</html>');

      final manager = OcrLanguagePackManager(
        modelRepository: DriftModelRepository(db),
        fileSystem: const DesktopFileSystemAdapter(),
        storageRootProvider: () async => root,
      );
      addTearDown(manager.dispose);

      await expectLater(
        () => manager.importLocalTrainedData(locator: DocumentLocator.nativePath(htmlFile.path), fileName: 'fas.traineddata'),
        throwsA(isA<ModelCompatibilityException>()),
      );
    });
  });
}
