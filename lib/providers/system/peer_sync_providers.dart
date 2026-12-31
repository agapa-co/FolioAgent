import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_file_picker.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/domain/sync/sync.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/platform/common/app_temp_directory.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/services/sync/crdt_sync_engine.dart';
import 'package:folio_agent/services/sync/lan_qr_codec.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Discovers local non-loopback IPv4 LAN addresses, ordering private RFC-1918
/// ranges first (`192.168.*`, `10.*`, `172.16-31.*`). Overridable in tests.
final lanAddressesResolverProvider = Provider<Future<List<String>> Function()>((ref) {
  return () async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      final preferred = <String>[];
      final other = <String>[];
      final seen = <String>{};
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address.trim();
          if (ip.isEmpty || !seen.add(ip)) continue;
          if (_isPrivateLanIpv4(ip)) {
            preferred.add(ip);
          } else {
            other.add(ip);
          }
        }
      }
      final combined = [...preferred, ...other];
      return combined.isNotEmpty ? combined : const ['127.0.0.1'];
    } catch (_) {
      return const ['127.0.0.1'];
    }
  };
});

bool _isPrivateLanIpv4(String ip) {
  if (ip.startsWith('192.168.') || ip.startsWith('10.')) return true;
  if (ip.startsWith('172.')) {
    final parts = ip.split('.');
    if (parts.length == 4) {
      final second = int.tryParse(parts[1]) ?? -1;
      return second >= 16 && second <= 31;
    }
  }
  return false;
}

/// Bind address used when starting the opt-in encrypted LAN P2P TCP listener.
/// Defaults to `InternetAddress.anyIPv4` (`0.0.0.0`) so LAN peers can connect;
/// overridable to `InternetAddress.loopbackIPv4` in isolated tests.
final lanSyncBindAddressProvider = Provider<InternetAddress>((ref) => InternetAddress.anyIPv4);

/// Reactive list of paired remote sync peers (excluding the local device itself).
final pairedSyncPeersProvider = StreamProvider<List<SyncPeer>>((ref) {
  final localPeerId = ref.watch(peerSyncControllerProvider.select((s) => s.config.localPeerId));
  return ref.watch(syncRepositoryProvider).watchPeers().map((peers) {
    return [
      for (final peer in peers)
        if (peer.peerId != localPeerId) peer,
    ];
  });
});

/// Controller for Zero-Cloud CRDT Sync (**Transport A**: Shared Folder `.foliosync/`
/// and **Transport B**: Direct Encrypted LAN P2P over X25519 + ChaCha20-Poly1305).
///
/// Privacy & offline-startup invariants:
/// - Never binds any socket, probes network interfaces, or touches the OS keyring
///   during app startup (`build()` only reads lightweight `SharedPreferences` config).
/// - All private keys (`folio_sync_x25519_priv_v1`) and group signing secrets
///   (`folio_sync_shared_secret_v1`) are stored strictly in `ISecureStorage` (OS keyring).
class PeerSyncController extends Notifier<PeerSyncState> {
  static const String configStorageKey = 'peer_sync_config_v1';
  static const String privateKeySecretKey = 'folio_sync_x25519_priv_v1';
  static const String sharedSecretKey = 'folio_sync_shared_secret_v1';
  static const Uuid _uuid = Uuid();

  bool _mutatedLocally = false;
  Future<void>? _loadFuture;
  ServerSocket? _lanServer;
  CrdtSyncEngine? _activeEngine;

  @override
  PeerSyncState build() {
    _mutatedLocally = false;
    _lanServer = null;
    _activeEngine = null;
    ref.onDispose(() {
      unawaited(_closeServerQuietly());
    });
    _loadFuture = _loadConfig();
    return PeerSyncState(config: PeerSyncConfig(displayName: _defaultDisplayName()));
  }

  /// Waits for persisted [PeerSyncConfig] to finish loading from storage.
  Future<PeerSyncState> ensureLoaded() async {
    final pending = _loadFuture;
    if (pending != null) {
      await pending;
    }
    return ref.mounted ? state : const PeerSyncState();
  }

  SharedPreferencesService get _prefs => ref.read(sharedPreferencesServiceProvider);

