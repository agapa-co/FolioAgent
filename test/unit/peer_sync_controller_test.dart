import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/system/peer_sync_providers.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/services/sync/crdt_sync_engine.dart';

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

class _TrackingSecureStorage implements ISecureStorage {
  final Map<String, String> _store = {};
  int readCount = 0;
  int writeCount = 0;

  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<void> writeSecret({required String key, required String value}) async {
    writeCount += 1;
    _store[key] = value;
  }

  @override
  Future<String?> readSecret({required String key}) async {
    readCount += 1;
    return _store[key];
  }

  @override
  Future<void> deleteSecret({required String key}) async => _store.remove(key);

  @override
  Future<bool> containsSecret({required String key}) async => _store.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => _store.clear();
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

ProviderContainer _createDeviceContainer({
  required FolioDatabase db,
  required _InMemoryPrefs prefs,
  required _TrackingSecureStorage keyring,
}) {
  return ProviderContainer(
    overrides: [
      folioDatabaseProvider.overrideWithValue(db),
      sharedPreferencesServiceProvider.overrideWithValue(prefs),
      powerMonitorProvider.overrideWithValue(_FixedPowerMonitor()),
      secureStorageProvider.overrideWithValue(keyring),
      lanAddressesResolverProvider.overrideWithValue(() async => const ['127.0.0.1']),
      lanSyncBindAddressProvider.overrideWithValue(InternetAddress.loopbackIPv4),
    ],
  );
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });
  group('PeerSyncController & CrdtSyncEngine LAN P2P / Shared Folder wiring', () {
    test('build() stays completely offline and lazy without touching OS keyring or sockets', () async {
      final db = FolioDatabase.inMemory();
      final prefs = _InMemoryPrefs();
      final keyring = _TrackingSecureStorage();
      final container = _createDeviceContainer(db: db, prefs: prefs, keyring: keyring);
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final state = container.read(peerSyncControllerProvider);
      await container.read(peerSyncControllerProvider.notifier).ensureLoaded();

      expect(state.serverStatus.isRunning, isFalse);
      expect(keyring.readCount, 0);
      expect(keyring.writeCount, 0);
    });

    test('End-to-end encrypted LAN P2P pairing & bidirectional metadata convergence across two devices', () async {
      final dbA = FolioDatabase.inMemory();
      final dbB = FolioDatabase.inMemory();
      final prefsA = _InMemoryPrefs();
      final prefsB = _InMemoryPrefs();
      final keyringA = _TrackingSecureStorage();
      final keyringB = _TrackingSecureStorage();

      final containerA = _createDeviceContainer(db: dbA, prefs: prefsA, keyring: keyringA);
      final containerB = _createDeviceContainer(db: dbB, prefs: prefsB, keyring: keyringB);
      addTearDown(() async {
        await containerA.read(peerSyncControllerProvider.notifier).stopLanServer();
        await containerB.read(peerSyncControllerProvider.notifier).stopLanServer();
        containerA.dispose();
        containerB.dispose();
        await dbA.close();
        await dbB.close();
      });

      await containerA.read(peerSyncControllerProvider.notifier).setDisplayName('Linux Desktop');
      await containerB.read(peerSyncControllerProvider.notifier).setDisplayName('Android Phone');

      // Seed existing local metadata on Device A and Device B BEFORE sync was ever enabled.
      await containerA.read(knowledgeRepositoryProvider).createOrGetTag(name: 'work/specs', colorToken: TagColorToken.cobalt);
      await containerA.read(knowledgeRepositoryProvider).createCollection(name: 'Architecture', description: 'Design docs');
      await containerA
          .read(savedSearchRepositoryProvider)
          .saveSearch(
            name: 'PDF Specs',
            rawQuery: 'type:pdf spec',
            filter: const SearchFilter(fileTypes: {'pdf'}),
            mode: SearchMode.hybrid,
          );
      await containerA
          .read(memoryRepositoryProvider)
          .createMemory(title: 'Preference', content: 'Always cite exact section numbers.', category: AgentMemoryCategory.preference);

      await containerB.read(knowledgeRepositoryProvider).createOrGetTag(name: 'mobile/notes', colorToken: TagColorToken.emerald);
      await containerB.read(knowledgeRepositoryProvider).createCollection(name: 'Reading List', description: 'Offline papers');

      // Device B starts the opt-in LAN P2P listener on an ephemeral loopback port.
      final serverStatusB = await containerB.read(peerSyncControllerProvider.notifier).startLanServer(port: 0);
      expect(serverStatusB.isRunning, isTrue);
      expect(serverStatusB.boundPort, greaterThan(0));
      expect(serverStatusB.pairingUriWithSecret, isNotNull);

      final parsed = CrdtSyncEngine.parsePairingUriWithSecret(serverStatusB.pairingUriWithSecret!);
      expect(parsed, isNotNull);
      expect(parsed!.sharedSecret, isNotNull);
      expect(parsed.host, '127.0.0.1');
      expect(parsed.port, serverStatusB.boundPort);

      // Device A pairs with Device B's URI (adopting the Sync Group Secret automatically) and syncs.
      final firstRound = await containerA.read(peerSyncControllerProvider.notifier).pairAndSyncWithUri(serverStatusB.pairingUriWithSecret!);
      expect(firstRound.appliedOps, greaterThanOrEqualTo(2));
      expect(firstRound.pushedOps, greaterThanOrEqualTo(4));

      // Verify bidirectional convergence:
      final tagsA = (await containerA.read(knowledgeRepositoryProvider).getTags()).map((t) => t.name).toSet();
      final colsA = (await containerA.read(knowledgeRepositoryProvider).getCollections()).map((c) => c.name).toSet();
      expect(tagsA, containsAll(['work/specs', 'mobile/notes']));
      expect(colsA, containsAll(['Architecture', 'Reading List']));

      final tagsB = (await containerB.read(knowledgeRepositoryProvider).getTags()).map((t) => t.name).toSet();
      final colsB = (await containerB.read(knowledgeRepositoryProvider).getCollections()).map((c) => c.name).toSet();
      final savedB = (await containerB.read(savedSearchRepositoryProvider).getSavedSearches()).map((s) => s.name).toSet();
      final memsB = (await containerB.read(memoryRepositoryProvider).getMemories()).map((m) => m.content).toSet();
      expect(tagsB, containsAll(['work/specs', 'mobile/notes']));
      expect(colsB, containsAll(['Architecture', 'Reading List']));
      expect(savedB, contains('PDF Specs'));
      expect(memsB, contains('Always cite exact section numbers.'));

      // Verify subsequent one-tap sync via saved peer endpoint picks up fresh edits.
      await containerB.read(knowledgeRepositoryProvider).createOrGetTag(name: 'mobile/followup', colorToken: TagColorToken.amber);
      final peersOnA = await containerA.read(syncRepositoryProvider).getPeers();
      final remoteB = peersOnA.firstWhere((p) => p.peerId != containerA.read(peerSyncControllerProvider).config.localPeerId);
      final secondRound = await containerA.read(peerSyncControllerProvider.notifier).syncWithSavedPeer(remoteB);
      expect(secondRound.appliedOps, greaterThanOrEqualTo(1));
      final updatedTagsA = (await containerA.read(knowledgeRepositoryProvider).getTags()).map((t) => t.name).toSet();
      expect(updatedTagsA, contains('mobile/followup'));

      // Removing a peer deletes it and its saved endpoint.
      await containerA.read(peerSyncControllerProvider.notifier).removePeer(remoteB.peerId);
      expect(containerA.read(peerSyncControllerProvider).config.peerEndpoints.containsKey(remoteB.peerId), isFalse);
    });

    test('Transport A Shared Folder sync converges across two devices sharing a Sync Group Secret', () async {
      final dbA = FolioDatabase.inMemory();
      final dbB = FolioDatabase.inMemory();
      final syncDir = await Directory.systemTemp.createTemp('folio_shared_sync_ctrl_');
      final containerA = _createDeviceContainer(db: dbA, prefs: _InMemoryPrefs(), keyring: _TrackingSecureStorage());
      final containerB = _createDeviceContainer(db: dbB, prefs: _InMemoryPrefs(), keyring: _TrackingSecureStorage());
      addTearDown(() async {
        containerA.dispose();
        containerB.dispose();
        await dbA.close();
        await dbB.close();
        if (await syncDir.exists()) await syncDir.delete(recursive: true);
      });

      const sharedSecret = 'folio-test-shared-group-secret-0123456789';
      await containerA.read(peerSyncControllerProvider.notifier).setSharedSecret(sharedSecret);
      await containerB.read(peerSyncControllerProvider.notifier).setSharedSecret(sharedSecret);
      await containerA.read(peerSyncControllerProvider.notifier).setSharedSyncFolderPath(syncDir.path);
      await containerB.read(peerSyncControllerProvider.notifier).setSharedSyncFolderPath(syncDir.path);

      await containerA.read(knowledgeRepositoryProvider).createOrGetTag(name: 'folder-sync/alpha');
      await containerB.read(knowledgeRepositoryProvider).createOrGetTag(name: 'folder-sync/beta');

      await containerA.read(peerSyncControllerProvider.notifier).syncWithSharedFolder();
      await containerB.read(peerSyncControllerProvider.notifier).syncWithSharedFolder();
      await containerA.read(peerSyncControllerProvider.notifier).syncWithSharedFolder();

      final tagsA = (await containerA.read(knowledgeRepositoryProvider).getTags()).map((t) => t.name).toSet();
      final tagsB = (await containerB.read(knowledgeRepositoryProvider).getTags()).map((t) => t.name).toSet();
      expect(tagsA, containsAll(['folder-sync/alpha', 'folder-sync/beta']));
      expect(tagsB, containsAll(['folder-sync/alpha', 'folder-sync/beta']));
    });

    test('Rejects invalid pairing URI and self-pairing cleanly with UserFacingException', () async {
      final db = FolioDatabase.inMemory();
      final container = _createDeviceContainer(db: db, prefs: _InMemoryPrefs(), keyring: _TrackingSecureStorage());
      addTearDown(() async {
        await container.read(peerSyncControllerProvider.notifier).stopLanServer();
        container.dispose();
        await db.close();
      });

      await expectLater(
        () => container.read(peerSyncControllerProvider.notifier).pairAndSyncWithUri('not-a-valid-uri'),
        throwsA(isA<UserFacingException>()),
      );

      final status = await container.read(peerSyncControllerProvider.notifier).startLanServer(port: 0);
      await expectLater(
        () => container.read(peerSyncControllerProvider.notifier).pairAndSyncWithUri(status.pairingUriWithSecret!),
        throwsA(isA<UserFacingException>()),
      );
    });
  });
}
