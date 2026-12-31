import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';
import 'package:path/path.dart' as p;

class _TrackingTxtParser implements IDocumentParser {
  static const _delegate = TxtDocumentParser();
  final List<String> startedFiles;
  final List<int> concurrentCounts;
  final Duration delayPerFile;
  int _inFlight = 0;

  _TrackingTxtParser({required this.startedFiles, required this.concurrentCounts, this.delayPerFile = const Duration(milliseconds: 25)});

  @override
  String get id => _delegate.id;

  @override
  String get formatName => _delegate.formatName;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  Set<String> get supportedExtensions => _delegate.supportedExtensions;

  @override
  Set<String> get supportedMimeTypes => _delegate.supportedMimeTypes;

  @override
  int get maxFileBytes => _delegate.maxFileBytes;

  @override
  bool canParse({required String fileName, required String mimeType}) => _delegate.canParse(fileName: fileName, mimeType: mimeType);

  @override
  Future<ExtractedDocument> parse(DocumentParseInput input) async {
    _inFlight++;
    startedFiles.add(input.fileName);
    concurrentCounts.add(_inFlight);
    try {
      await Future<void>.delayed(delayPerFile);
      return _delegate.parse(input);
    } finally {
      _inFlight--;
    }
  }
}

class _DelayedEmbeddingProvider implements IEmbeddingProvider {
  @override
  String get modelId => 'test-embed-v1';

  @override
  int get dimensions => 4;

  @override
  int get maxSequenceLength => 256;

  @override
  bool get isReady => true;

  @override
  Future<List<Float32List>> embedPassages(List<String> passages, {EmbeddingCancellationToken? cancelToken}) async {
    await Future<void>.delayed(const Duration(milliseconds: 25));
    return [
      for (final t in passages) Float32List.fromList([t.length.toDouble() + 1, 0.5, 0.25, 0.125]),
    ];
  }

  @override
  Future<Float32List> embedQuery(String query, {EmbeddingCancellationToken? cancelToken}) async =>
      Float32List.fromList([1.0, 0.5, 0.25, 0.125]);

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Request #1: Unbounded indexing, streaming text extraction & auto-requeue', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_req1_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('streams large plain-text, Markdown, and CSV files line-by-line above streamingTextThresholdBytes', () async {
      final mdFile = File(p.join(tempDir.path, 'huge_handbook.md'));
      final buf = StringBuffer()..writeln('# Streaming Handbook');
      for (var i = 1; i <= 40; i++) {
        buf.writeln('## Section $i');
        buf.writeln('Paragraph $i describes unbounded streaming line-by-line extraction without RAM spikes.');
        buf.writeln();
      }
      await mdFile.writeAsString(buf.toString());

      final worker = DocumentExtractionWorker(
        parserRegistry: DocumentParserRegistry([const MarkdownDocumentParser(), const TxtDocumentParser(), const CsvDocumentParser()]),
        useIsolate: false,
        // Trigger streaming path on our synthetic fixture file without writing 250 MB to disk.
        streamingTextThresholdBytes: 512,
      );

      final doc = IndexedDocument(
        id: 'doc-stream-md',
        folderId: 'f1',
        locator: DocumentLocator.nativePath(mdFile.path),
        relativePath: 'huge_handbook.md',
        fileName: 'huge_handbook.md',
        mimeType: 'text/markdown',
        // Simulate a 310 MB file size metadata to prove >250 MB is not rejected.
        fileSize: 310 * 1024 * 1024,
        lastModified: DateTime.now().toUtc(),
      );

