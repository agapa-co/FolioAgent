import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/library/knowledge_providers.dart';
import 'package:folio_agent/providers/system/local_mcp_providers.dart';
import 'package:folio_agent/services/mcp/headless_cli_runner.dart';
import 'package:folio_agent/services/parsers/media/audio_document_parser.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/services/platform/runtimes/onnx_speech_to_text_engine.dart';
import 'package:folio_agent/services/sync/crdt_sync_engine.dart';
import 'package:folio_agent/services/sync/lan_qr_codec.dart';

class _InMemoryPrefs extends SharedPreferencesService {
  final Map<String, Object> values = {};

  @override
  Future<void> saveData(String key, String data) async => values[key] = data;

  @override
  Future<String?> getData(String key) async => values[key] as String?;

  @override
  Future<void> saveBool(String key, bool value) async => values[key] = value;

  @override
  Future<bool?> getBool(String key) async => values[key] as bool?;

  @override
  Future<void> removeData(String key) async => values.remove(key);
}

class _FixedPowerMonitor implements IPowerMonitor {
  @override
  String get backendName => 'Test Power Monitor';

  @override
  BatteryPowerState get currentState => BatteryPowerState.acPower();

  @override
  Future<BatteryPowerState> refreshState() async => BatteryPowerState.acPower();

  @override
  Stream<BatteryPowerState> get stateStream => const Stream.empty();

  @override
  Future<void> dispose() async {}
}

class _MemorySecureStorage implements ISecureStorage {
  final Map<String, String> store = {};
  int accesses = 0;

  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<void> writeSecret({required String key, required String value}) async {
    accesses += 1;
    store[key] = value;
  }

  @override
  Future<String?> readSecret({required String key}) async {
    accesses += 1;
    return store[key];
  }

  @override
  Future<void> deleteSecret({required String key}) async => store.remove(key);

