import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_knowledge_repository.dart';
import 'package:folio_agent/data/repositories/drift_revisions_sync_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/sync/sync.dart';
import 'package:folio_agent/services/knowledge/knowledge_graph_service.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/services/mcp/headless_cli_runner.dart';
import 'package:folio_agent/services/mcp/local_mcp_server.dart';
import 'package:folio_agent/services/parsers/document_parser_registry.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/keyword/fts_keyword_search_engine.dart';
import 'package:folio_agent/services/search/hybrid_search_engine.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';
import 'package:folio_agent/services/sync/crdt_sync_engine.dart';
import 'package:path/path.dart' as p;

class _MemSecureStorage implements ISecureStorage {
  final Map<String, String> _map = {};

  @override
  String get backendName => 'MemoryKeyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'MemoryKeyring');

  @override
  Future<void> writeSecret({required String key, required String value}) async => _map[key] = value;

  @override
  Future<String?> readSecret({required String key}) async => _map[key];

  @override
  Future<void> deleteSecret({required String key}) async => _map.remove(key);

  @override
  Future<bool> containsSecret({required String key}) async => _map.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => _map.clear();
}

void main() {
  group('Knowledge Graph, Revisions, Read-Only MCP/CLI & Zero-Cloud CRDT Sync', () {
    test('Deterministic Knowledge Graph, Related Panel, and bounded revision snapshot capture on re-index', () async {
      final db = FolioDatabase.inMemory();
      final tempDir = await Directory.systemTemp.createTemp('folio_p3_p4_');
      addTearDown(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final f1 = File(p.join(tempDir.path, 'spec.md'));
      final f2 = File(p.join(tempDir.path, 'engine.md'));
      await f1.writeAsString('# Spec\nSee [engine](engine.md) and DOI 10.1000/folio123.\nVersion 1 content.');
      await f2.writeAsString('# Engine\nImplements paper 10.1000/folio123 with class FolioGraphEngine.');

      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final jobRepo = DriftIndexingJobRepository(db);
      final knowledgeRepo = DriftKnowledgeRepository(db);
      final revRepo = DriftRevisionSnapshotRepository(db);
      const fs = DesktopFileSystemAdapter();

      final folder = await folderRepo.addFolder(displayName: 'Specs', locator: DocumentLocator.nativePath(tempDir.path));
      final pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs),
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
        revisionSnapshotRepository: revRepo,
      );
      addTearDown(pipeline.dispose);
      await pipeline.indexFolder(folder.id);

      final docs = await docRepo.getAllDocuments();
      final specDoc = docs.firstWhere((d) => d.fileName == 'spec.md');
      final engineDoc = docs.firstWhere((d) => d.fileName == 'engine.md');

      final tag = await knowledgeRepo.createOrGetTag(name: 'architecture');
      await knowledgeRepo.addTagToDocuments(tag.id, [specDoc.id, engineDoc.id]);

      // Build deterministic 3-layer Knowledge Graph
      final graphSvc = KnowledgeGraphService(documentRepository: docRepo, folderRepository: folderRepo, knowledgeRepository: knowledgeRepo);
      final graph = await graphSvc.buildGraph();
      expect(graph.nodes, hasLength(2));
      final kinds = {for (final e in graph.edges) e.kind};
      expect(kinds, containsAll([GraphEdgeKind.explicitReference, GraphEdgeKind.sharedEntity, GraphEdgeKind.sharedTag]));
      expect(graph.egoGraph(specDoc.id, maxHops: 1).nodes, hasLength(2));

      // Related Across Library
      final related = await graphSvc.findRelatedDocuments(sourceDocument: specDoc);
      expect(related.map((r) => r.documentId), contains(engineDoc.id));

      // Modify spec.md and re-index -> captures zlib-compressed revision snapshot!
      await f1.writeAsString('# Spec\nSee [engine](engine.md) and DOI 10.1000/folio123.\nVersion 2 updated content.');
      await pipeline.indexFolder(folder.id);

      final snapshots = await revRepo.getSnapshotsForDocument(specDoc.id);
      expect(snapshots, hasLength(1));
      expect(KnowledgeGraphService.decompressSnapshotText(snapshots.single), contains('Version 1 content.'));
    });

    test('Read-Only LocalMcpServer enforces bearer auth, blocks writes, and HeadlessCliRunner executes search/stats', () async {
      final db = FolioDatabase.inMemory();
      final tempDir = await Directory.systemTemp.createTemp('folio_p3_mcp_');
      addTearDown(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      await File(p.join(tempDir.path, 'guide.md')).writeAsString('# MCP Guide\nFolioAgent local read-only MCP search.');
      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final jobRepo = DriftIndexingJobRepository(db);
      final knowledgeRepo = DriftKnowledgeRepository(db);
      final embRepo = DriftEmbeddingRepository(db);
      const fs = DesktopFileSystemAdapter();

      final folder = await folderRepo.addFolder(displayName: 'Guides', locator: DocumentLocator.nativePath(tempDir.path));
      final pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs),
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
      );
      addTearDown(pipeline.dispose);
      await pipeline.indexFolder(folder.id);

      final search = HybridSearchEngine(
        keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: embRepo),
        embeddingProviderResolver: () => null,
      );
      final keyring = _MemSecureStorage();
      final mcp = LocalMcpServer(
        searchEngine: search,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        knowledgeRepository: knowledgeRepo,
        secureStorage: keyring,
      );
      addTearDown(mcp.stopLoopbackHttp);

      // JSON-RPC tools/list exposes ONLY the 5 audited read-only tools
      final listResp = await mcp.handleJsonRpcLine(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'}));
      final tools = ((listResp?['result'] as Map)['tools'] as List).map((t) => (t as Map)['name']).toSet();
      expect(tools, LocalMcpServer.readOnlyAllowedTools);

      // Attempting any destructive/write tool is strictly blocked
      final blockedResp = await mcp.handleJsonRpcLine(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/call',
          'params': {'name': 'delete_file', 'arguments': {}},
        }),
      );
      expect(blockedResp?['error'], isNotNull);

      // Loopback HTTP requires keyring bearer token
      final started = await mcp.startLoopbackHttp();
      final client = HttpClient();
      addTearDown(client.close);

      final unauthReq = await client.getUrl(Uri.parse('http://127.0.0.1:${started.port}/health'));
      final unauthRes = await unauthReq.close();
      expect(unauthRes.statusCode, HttpStatus.unauthorized);
      await unauthRes.drain<void>();

      final authReq = await client.postUrl(Uri.parse('http://127.0.0.1:${started.port}/mcp'));
      authReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${started.bearerToken}');
      authReq.write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {
            'name': 'search_documents',
            'arguments': {'query': 'MCP Guide'},
          },
        }),
      );
      final authRes = await authReq.close();
      expect(authRes.statusCode, HttpStatus.ok);
      final body = await utf8.decoder.bind(authRes).join();
      expect(body, contains('guide.md'));

      // Headless CLI parser & runner
      final cmd = HeadlessCliRunner.parseArgs(['--cli', 'search', 'MCP', '--type', 'md', '--json']);
      expect(cmd, isA<HeadlessCliSearchCommand>());
      final cliJson = await HeadlessCliRunner.execute(
        command: cmd!,
        searchEngine: search,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        knowledgeRepository: knowledgeRepo,
      );
      final decodedCli = jsonDecode(cliJson) as Map<String, dynamic>;
      expect(decodedCli['totalMatches'], 1);
    });

    test('Zero-Cloud CRDT Sync converges across offline Desktop & Mobile peers via Shared Folder and LAN P2P', () async {
      final dbA = FolioDatabase.inMemory();
      final dbB = FolioDatabase.inMemory();
      final syncDir = await Directory.systemTemp.createTemp('folio_crdt_sync_');
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
        if (await syncDir.exists()) await syncDir.delete(recursive: true);
      });

      final keysA = CrdtSyncEngine.generateKeypair();
      final keysB = CrdtSyncEngine.generateKeypair();

      final engineA = CrdtSyncEngine(
        localPeerId: 'peer-desktop-a',
        localDisplayName: 'Linux Workstation',
        localPrivateKeyHex: keysA.privateKeyHex,
        localPublicKeyHex: keysA.publicKeyHex,
        sharedSigningSecret: 'shared-pair-secret-0123456789',
        syncRepository: DriftSyncRepository(dbA),
        knowledgeRepository: DriftKnowledgeRepository(dbA),
      );
      final engineB = CrdtSyncEngine(
        localPeerId: 'peer-mobile-b',
        localDisplayName: 'Android Phone',
        localPrivateKeyHex: keysB.privateKeyHex,
        localPublicKeyHex: keysB.publicKeyHex,
        sharedSigningSecret: 'shared-pair-secret-0123456789',
        syncRepository: DriftSyncRepository(dbB),
        knowledgeRepository: DriftKnowledgeRepository(dbB),
      );

      // Concurrent offline edits on Peer A and Peer B
      await engineA.appendLocalOp(
        entityType: SyncEntityType.tag,
        entityId: 'tag-1',
        payload: {'op': 'upsert', 'name': 'research/offline', 'colorToken': 'cobalt'},
      );
      await engineB.appendLocalOp(
        entityType: SyncEntityType.collection,
        entityId: 'col-1',
        payload: {'op': 'upsert', 'name': 'Field Notes', 'description': 'Captured on mobile'},
      );

      // Transport A: Shared Folder (.foliosync/)
      await engineA.syncWithSharedFolder(syncDir);
      final roundB = await engineB.syncWithSharedFolder(syncDir);
      final roundA2 = await engineA.syncWithSharedFolder(syncDir);

      expect(roundB.appliedOps, 1);
      expect(roundA2.appliedOps, 1);
      expect((await DriftKnowledgeRepository(dbB).getTags()).map((t) => t.name), contains('research/offline'));
      expect((await DriftKnowledgeRepository(dbA).getCollections()).map((c) => c.name), contains('Field Notes'));

      // Tampered op signature MUST be rejected
      final tampered = SyncCrdtOp(
        opId: 'tampered-1',
        peerId: 'peer-mobile-b',
        hlcTimestamp: HlcClock().tick(),
        entityType: SyncEntityType.tag,
        entityId: 'evil-tag',
        payloadJson: '{"op":"upsert","name":"evil"}',
        signatureHex: '0000badsignature',
        appliedAt: DateTime.now().toUtc(),
      );
      expect(await engineA.applyRemoteOp(tampered), isFalse);

      // Transport B: Direct Encrypted LAN P2P over loopback TCP + QR pairing URI
      final serverB = await engineB.startLanP2pServer();
      addTearDown(serverB.close);

      final uri = engineB.buildPairingUri(host: '127.0.0.1', port: serverB.port);
      final parsedPairing = CrdtSyncEngine.parsePairingUri(uri);
      expect(parsedPairing, isNotNull);

      await engineB.appendLocalOp(
        entityType: SyncEntityType.tag,
        entityId: 'tag-lan',
        payload: {'op': 'upsert', 'name': 'lan/synced', 'colorToken': 'emerald'},
      );
      final lanSummary = await engineA.syncWithLanPeer(peer: parsedPairing!.peer, host: parsedPairing.host, port: parsedPairing.port);
      expect(lanSummary.appliedOps, greaterThanOrEqualTo(1));
      expect((await DriftKnowledgeRepository(dbA).getTags()).map((t) => t.name), contains('lan/synced'));
    });
  });
}