      final outcome = await worker.extractDocument(document: doc, fileSystem: DesktopFileSystemAdapter());
      expect(outcome.kind, DocumentExtractionOutcomeKind.indexed);
      expect(outcome.chunks, isNotEmpty);
      expect(outcome.chunks.map((c) => c.extractedText).join('\n'), contains('Section 40'));
      expect(outcome.chunks.any((c) => c.heading != null && c.heading!.startsWith('Section ')), isTrue);
      final meta = jsonDecode(outcome.chunks.first.locationMetadata!) as Map<String, Object?>;
      expect(meta['streamed'], isTrue);
    });

    test('SafeZipArchive allows unbounded archive size when maxBytes == 0 while still blocking ZIP bombs', () {
      // Build a highly compressible ZIP bomb payload (4 MB of zeros -> tiny compressed bytes, ratio >> 150x).
      final bombBytes = Uint8List(4 * 1024 * 1024);
      final archive = Archive()..addFile(ArchiveFile('bomb.xml', bombBytes.length, bombBytes));
      final encoded = Uint8List.fromList(ZipEncoder().encode(archive));

      expect(() {
        final safe = SafeZipArchive.open(encoded, format: 'docx', formatLabel: 'DOCX', maxBytes: DocumentParseInput.unlimitedMaxBytes);
        safe.readBytes('bomb.xml');
      }, throwsA(isA<DocumentParseException>()));
    });

    test('FolderDiscoveryService auto-requeues previously size-limit-skipped files on next scan', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final fs = DesktopFileSystemAdapter();
      final discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs);

      final bigTxt = File(p.join(tempDir.path, 'formerly_skipped.txt'));
      await bigTxt.writeAsString('Previously skipped for exceeding 250 MB.');
      final stat = await bigTxt.stat();

      final folder = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath(tempDir.path));
      await docRepo.upsertDocuments([
        IndexedDocument(
          id: 'doc-old-skip',
          folderId: folder.id,
          locator: DocumentLocator.nativePath(bigTxt.path),
          relativePath: 'formerly_skipped.txt',
          fileName: 'formerly_skipped.txt',
          mimeType: 'text/plain',
          fileSize: stat.size,
          lastModified: stat.modified.toUtc(),
          extractionStatus: ExtractionStatus.skipped,
          errorMessage: 'File exceeds parser size limit of 250.0 MB.',
        ),
      ]);

      final scan = await discovery.scanFolder(folder.id);
      expect(scan.updatedFiles, greaterThanOrEqualTo(1));

      final reloaded = await docRepo.getDocumentById('doc-old-skip');
      expect(reloaded, isNotNull);
      expect(reloaded!.extractionStatus, ExtractionStatus.pending);
      expect(reloaded.errorMessage, isNull);
    });
  });

  group('Size-sorted indexing, heavy-file phase, concurrency=1 & ETAs', () {
    late Directory tempDir;
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftIndexingJobRepository jobRepo;
    late DriftEmbeddingRepository embeddingRepo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_req23_test_');
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      jobRepo = DriftIndexingJobRepository(db);
      embeddingRepo = DriftEmbeddingRepository(db);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('IndexingEtaEstimator & EmbeddingEtaEstimator format and smooth ETAs across formats', () {
      expect(formatCompactEta(const Duration(seconds: 6)), '< 10s left');
      expect(formatCompactEta(const Duration(seconds: 25)), '~25s left');
      expect(formatCompactEta(const Duration(minutes: 2, seconds: 15)), '~2m 15s left');
      expect(formatCompactEta(const Duration(hours: 1, minutes: 4)), '~1h 4m left');
      expect(formatCompactBytes(512), '512 B');
      expect(formatCompactBytes(25 * 1024 * 1024), '25.0 MB');
      expect(formatCompactBytes(2 * 1024 * 1024 * 1024), '2.00 GB');

      final eta = IndexingEtaEstimator();
      final docs = [
        IndexedDocument(
          id: 'd1',
          folderId: 'f1',
          locator: DocumentLocator.nativePath('/a.txt'),
          relativePath: 'a.txt',
          fileName: 'a.txt',
          mimeType: 'text/plain',
          fileSize: 5 * 1024 * 1024,
          lastModified: DateTime.utc(2026, 1, 1),
        ),
        IndexedDocument(
          id: 'd2',
          folderId: 'f1',
          locator: DocumentLocator.nativePath('/b.pdf'),
          relativePath: 'b.pdf',
          fileName: 'b.pdf',
          mimeType: 'application/pdf',
          fileSize: 30 * 1024 * 1024,
          lastModified: DateTime.utc(2026, 1, 1),
        ),
      ];

      final initial = eta.estimateRemaining(
        remainingDocs: docs,
        normalConcurrency: 2,
        heavyThresholdBytes: IndexingPipeline.defaultHeavyFileThresholdBytes,
      );
      expect(initial, isNotNull);
      expect(initial!.inSeconds, greaterThan(0));

      eta.recordSample(document: docs[0], elapsed: const Duration(milliseconds: 500));
      final afterSample = eta.estimateRemaining(
        remainingDocs: [docs[1]],
        normalConcurrency: 2,
        heavyThresholdBytes: IndexingPipeline.defaultHeavyFileThresholdBytes,
      );
      expect(afterSample, isNotNull);
      expect(afterSample!.inSeconds, greaterThan(0));

      final embedEta = EmbeddingEtaEstimator();
      expect(embedEta.estimateRemaining(100), isNull);
      embedEta.recordBatch(chunkCount: 20, elapsed: const Duration(seconds: 2));
      expect(embedEta.smoothedChunksPerSecond, closeTo(10.0, 0.01));
      final rem = embedEta.estimateRemaining(50);
      expect(rem, isNotNull);
      expect(rem!.inSeconds, inInclusiveRange(4, 6));
    });

    test('IndexingPipeline sorts ascending by size, runs heavy files last with concurrency 1, and emits notices + ETA', () async {
      // Create 4 files of distinct sizes (two normal < 2 KB, two heavy >= 2 KB).
      final fHeavy2 = File(p.join(tempDir.path, 'heavy_large.txt'));
      final fSmall1 = File(p.join(tempDir.path, 'small_a.txt'));
      final fHeavy1 = File(p.join(tempDir.path, 'heavy_medium.txt'));
      final fSmall2 = File(p.join(tempDir.path, 'small_b.txt'));

      await fSmall1.writeAsString('a' * 100);
      await fSmall2.writeAsString('b' * 400);
      await fHeavy1.writeAsString('c' * 2500);
      await fHeavy2.writeAsString('d' * 4000);

      final startedFiles = <String>[];
      final concurrentCounts = <int>[];
      final trackingParser = _TrackingTxtParser(
        startedFiles: startedFiles,
        concurrentCounts: concurrentCounts,
        delayPerFile: const Duration(milliseconds: 30),
      );

      final fs = DesktopFileSystemAdapter();
      final discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs);
      final pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(
          parserRegistry: DocumentParserRegistry([trackingParser]),
          useIsolate: false,
          streamingTextThresholdBytes: 100 * 1024 * 1024,
        ),
        maxConcurrency: 2,
        heavyFileThresholdBytes: 2000,
      );
      addTearDown(pipeline.dispose);

      final snapshots = <IndexingPipelineSnapshot>[];
      final sub = pipeline.snapshots.listen(snapshots.add);
      addTearDown(sub.cancel);

      final folder = await folderRepo.addFolder(displayName: 'Sorted', locator: DocumentLocator.nativePath(tempDir.path));
      final job = await pipeline.indexFolder(folder.id);

      expect(job, isNotNull);
      expect(job!.status, IndexingJobStatus.completed);
      expect(startedFiles, hasLength(4));

      // Normal files must both start before any heavy file begins.
      final heavy1Idx = startedFiles.indexOf('heavy_medium.txt');
      final heavy2Idx = startedFiles.indexOf('heavy_large.txt');
      final small1Idx = startedFiles.indexOf('small_a.txt');
      final small2Idx = startedFiles.indexOf('small_b.txt');
      expect(small1Idx, lessThan(heavy1Idx));
      expect(small2Idx, lessThan(heavy1Idx));
      // Heavy files must be sorted ascending by size and processed sequentially (concurrency == 1).
      expect(heavy1Idx, lessThan(heavy2Idx));
      expect(concurrentCounts[heavy1Idx], 1);
      expect(concurrentCounts[heavy2Idx], 1);

      // Verify upfront heavy-file notice, active heavy-file phase, heavyPhaseEnteredAt, and non-null ETA.
      expect(snapshots.any((s) => s.heavyFilesNotice != null && !s.isIndexingHeavyFiles), isTrue);
      expect(snapshots.any((s) => s.isIndexingHeavyFiles && s.heavyPhaseEnteredAt != null), isTrue);
      expect(snapshots.any((s) => s.estimatedTimeRemaining != null), isTrue);
    });

    test('EmbeddingQueueService computes smoothed estimatedTimeRemaining during embedding pass', () async {
      final modelRepo = DriftModelRepository(db);
      final now = DateTime.utc(2026, 8, 1);
      await modelRepo.upsertModel(
        ModelAsset(
          id: 'test-embed-v1',
          name: 'Test Embed',
          role: ModelRole.embedding,
          format: ModelFormat.onnx,
          modelPath: p.join(tempDir.path, 'embed.onnx'),
          modelSize: 1024,
          modelArchitecture: 'bert',
          embeddingDimensions: 4,
          installedAt: now,
        ),
      );
      final folder = await folderRepo.addFolder(displayName: 'Emb', locator: DocumentLocator.nativePath(tempDir.path));
      await docRepo.upsertDocuments([
        IndexedDocument(
          id: 'doc-emb-1',
          folderId: folder.id,
          locator: DocumentLocator.nativePath(p.join(tempDir.path, 'emb.txt')),
          relativePath: 'emb.txt',
          fileName: 'emb.txt',
          mimeType: 'text/plain',
          fileSize: 500,
          lastModified: now,
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: now,
        ),
      ]);
      await docRepo.replaceDocumentChunks('doc-emb-1', [
        for (var i = 0; i < 6; i++)
          DocumentChunk(
            id: 'chunk-$i',
            documentId: 'doc-emb-1',
            chunkIndex: i,
            extractedText: 'Embedding ETA chunk content number $i for testing.',
            startOffset: i * 50,
            endOffset: (i + 1) * 50,
          ),
      ]);

      final queue = EmbeddingQueueService(
        embeddingRepository: embeddingRepo,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: embeddingRepo),
        batchSize: 2,
      );
      addTearDown(queue.dispose);

      final snapshots = <EmbeddingQueueSnapshot>[];
      final sub = queue.snapshots.listen(snapshots.add);
      addTearDown(sub.cancel);

      final finalSnap = await queue.reembedLibrary(provider: _DelayedEmbeddingProvider(), modelName: 'Test Embed');

      expect(snapshots.any((s) => s.isRunning && s.estimatedTimeRemaining != null), isTrue);
      expect(finalSnap.isRunning, isFalse);
      expect(finalSnap.embeddedChunks, 6);
    });
  });
}