  @override
  Future<bool> containsSecret({required String key}) async => store.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => store.clear();
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('LAN QR Codec round-trip', () {
    test('Encodes folio-sync://pair URI with secret into QR matrix, PNG bytes, and decodes back accurately', () {
      final keys = CrdtSyncEngine.generateKeypair();
      final secret = CrdtSyncEngine.generateSharedSecret();
      final uri = Uri(
        scheme: 'folio-sync',
        host: 'pair',
        queryParameters: {
          'peerId': 'peer-desktop-qr-test',
          'name': 'Linux Workstation',
          'pub': keys.publicKeyHex,
          'host': '192.168.1.42',
          'port': '48421',
          'secret': secret,
        },
      ).toString();

      final matrix = LanQrCodec.encode(uri);
      expect(matrix.size, greaterThanOrEqualTo(21));

      final png = LanQrCodec.renderPngBytes(matrix, modulePixels: 6, quietZoneModules: 4);
      // Verify PNG magic signature.
      expect(png.sublist(0, 8), equals(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]));

      final rgb = LanQrCodec.renderRgbImage(matrix, modulePixels: 6, quietZoneModules: 4);
      final decoded = LanQrCodec.decodeFromRgbImage(rgb);
      expect(decoded, equals(uri));

      final parsed = CrdtSyncEngine.parsePairingUriWithSecret(decoded!);
      expect(parsed, isNotNull);
      expect(parsed!.peer.peerId, 'peer-desktop-qr-test');
      expect(parsed.host, '192.168.1.42');
      expect(parsed.port, 48421);
      expect(parsed.sharedSecret, secret);
    });
  });

  group('LocalMcpController loopback HTTP server', () {
    test('Stays lazy on build, serves authenticated 127.0.0.1 HTTP, and rotates OS keyring bearer token', () async {
      final db = FolioDatabase.inMemory();
      final keyring = _MemorySecureStorage();
      final container = ProviderContainer(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(_InMemoryPrefs()),
          powerMonitorProvider.overrideWithValue(_FixedPowerMonitor()),
          secureStorageProvider.overrideWithValue(keyring),
        ],
      );
      addTearDown(() async {
        await container.read(localMcpControllerProvider.notifier).stopServer();
        container.dispose();
        await db.close();
      });

      expect(container.read(localMcpControllerProvider).isRunning, isFalse);
      expect(keyring.accesses, 0);

      final started = await container.read(localMcpControllerProvider.notifier).startServer(port: 0);
      expect(started.port, greaterThan(0));
      expect(started.bearerToken.length, 64);

      final client = HttpClient();
      addTearDown(client.close);

      // Unauthenticated request MUST be rejected with 401.
      final unauthReq = await client.get('127.0.0.1', started.port, '/health');
      final unauthResp = await unauthReq.close();
      expect(unauthResp.statusCode, HttpStatus.unauthorized);
      await unauthResp.drain<void>();

      // Authenticated request MUST return 200 OK with readOnly: true.
      final authReq = await client.get('127.0.0.1', started.port, '/health');
      authReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${started.bearerToken}');
      final authResp = await authReq.close();
      expect(authResp.statusCode, HttpStatus.ok);
      final body = jsonDecode(await utf8.decoder.bind(authResp).join()) as Map<String, dynamic>;
      expect(body['readOnly'], isTrue);

      // Rotating bearer token invalidates old token and activates new token.
      final rotated = await container.read(localMcpControllerProvider.notifier).getOrRotateBearerToken(rotate: true);
      expect(rotated, isNot(equals(started.bearerToken)));
      final newPort = container.read(localMcpControllerProvider).boundPort!;

      // Use a fresh HttpClient so keep-alive sockets from before server restart are not reused.
      final clientAfterRotate = HttpClient();
      addTearDown(clientAfterRotate.close);
      final newAuthReq = await clientAfterRotate.get('127.0.0.1', newPort, '/health');
      newAuthReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer $rotated');
      final newAuthResp = await newAuthReq.close();
      expect(newAuthResp.statusCode, HttpStatus.ok);
      await newAuthResp.drain<void>();

      final configJson = await container.read(localMcpControllerProvider.notifier).buildClientConfigJson(includeBearerToken: true);
      expect(configJson, contains(rotated));
      expect(configJson, contains('http://127.0.0.1:$newPort/mcp'));

      await container.read(localMcpControllerProvider.notifier).stopServer();
      expect(container.read(localMcpControllerProvider).isRunning, isFalse);
    });
  });

  group('HeadlessCliRunner shorthand & --cli flag parsing', () {
    test('Accepts both README shorthand (search/stats) and --cli flags', () {
      final shortSearch = HeadlessCliRunner.parseArgs(['search', 'quarterly', 'budget', '--type', 'pdf,md', '--limit', '10', '--json']);
      expect(shortSearch, isA<HeadlessCliSearchCommand>());
      final s = shortSearch! as HeadlessCliSearchCommand;
      expect(s.query, 'quarterly budget');
      expect(s.fileTypes, containsAll(['pdf', 'md']));
      expect(s.limit, 10);
      expect(s.jsonOutput, isTrue);

      final shortStats = HeadlessCliRunner.parseArgs(['stats', '--json']);
      expect(shortStats, isA<HeadlessCliStatsCommand>());
      expect((shortStats! as HeadlessCliStatsCommand).jsonOutput, isTrue);

      final prefixed = HeadlessCliRunner.parseArgs(['--cli', 'stats']);
      expect(prefixed, isA<HeadlessCliStatsCommand>());

      expect(HeadlessCliRunner.parseArgs(['--mcp-stdio']), isA<HeadlessMcpStdioCommand>());
      expect(HeadlessCliRunner.parseArgs(['--portable']), isNull);
    });
  });

  group('Speech-to-Text wiring & Markdown Sidecar auto-mirroring', () {
    test('parserRegistryProvider wires OnnxSpeechToTextEngine into AudioDocumentParser', () async {
      final db = FolioDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(_InMemoryPrefs()),
          powerMonitorProvider.overrideWithValue(_FixedPowerMonitor()),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final stt = container.read(speechToTextEngineProvider);
      expect(stt, isA<OnnxSpeechToTextEngine>());

      final registry = container.read(parserRegistryProvider);
      final audioParser = registry.parsers.whereType<AudioDocumentParser>().single;
      expect(audioParser.speechToTextEngine, same(stt));
    });

    test('MarkdownSidecarController mirrors annotated documents into configured Notes directory', () async {
      final db = FolioDatabase.inMemory();
      final notesDir = await Directory.systemTemp.createTemp('folio_sidecar_test_');
      final container = ProviderContainer(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(_InMemoryPrefs()),
          powerMonitorProvider.overrideWithValue(_FixedPowerMonitor()),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
        if (await notesDir.exists()) await notesDir.delete(recursive: true);
      });

      final folder = await container
          .read(folderRepositoryProvider)
          .addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath(notesDir.path));
      final now = DateTime.now().toUtc();
      final doc = IndexedDocument(
        id: 'doc-sidecar-1',
        folderId: folder.id,
        locator: DocumentLocator.nativePath('${notesDir.path}/paper.pdf'),
        relativePath: 'paper.pdf',
        fileName: 'paper.pdf',
        mimeType: 'application/pdf',
        fileSize: 2048,
        lastModified: now,
        extractionStatus: ExtractionStatus.indexed,
      );
      await container.read(documentRepositoryProvider).upsertDocuments([doc]);
      await container
          .read(knowledgeRepositoryProvider)
          .createAnnotation(
            documentId: doc.id,
            kind: AnnotationKind.note,
            quoteText: 'Key finding from section 2',
            noteMarkdown: 'Verify against Q4 dataset',
          );

      await container.read(markdownSidecarControllerProvider.notifier).setNotesDirectoryPath(notesDir.path);
      await container.read(markdownSidecarControllerProvider.notifier).setEnabled(true);

      final mirrored = await container.read(markdownSidecarControllerProvider.notifier).mirrorAllAnnotatedDocumentsNow();
      expect(mirrored, 1);

      final mdFiles = notesDir.listSync().whereType<File>().where((f) => f.path.endsWith('.notes.md')).toList();
      expect(mdFiles, hasLength(1));
      final content = await mdFiles.single.readAsString();
      expect(content, contains('Key finding from section 2'));
      expect(content, contains('Verify against Q4 dataset'));
    });
  });
}