  static String _defaultDisplayName() {
    if (isAndroid) return 'Android Device';
    if (isIOS) return 'iOS Device';
    if (isMacOS) return 'macOS Workstation';
    if (isWindows) return 'Windows PC';
    if (isLinux) return 'Linux Workstation';
    return 'FolioAgent Device';
  }

  Future<void> _loadConfig() async {
    try {
      final raw = await _prefs.getData(configStorageKey);
      if (!ref.mounted || _mutatedLocally || raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final parsed = PeerSyncConfig.fromJson(decoded, fallbackDisplayName: _defaultDisplayName());
        state = state.copyWith(config: parsed);
      }
    } catch (_) {
      // Keep defaults when preferences are unavailable in isolated tests.
    }
  }

  Future<void> _persistConfig(PeerSyncConfig next) async {
    _mutatedLocally = true;
    state = state.copyWith(config: next);
    try {
      await _prefs.saveData(configStorageKey, jsonEncode(next.toJson()));
    } catch (_) {}
  }

  /// Lazily initializes (or reloads) the local device's peer ID, X25519 keypair,
  /// and sync group secret in OS-native `ISecureStorage`, returning a ready [CrdtSyncEngine].
  Future<CrdtSyncEngine> _buildEngine({String? overrideSharedSecret}) async {
    await ensureLoaded();

    var config = state.config;
    var peerId = config.localPeerId;
    if (peerId == null || peerId.isEmpty) {
      peerId = 'peer-${_uuid.v4()}';
      config = config.copyWith(localPeerId: peerId);
      await _persistConfig(config);
    }

    final secureStorage = ref.read(secureStorageProvider);
    final rustEngine = ref.read(rustEngineServiceProvider);

    var privHex = (await secureStorage.readSecret(key: privateKeySecretKey))?.trim();
    if (privHex == null || privHex.length != 64) {
      final generated = CrdtSyncEngine.generateKeypair(rustEngine: rustEngine);
      privHex = generated.privateKeyHex;
      await secureStorage.writeSecret(key: privateKeySecretKey, value: privHex);
    }
    final pubHex = CrdtSyncEngine.derivePublicKeyHex(privateKeyHex: privHex, rustEngine: rustEngine);

    String sharedSecret;
    if (overrideSharedSecret != null && overrideSharedSecret.trim().length >= 16) {
      sharedSecret = overrideSharedSecret.trim();
      await secureStorage.writeSecret(key: sharedSecretKey, value: sharedSecret);
    } else {
      final savedSecret = (await secureStorage.readSecret(key: sharedSecretKey))?.trim();
      if (savedSecret != null && savedSecret.length >= 16) {
        sharedSecret = savedSecret;
      } else {
        sharedSecret = CrdtSyncEngine.generateSharedSecret();
        await secureStorage.writeSecret(key: sharedSecretKey, value: sharedSecret);
      }
    }

    final maxHlc = await ref.read(syncRepositoryProvider).getMaxHlcTimestamp();
    final engine = CrdtSyncEngine(
      localPeerId: peerId,
      localDisplayName: config.displayName,
      localPrivateKeyHex: privHex,
      localPublicKeyHex: pubHex,
      sharedSigningSecret: sharedSecret,
      syncRepository: ref.read(syncRepositoryProvider),
      knowledgeRepository: ref.read(knowledgeRepositoryProvider),
      savedSearchRepository: ref.read(savedSearchRepositoryProvider),
      workflowRepository: ref.read(customWorkflowRepositoryProvider),
      memoryRepository: ref.read(memoryRepositoryProvider),
      readingStateRepository: ref.read(readingStateRepositoryProvider),
      conversationRepository: ref.read(conversationRepositoryProvider),
      rustEngine: rustEngine,
      initialHlc: maxHlc,
    );
    _activeEngine = engine;
    if (ref.mounted) {
      state = state.copyWith(localPublicKeyHex: pubHex);
    }
    return engine;
  }

  /// Updates the local device's human-readable name shown to paired peers.
  Future<void> setDisplayName(String displayName) async {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) {
      throw const UserFacingException('Device name cannot be empty.');
    }
    await ensureLoaded();
    final next = state.config.copyWith(displayName: trimmed);
    await _persistConfig(next);
    if (state.serverStatus.isRunning) {
      await _restartServerWithUpdatedEngine();
    }
  }

  /// Updates the preferred TCP port (`0` = automatic ephemeral port, `1024..65535` recommended).
  Future<void> setLanPort(int port) async {
    if (port < 0 || port > 65535) {
      throw const UserFacingException('Port must be between 0 (auto) and 65535.');
    }
    await ensureLoaded();
    await _persistConfig(state.config.copyWith(lanPort: port));
    if (state.serverStatus.isRunning) {
      await stopLanServer();
      await startLanServer(port: port);
    }
  }

  /// Starts the opt-in encrypted LAN P2P TCP server and generates pairing URIs.
  Future<LanSyncServerStatus> startLanServer({int? port}) async {
    await ensureLoaded();
    if (state.isBusy) return state.serverStatus;
    state = state.copyWith(isBusy: true);
    try {
      await _closeServerQuietly();
      final engine = await _buildEngine();
      await engine.snapshotLocalMetadata();

      final requestedPort = port ?? state.config.effectiveLanPort;
      final bindAddress = ref.read(lanSyncBindAddressProvider);
      final ServerSocket server;
      try {
        server = await engine.startLanP2pServer(
          bindAddress: bindAddress,
          port: requestedPort,
          snapshotBeforeReply: true,
          onIncomingSync: _handleIncomingLanSync,
        );
      } on SocketException catch (e) {
        throw UserFacingException(
          'Could not start LAN sync listener on port $requestedPort (${e.message}). '
          'Choose a different port or set 0 for an automatic port.',
        );
      }

      _lanServer = server;
      final addresses = await ref.read(lanAddressesResolverProvider)();
      final selectedHost = addresses.isNotEmpty ? addresses.first : '127.0.0.1';
      final nextStatus = LanSyncServerStatus(
        isRunning: true,
        boundPort: server.port,
        lanAddresses: List<String>.unmodifiable(addresses),
        selectedHost: selectedHost,
        pairingUri: engine.buildPairingUri(host: selectedHost, port: server.port, includeSecret: false),
        pairingUriWithSecret: engine.buildPairingUri(host: selectedHost, port: server.port, includeSecret: true),
        nativeAeadActive: engine.isNativeAeadAvailable,
      );
      if (ref.mounted) {
        state = state.copyWith(serverStatus: nextStatus, isBusy: false);
      }
      return nextStatus;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(isBusy: false);
      }
      if (e is UserFacingException) rethrow;
      throw UserFacingException('Could not start encrypted LAN P2P listener: $e');
    }
  }

  /// Stops the active encrypted LAN P2P TCP listener.
  Future<void> stopLanServer() async {
    if (ref.mounted) {
      state = state.copyWith(serverStatus: const LanSyncServerStatus());
    }
    await _closeServerQuietly();
  }

  /// Switches which detected local IPv4 address is embedded in the pairing URI.
  void setSelectedLanHost(String host) {
    final status = state.serverStatus;
    final engine = _activeEngine;
    if (!status.isRunning || status.boundPort == null || engine == null) return;
    final port = status.boundPort!;
    state = state.copyWith(
      serverStatus: status.copyWith(
        selectedHost: host,
        pairingUri: engine.buildPairingUri(host: host, port: port, includeSecret: false),
        pairingUriWithSecret: engine.buildPairingUri(host: host, port: port, includeSecret: true),
      ),
    );
  }

  /// Parses a `folio-sync://pair?...` URI from another LAN device, adopts its
  /// Sync Group Secret when included, saves the peer endpoint, and syncs immediately.
  Future<SyncRoundSummary> pairAndSyncWithUri(String rawUri) async {
    final parsed = CrdtSyncEngine.parsePairingUriWithSecret(rawUri);
    if (parsed == null) {
      throw const UserFacingException(
        'Invalid pairing URI. Paste a complete "folio-sync://pair?..." link copied from another FolioAgent device.',
      );
    }

    await ensureLoaded();
    if (state.config.localPeerId != null && parsed.peer.peerId == state.config.localPeerId) {
      throw const UserFacingException('Cannot pair this device with itself.');
    }

    state = state.copyWith(isBusy: true);
    try {
      final secureStorage = ref.read(secureStorageProvider);
      final previousSecret = (await secureStorage.readSecret(key: sharedSecretKey))?.trim();
      final incomingSecret = parsed.sharedSecret;
      final secretChanged = incomingSecret != null && incomingSecret != previousSecret;

      final engine = await _buildEngine(overrideSharedSecret: incomingSecret);
      if (parsed.peer.peerId == engine.localPeerId) {
        throw const UserFacingException('Cannot pair this device with itself.');
      }

      if (secretChanged) {
        await engine.snapshotLocalMetadata(forceReemit: true);
      } else {
        await engine.snapshotLocalMetadata();
      }

      final summary = await _runLanSyncWithFriendlyErrors(engine: engine, peer: parsed.peer, host: parsed.host, port: parsed.port);

      final updatedEndpoints = Map<String, String>.from(state.config.peerEndpoints)..[parsed.peer.peerId] = '${parsed.host}:${parsed.port}';
      await _persistConfig(state.config.copyWith(peerEndpoints: Map<String, String>.unmodifiable(updatedEndpoints)));

      if (ref.mounted) {
        state = state.copyWith(
          isBusy: false,
          lastSummary: summary,
          lastActivityLabel: 'Synced with ${parsed.peer.displayName} over LAN (${parsed.host}:${parsed.port})',
        );
      }
      if (secretChanged && state.serverStatus.isRunning) {
        await _restartServerWithUpdatedEngine();
      }
      return summary;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(isBusy: false);
      }
      if (e is UserFacingException) rethrow;
      throw UserFacingException('LAN pairing failed: $e');
    }
  }

  /// Syncs with an already-paired LAN peer using its saved (or overridden) `host:port`.
  Future<SyncRoundSummary> syncWithSavedPeer(SyncPeer peer, {String? hostOverride, int? portOverride}) async {
    await ensureLoaded();
    final endpoint = parseEndpoint(
      hostOverride != null && portOverride != null ? '$hostOverride:$portOverride' : state.config.peerEndpoints[peer.peerId],
    );
    if (endpoint == null) {
      throw UserFacingException('No LAN address saved for "${peer.displayName}". Paste a fresh pairing URI or enter its IP and port.');
    }

    state = state.copyWith(isBusy: true);
    try {
      final engine = await _buildEngine();
      await engine.snapshotLocalMetadata();
      final summary = await _runLanSyncWithFriendlyErrors(engine: engine, peer: peer, host: endpoint.host, port: endpoint.port);

      if (hostOverride != null && portOverride != null) {
        final updatedEndpoints = Map<String, String>.from(state.config.peerEndpoints)..[peer.peerId] = '${endpoint.host}:${endpoint.port}';
        await _persistConfig(state.config.copyWith(peerEndpoints: Map<String, String>.unmodifiable(updatedEndpoints)));
      }

      if (ref.mounted) {
        state = state.copyWith(
          isBusy: false,
          lastSummary: summary,
          lastActivityLabel: 'Synced with ${peer.displayName} over LAN (${endpoint.host}:${endpoint.port})',
        );
      }
      return summary;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(isBusy: false);
      }
      if (e is UserFacingException) rethrow;
      throw UserFacingException('Could not sync with ${peer.displayName}: $e');
    }
  }

  /// Removes a paired peer and its saved LAN endpoint.
  Future<void> removePeer(String peerId) async {
    await ref.read(syncRepositoryProvider).deletePeer(peerId);
    final updatedEndpoints = Map<String, String>.from(state.config.peerEndpoints)..remove(peerId);
    await _persistConfig(state.config.copyWith(peerEndpoints: Map<String, String>.unmodifiable(updatedEndpoints)));
  }

  /// Returns (creating if needed) the Sync Group Secret stored in OS-native `ISecureStorage`.
  Future<String> getOrCreateSharedSecret() async {
    final engine = await _buildEngine();
    return engine.sharedSigningSecret;
  }

  /// Updates the Sync Group Secret in OS-native `ISecureStorage` and re-signs local metadata.
  Future<void> setSharedSecret(String secret) async {
    final trimmed = secret.trim();
    if (trimmed.length < 16) {
      throw const UserFacingException('Sync Group Secret must be at least 16 characters long.');
    }
    state = state.copyWith(isBusy: true);
    try {
      final engine = await _buildEngine(overrideSharedSecret: trimmed);
      await engine.snapshotLocalMetadata(forceReemit: true);
      if (state.serverStatus.isRunning) {
        await _restartServerWithUpdatedEngine();
      }
      if (ref.mounted) {
        state = state.copyWith(isBusy: false, lastActivityLabel: 'Updated Sync Group Secret in OS keyring');
      }
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(isBusy: false);
      }
      if (e is UserFacingException) rethrow;
      throw UserFacingException('Could not update Sync Group Secret: $e');
    }
  }

  /// Opens the platform folder picker to choose a Shared Folder for Transport A (`.foliosync/`).
  Future<String?> pickSharedSyncFolder() async {
    final picked = await ref.read(folderPickerProvider).pickFolder(dialogTitle: 'Select shared sync folder (.foliosync)');
    if (picked == null) return null;
    if (picked.locator.kind == DocumentLocatorKind.androidSafTree) {
      throw const UserFacingException(
        'Android Storage Access Framework (content://) folders cannot host direct .foliosync files yet. '
        'Use Direct Encrypted LAN P2P sync between Android and Desktop instead.',
      );
    }
    final path = picked.locator.rawValue.trim();
    if (path.isEmpty) return null;
    await setSharedSyncFolderPath(path);
    return path;
  }

  /// Persists a direct filesystem path for Transport A (`.foliosync/` Shared Folder sync).
  Future<void> setSharedSyncFolderPath(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      await clearSharedSyncFolder();
      return;
    }
    await ensureLoaded();
    await _persistConfig(state.config.copyWith(sharedFolderPath: trimmed));
  }

  Future<void> clearSharedSyncFolder() async {
    await ensureLoaded();
    await _persistConfig(state.config.copyWith(clearSharedFolderPath: true));
  }

  /// Runs a **Transport A** CRDT sync round against the configured Shared Folder (`<path>/.foliosync/`).
  Future<SyncRoundSummary> syncWithSharedFolder({String? folderPathOverride}) async {
    await ensureLoaded();
    final path = (folderPathOverride ?? state.config.sharedFolderPath)?.trim() ?? '';
    if (path.isEmpty) {
      throw const UserFacingException('Choose a shared sync folder first (e.g., Syncthing, Nextcloud, or iCloud Drive).');
    }
    final dir = Directory(path);
    if (!await dir.exists()) {
      throw UserFacingException('Shared sync folder does not exist: $path');
    }

    state = state.copyWith(isBusy: true);
    try {
      final engine = await _buildEngine();
      final summary = await engine.syncWithSharedFolder(dir, snapshotBeforeSync: true);
      if (ref.mounted) {
        state = state.copyWith(isBusy: false, lastSummary: summary, lastActivityLabel: 'Synced with shared folder ($path)');
      }
      return summary;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(isBusy: false);
      }
      if (e is UserFacingException) rethrow;
      throw UserFacingException('Shared folder sync failed: $e');
    }
  }

  /// Renders [pairingUri] to a high-contrast QR code PNG and exports it via the OS saver.
  Future<String?> exportPairingQrPng({required String pairingUri}) async {
    final matrix = LanQrCodec.encode(pairingUri);
    final pngBytes = LanQrCodec.renderPngBytes(matrix, modulePixels: 10, quietZoneModules: 4);
    final tmpDir = await createAppTempDirectory('folio_lan_qr_');
    try {
      final tmpFile = File(p.join(tmpDir.path, 'folio_lan_pairing_qr.png'));
      await tmpFile.writeAsBytes(pngBytes, flush: true);
      return await ref.read(localFileExportSaverProvider)(
        sourceFile: tmpFile,
        suggestedName: 'folio-lan-pairing-qr.png',
        mimeType: 'image/png',
        extensions: const ['png'],
      );
    } finally {
      try {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  /// Opens the platform file/photo picker, decodes a QR code image offline via `zxing2`,
  /// and returns the validated `folio-sync://pair?...` URI (or `null` if cancelled).
  Future<String?> pickAndDecodeQrPairingUri() async {
    final picked = await ref
        .read(filePickerProvider)
        .pickFile(
          dialogTitle: 'Select LAN pairing QR image or photo',
          allowedTypes: const [
            FileTypeFilter(
              label: 'QR Images',
              extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp'],
              mimeTypes: ['image/png', 'image/jpeg', 'image/webp', 'image/bmp'],
            ),
          ],
        );
    if (picked == null) return null;
    final builder = BytesBuilder(copy: false);
    await for (final chunk in ref.read(fileSystemAdapterProvider).openReadStream(picked.locator)) {
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    final decoded = await LanQrCodec.decodeFromImageBytes(bytes);
    if (decoded == null || decoded.trim().isEmpty) {
      throw const UserFacingException(
        'No QR code was detected in that image. Try a sharper, unobstructed photo or screenshot of the FolioAgent QR code.',
      );
    }
    if (CrdtSyncEngine.parsePairingUriWithSecret(decoded) == null) {
      throw const UserFacingException('The scanned QR code is not a valid FolioAgent LAN pairing URI (folio-sync://pair?...).');
    }
    return decoded.trim();
  }

  /// Parses `"host:port"` (also supporting `[ipv6]:port`) into `(host, port)`.
  static ({String host, int port})? parseEndpoint(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final lastColon = trimmed.lastIndexOf(':');
    if (lastColon <= 0 || lastColon == trimmed.length - 1) return null;
    var host = trimmed.substring(0, lastColon).trim();
    if (host.startsWith('[') && host.endsWith(']') && host.length > 2) {
      host = host.substring(1, host.length - 1);
    }
    final port = int.tryParse(trimmed.substring(lastColon + 1).trim());
    if (host.isEmpty || port == null || port <= 0 || port > 65535) return null;
    return (host: host, port: port);
  }

  Future<SyncRoundSummary> _runLanSyncWithFriendlyErrors({
    required CrdtSyncEngine engine,
    required SyncPeer peer,
    required String host,
    required int port,
  }) async {
    try {
      return await engine.syncWithLanPeer(peer: peer, host: host, port: port, snapshotBeforeSync: false);
    } on SocketException catch (e) {
      throw UserFacingException(
        'Could not reach "${peer.displayName}" at $host:$port. '
        'Make sure both devices are on the same LAN, the listener is enabled on the remote device, '
        'and TCP port $port is allowed through the firewall. (${e.message})',
      );
    } on TimeoutException {
      throw UserFacingException(
        'Connection to "${peer.displayName}" ($host:$port) timed out. Verify both devices are on the same network.',
      );
    } on FormatException {
      throw UserFacingException(
        'Envelope authentication failed with "${peer.displayName}". '
        'Ensure both devices share the same Sync Group Secret or re-pair with a fresh pairing URI.',
      );
    } on StateError catch (e) {
      throw UserFacingException(e.message);
    }
  }

  void _handleIncomingLanSync(SyncRoundSummary summary) {
    if (!ref.mounted) return;
    state = state.copyWith(
      lastSummary: summary,
      lastActivityLabel: 'Received LAN sync (+${summary.appliedOps} applied, ${summary.pushedOps} sent)',
    );
  }

  Future<void> _restartServerWithUpdatedEngine() async {
    final currentPort = state.serverStatus.boundPort ?? state.config.effectiveLanPort;
    final currentHost = state.serverStatus.selectedHost;
    await _closeServerQuietly();
    final engine = await _buildEngine();
    final server = await engine.startLanP2pServer(
      bindAddress: ref.read(lanSyncBindAddressProvider),
      port: currentPort,
      snapshotBeforeReply: true,
      onIncomingSync: _handleIncomingLanSync,
    );
    _lanServer = server;
    final addresses = state.serverStatus.lanAddresses.isNotEmpty
        ? state.serverStatus.lanAddresses
        : await ref.read(lanAddressesResolverProvider)();
    final host = (currentHost != null && addresses.contains(currentHost))
        ? currentHost
        : (addresses.isNotEmpty ? addresses.first : '127.0.0.1');
    if (ref.mounted) {
      state = state.copyWith(
        serverStatus: LanSyncServerStatus(
          isRunning: true,
          boundPort: server.port,
          lanAddresses: addresses,
          selectedHost: host,
          pairingUri: engine.buildPairingUri(host: host, port: server.port, includeSecret: false),
          pairingUriWithSecret: engine.buildPairingUri(host: host, port: server.port, includeSecret: true),
          nativeAeadActive: engine.isNativeAeadAvailable,
        ),
      );
    }
  }

  Future<void> _closeServerQuietly() async {
    final existing = _lanServer;
    _lanServer = null;
    if (existing != null) {
      try {
        await existing.close();
      } catch (e) {
        Log.d('Ignoring LAN P2P server close error: $e');
      }
    }
  }
}

final peerSyncControllerProvider = NotifierProvider<PeerSyncController, PeerSyncState>(PeerSyncController.new);
