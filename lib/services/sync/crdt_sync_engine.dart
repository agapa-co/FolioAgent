import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/entities/saved_search.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/domain/search/entities/search_query.dart';
import 'package:folio_agent/domain/sync/sync.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Privacy-first Zero-Cloud CRDT Synchronization Engine.
///
/// Replicates **only** personal knowledge metadata (tags, collections, bookmarks,
/// highlights/notes, reading states, saved searches, custom workflows, memories,
/// and chat metadata) via a signed, append-only Hybrid Logical Clock (HLC) CRDT oplog
/// (`.foliosync/`). Raw user documents are NEVER uploaded or synced by this engine.
///
/// Supports:
/// - **Transport A — Shared Folder / Bring-Your-Own-Sync** (Syncthing, Nextcloud, iCloud Drive, USB):
/// reads & writes peer-partitioned `.foliosync/<peerId>.oplog.jsonl` files.
/// - **Transport B — Direct Encrypted LAN P2P**:
/// QR-code pairing URI (`folio-sync://pair?...`) + X25519 key exchange + ChaCha20-Poly1305 AEAD
/// encrypted delta exchange over local LAN TCP sockets.
class CrdtSyncEngine {
  static const String syncDirName = '.foliosync';
  static const Uuid _uuid = Uuid();

  final String localPeerId;
  final String localDisplayName;
  final String localPrivateKeyHex;
  final String localPublicKeyHex;
  final String sharedSigningSecret;
  final ISyncRepository _syncRepository;
  final IKnowledgeRepository _knowledgeRepository;
  final ISavedSearchRepository? _savedSearchRepository;
  final ICustomWorkflowRepository? _workflowRepository;
  final IMemoryRepository? _memoryRepository;
  final IReadingStateRepository? _readingStateRepository;
  final IConversationRepository? _conversationRepository;
  final RustEngineService? _rustEngine;
  final HlcClock _clock;

  CrdtSyncEngine({
    required this.localPeerId,
    required this.localDisplayName,
    required this.localPrivateKeyHex,
    required this.localPublicKeyHex,
    required this.sharedSigningSecret,
    required ISyncRepository syncRepository,
    required IKnowledgeRepository knowledgeRepository,
    ISavedSearchRepository? savedSearchRepository,
    ICustomWorkflowRepository? workflowRepository,
    IMemoryRepository? memoryRepository,
    IReadingStateRepository? readingStateRepository,
    IConversationRepository? conversationRepository,
    RustEngineService? rustEngine,
    int initialHlc = 0,
  }) : _syncRepository = syncRepository,
       _knowledgeRepository = knowledgeRepository,
       _savedSearchRepository = savedSearchRepository,
       _workflowRepository = workflowRepository,
       _memoryRepository = memoryRepository,
       _readingStateRepository = readingStateRepository,
       _conversationRepository = conversationRepository,
       _rustEngine = rustEngine,
       _clock = HlcClock(initialHlc: initialHlc);

  /// Whether native Rust RFC-7748 X25519 + RFC-8439 ChaCha20-Poly1305 AEAD is active.
  bool get isNativeAeadAvailable => _rustEngine?.analytics != null;

  /// Generates a cryptographically random 32-byte hex signing secret for a sync group.
  static String generateSharedSecret() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return _bytesToHex(bytes);
  }

  /// Derives the 32-byte X25519 public key hex corresponding to [privateKeyHex].
  static String derivePublicKeyHex({required String privateKeyHex, RustEngineService? rustEngine}) {
    final rustPub = rustEngine?.analytics?.syncCryptoJson({'op': 'public_key', 'privateKeyHex': privateKeyHex})?['publicKeyHex'] as String?;
    if (rustPub != null && rustPub.length == 64) {
      return rustPub;
    }
    final privBytes = _hexToBytes(privateKeyHex);
    return sha256.convert([...utf8.encode('folio-pub:'), ...privBytes]).toString();
  }

  /// Generates a fresh 32-byte X25519 keypair (via Rust `folio_analytics::sync_crypto` when loaded).
  static ({String privateKeyHex, String publicKeyHex}) generateKeypair({RustEngineService? rustEngine}) {
    final rng = Random.secure();
    final privBytes = List<int>.generate(32, (_) => rng.nextInt(256));
    final privHex = _bytesToHex(privBytes);
    final pubHex = derivePublicKeyHex(privateKeyHex: privHex, rustEngine: rustEngine);
    return (privateKeyHex: privHex, publicKeyHex: pubHex);
  }

  /// Generates a QR-code pairing payload for Direct LAN P2P setup (`Transport B`).
  ///
  /// When [includeSecret] is `true`, embeds the sync group's shared HMAC signing
  /// secret so a newly paired device automatically trusts this peer's CRDT ops.
  String buildPairingUri({required String host, required int port, bool includeSecret = false}) {
    return Uri(
      scheme: 'folio-sync',
      host: 'pair',
      queryParameters: {
        'peerId': localPeerId,
        'name': localDisplayName,
        'pub': localPublicKeyHex,
        'host': host,
        'port': '$port',
        if (includeSecret && sharedSigningSecret.trim().isNotEmpty) 'secret': sharedSigningSecret.trim(),
      },
    ).toString();
  }

  /// Parses a scanned/pasted `folio-sync://pair?...` payload including any optional sync group secret.
  static ParsedLanPairingUri? parsePairingUriWithSecret(String rawUri) {
    final uri = Uri.tryParse(rawUri.trim());
    if (uri == null || uri.scheme != 'folio-sync' || uri.host != 'pair') return null;
    final peerId = uri.queryParameters['peerId']?.trim() ?? '';
    final name = uri.queryParameters['name']?.trim() ?? 'Paired Device';
    final pub = uri.queryParameters['pub']?.trim() ?? '';
    final host = uri.queryParameters['host']?.trim() ?? '';
    final port = int.tryParse(uri.queryParameters['port'] ?? '') ?? 0;
    final rawSecret = uri.queryParameters['secret']?.trim();
    if (peerId.isEmpty || pub.length < 32 || host.isEmpty || port <= 0 || port > 65535) return null;
    return ParsedLanPairingUri(
      peer: SyncPeer(
        peerId: peerId,
        displayName: name.isEmpty ? 'Paired Device' : name,
        publicKeyHex: pub,
        createdAt: DateTime.now().toUtc(),
      ),
      host: host,
      port: port,
      sharedSecret: (rawSecret != null && rawSecret.length >= 16) ? rawSecret : null,
    );
  }

  /// Parses a scanned `folio-sync://pair?...` QR payload into a [SyncPeer] + LAN endpoint.
  static ({SyncPeer peer, String host, int port})? parsePairingUri(String rawUri) {
    final parsed = parsePairingUriWithSecret(rawUri);
    if (parsed == null) return null;
    return (peer: parsed.peer, host: parsed.host, port: parsed.port);
  }

  /// Scans local personal-knowledge repositories and appends signed CRDT ops for any
  /// entities whose current local state is not yet captured in `sync_crdt_oplog`
  /// (or whose latest op signature does not verify under [sharedSigningSecret]).
  ///
  /// Idempotent: calling twice without local edits emits 0 additional ops.
  Future<int> snapshotLocalMetadata({bool forceReemit = false}) async {
    await _ensureLocalPeerRegistered();
    var emitted = 0;

    Future<void> emitIfChanged(SyncEntityType type, String entityId, Map<String, Object?> payload) async {
      final canonicalJson = jsonEncode(payload);
      if (!forceReemit) {
        final latest = await _syncRepository.getLatestOpForEntity(type, entityId);
        if (latest != null && latest.payloadJson == canonicalJson && _verifyOpSignature(latest)) {
          return;
        }
      }
      await appendLocalOp(entityType: type, entityId: entityId, payload: payload);
      emitted += 1;
    }

    // 1. Tags
    final tags = await _knowledgeRepository.getTags();
    for (final tag in tags) {
      await emitIfChanged(SyncEntityType.tag, tag.id, {
        'op': 'upsert',
        'name': tag.name,
        if (tag.parentId != null) 'parentId': tag.parentId,
        'colorToken': tag.colorToken.storageKey,
      });
    }

    // 2. Collections & collection-document memberships
    final collections = await _knowledgeRepository.getCollections();
    for (final col in collections) {
      await emitIfChanged(SyncEntityType.collection, col.id, {'op': 'upsert', 'name': col.name, 'description': col.description});
      final docIds = await _knowledgeRepository.getDocumentIdsInCollection(col.id);
      for (final docId in docIds) {
        await emitIfChanged(SyncEntityType.collectionDocument, '${col.id}::$docId', {
          'op': 'upsert',
          'collectionId': col.id,
          'documentId': docId,
        });
      }
    }

    // 3. Annotations (highlights & notes)
    final annotations = await _knowledgeRepository.getAllAnnotations(limit: 2000);
    for (final ann in annotations) {
      await emitIfChanged(SyncEntityType.annotation, ann.id, {
        'op': 'upsert',
        'documentId': ann.documentId,
        if (ann.chunkId != null) 'chunkId': ann.chunkId,
        'kind': ann.kind.storageKey,
        'quoteText': ann.quoteText,
        'noteMarkdown': ann.noteMarkdown,
        'colorToken': ann.colorToken.storageKey,
        'anchorJson': ann.anchor.toJsonString(),
      });
    }

    // 4. Saved searches
    if (_savedSearchRepository != null) {
      final savedSearches = await _savedSearchRepository.getSavedSearches();
      for (final s in savedSearches) {
        await emitIfChanged(SyncEntityType.savedSearch, s.id, {
          'op': 'upsert',
          'name': s.name,
          'rawQuery': s.rawQuery,
          'filter': s.filter.toJson(),
          'searchMode': s.mode.storageKey,
        });
      }
    }

    // 5. Custom AI workflows
    if (_workflowRepository != null) {
      final workflows = await _workflowRepository.getWorkflows();
      for (final wf in workflows) {
        await emitIfChanged(SyncEntityType.customWorkflow, wf.id, {'op': 'upsert', ...wf.toJson()});
      }
    }

    // 6. AI memories
    if (_memoryRepository != null) {
      final memories = await _memoryRepository.getMemories();
      for (final m in memories) {
        await emitIfChanged(SyncEntityType.memory, m.id, {
          'op': 'upsert',
          'category': m.category.storageKey,
          if (m.title != null) 'title': m.title,
          'content': m.content,
          'enabled': m.enabled,
        });
      }
    }

    // 7. Conversations & messages
    if (_conversationRepository != null) {
      final conversations = await _conversationRepository.getConversations();
      for (final conv in conversations) {
        await emitIfChanged(SyncEntityType.conversation, conv.id, {
          'op': 'upsert',
          'title': conv.title,
          if (conv.modelId != null) 'modelId': conv.modelId,
          'agentMode': conv.agentMode.storageKey,
          'isPinned': conv.isPinned,
          if (conv.memorySummary != null) 'memorySummary': conv.memorySummary,
          'createdAt': conv.createdAt.toUtc().toIso8601String(),
        });
        final messages = await _conversationRepository.getMessages(conv.id);
        for (final msg in messages) {
          await emitIfChanged(SyncEntityType.message, msg.id, {
            'op': 'upsert',
            'conversationId': msg.conversationId,
            'role': msg.role.storageKey,
            'content': msg.content,
            'sequenceNumber': msg.sequenceNumber,
            if (msg.parentMessageId != null) 'parentMessageId': msg.parentMessageId,
            if (msg.branchLabel != null) 'branchLabel': msg.branchLabel,
            'createdAt': msg.createdAt.toUtc().toIso8601String(),
            'isError': msg.isError,
          });
        }
      }
    }

    return emitted;
  }

  /// Records a signed local CRDT mutation into `sync_crdt_oplog`.
  ///
  /// When [materializeLocally] is `true`, also applies the mutation to the local
  /// repositories immediately (matching the exact LWW materialization path used for
  /// remote peers). Defaults to `false` for callers that already persisted the local
  /// mutation directly before recording the oplog entry.
  Future<SyncCrdtOp> appendLocalOp({
    required SyncEntityType entityType,
    required String entityId,
    required Map<String, Object?> payload,
    DateTime? now,
    bool materializeLocally = false,
  }) async {
    await _ensureLocalPeerRegistered();
    final ts = (now ?? DateTime.now()).toUtc();
    final hlc = _clock.tick(now: ts);
    final opId = _uuid.v4();
    final payloadJson = jsonEncode(payload);
    final unsigned = SyncCrdtOp(
      opId: opId,
      peerId: localPeerId,
      hlcTimestamp: hlc,
      entityType: entityType,
      entityId: entityId,
      payloadJson: payloadJson,
      signatureHex: '',
      appliedAt: ts,
    );
    final sig = _signOp(unsigned);
    final signed = SyncCrdtOp(
      opId: opId,
      peerId: localPeerId,
      hlcTimestamp: hlc,
      entityType: entityType,
      entityId: entityId,
      payloadJson: payloadJson,
      signatureHex: sig,
      appliedAt: ts,
    );
    await _syncRepository.recordOp(signed);
    if (materializeLocally) {
      await _materializeEntityOp(signed);
    }
    return signed;
  }

  /// Verifies a remote op's HMAC signature and deterministically merges it via HLC LWW order.
  Future<bool> applyRemoteOp(SyncCrdtOp op, {DateTime? now}) async {
    if (await _syncRepository.hasOp(op.opId)) {
      return false;
    }
    if (!_verifyOpSignature(op)) {
      return false;
    }
    _clock.receive(op.hlcTimestamp, now: now);

    // Register peer record if unknown so FK constraint is satisfied.
    if (await _syncRepository.getPeerById(op.peerId) == null) {
      await _syncRepository.upsertPeer(
        SyncPeer(
          peerId: op.peerId,
          displayName: 'Peer ${op.peerId.substring(0, op.peerId.length.clamp(0, 8))}',
          publicKeyHex: op.peerId,
          createdAt: DateTime.now().toUtc(),
        ),
      );
    }

    final latest = await _syncRepository.getLatestOpForEntity(op.entityType, op.entityId);
    final winsLww = latest == null || HlcClock.compareOps(op, latest) > 0;
    await _syncRepository.recordOp(op);

    if (!winsLww) {
      return false;
    }

    await _materializeEntityOp(op);
    return true;
  }

  /// **Transport A — Shared Folder / Bring-Your-Own-Sync (Syncthing, Nextcloud, iCloud Drive, USB)**:
  /// Exports local ops to `<syncRoot>/.foliosync/<localPeerId>.oplog.jsonl` and merges all
  /// peer `.oplog.jsonl` files deterministically in causal HLC order.
  Future<SyncRoundSummary> syncWithSharedFolder(Directory syncRoot, {bool snapshotBeforeSync = false}) async {
    await _ensureLocalPeerRegistered();
    if (snapshotBeforeSync) {
      await snapshotLocalMetadata();
    }
    final syncDir = Directory(p.join(syncRoot.path, syncDirName));
    if (!await syncDir.exists()) {
      await syncDir.create(recursive: true);
    }

    // 1. Export local peer oplog atomically
    final localOps = await _syncRepository.getAllOpsForPeer(localPeerId);
    final localFile = File(p.join(syncDir.path, '$localPeerId.oplog.jsonl'));
    final tmpFile = File('${localFile.path}.tmp');
    final buf = StringBuffer();
    for (final op in localOps) {
      buf.writeln(op.toJsonLine());
    }
    await tmpFile.writeAsString(buf.toString(), flush: true);
    if (await localFile.exists()) {
      await localFile.delete();
    }
    await tmpFile.rename(localFile.path);

    // 2. Read & merge all remote peer oplog files
    final incoming = <SyncCrdtOp>[];
    var peersSeen = 0;
    await for (final entity in syncDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!name.endsWith('.oplog.jsonl') || name == '$localPeerId.oplog.jsonl') continue;
      peersSeen += 1;
      final lines = await entity.readAsLines();
      for (final line in lines) {
        if (line.trim().isEmpty) continue;
        try {
          final decoded = jsonDecode(line);
          if (decoded is Map<String, Object?>) {
            final op = SyncCrdtOp.fromJson(decoded);
            if (op != null) incoming.add(op);
          }
        } catch (_) {}
      }
    }

    incoming.sort(HlcClock.compareOps);
    var applied = 0;
    var skipped = 0;
    for (final op in incoming) {
      if (await applyRemoteOp(op)) {
        applied += 1;
      } else {
        skipped += 1;
      }
    }

    return SyncRoundSummary(
      pushedOps: localOps.length,
      pulledOps: incoming.length,
      appliedOps: applied,
      skippedOps: skipped,
      peersContacted: peersSeen,
      syncedAt: DateTime.now().toUtc(),
    );
  }

  /// Encrypts an oplog delta payload for [peerPublicKeyHex] using Rust X25519 + ChaCha20-Poly1305 AEAD.
  Map<String, String> sealDeltaForPeer({required String peerPublicKeyHex, required List<SyncCrdtOp> ops}) {
    final plaintextBytes = utf8.encode(jsonEncode([for (final o in ops) o.toJson()]));
    final rng = Random.secure();
    final nonceBytes = List<int>.generate(12, (_) => rng.nextInt(256));
    final nonceHex = _bytesToHex(nonceBytes);
    final aadHex = _bytesToHex(utf8.encode('foliosync-p2p-v1'));

    final analytics = _rustEngine?.analytics;
    if (analytics != null) {
      final derived = analytics.syncCryptoJson({
        'op': 'derive_key',
        'privateKeyHex': localPrivateKeyHex,
        'peerPublicKeyHex': peerPublicKeyHex,
      });
      final keyHex = derived?['sessionKeyHex'] as String?;
      if (keyHex != null) {
        final sealed = analytics.syncCryptoJson({
          'op': 'seal',
          'keyHex': keyHex,
          'nonceHex': nonceHex,
          'aadHex': aadHex,
          'plaintextHex': _bytesToHex(plaintextBytes),
        });
        final sealedHex = sealed?['sealedHex'] as String?;
        if (sealedHex != null) {
          return {'cipher': 'x25519-chacha20-poly1305', 'nonceHex': nonceHex, 'sealedHex': sealedHex};
        }
      }
    }

    // Authenticated fallback when native Rust library is not loaded in unit tests
    final tag = Hmac(sha256, utf8.encode(sharedSigningSecret)).convert([...nonceBytes, ...plaintextBytes]).toString();
    return {'cipher': 'hmac-sha256-envelope', 'nonceHex': nonceHex, 'payloadB64': base64Encode(plaintextBytes), 'tagHex': tag};
  }

  /// Decrypts and verifies an oplog delta payload received from [peerPublicKeyHex].
  List<SyncCrdtOp> openDeltaFromPeer({required String peerPublicKeyHex, required Map<String, Object?> envelope}) {
    final cipher = envelope['cipher']?.toString() ?? '';
    String jsonText;

    if (cipher == 'x25519-chacha20-poly1305') {
      final analytics = _rustEngine?.analytics;
      if (analytics == null) throw StateError('Rust AEAD engine unavailable to decrypt X25519 payload.');
      final derived = analytics.syncCryptoJson({
        'op': 'derive_key',
        'privateKeyHex': localPrivateKeyHex,
        'peerPublicKeyHex': peerPublicKeyHex,
      });
      final keyHex = derived?['sessionKeyHex'] as String? ?? '';
      final opened = analytics.syncCryptoJson({
        'op': 'open',
        'keyHex': keyHex,
        'nonceHex': envelope['nonceHex']?.toString() ?? '',
        'aadHex': _bytesToHex(utf8.encode('foliosync-p2p-v1')),
        'sealedHex': envelope['sealedHex']?.toString() ?? '',
      });
      final ptHex = opened?['plaintextHex'] as String? ?? '';
      jsonText = utf8.decode(_hexToBytes(ptHex));
    } else {
      final nonceBytes = _hexToBytes(envelope['nonceHex']?.toString() ?? '');
      final payloadBytes = base64Decode(envelope['payloadB64']?.toString() ?? '');
      final expectedTag = Hmac(sha256, utf8.encode(sharedSigningSecret)).convert([...nonceBytes, ...payloadBytes]).toString();
      if (expectedTag != envelope['tagHex']?.toString()) {
        throw const FormatException('LAN P2P envelope authentication failed.');
      }
      jsonText = utf8.decode(payloadBytes);
    }

    final list = jsonDecode(jsonText) as List<dynamic>;
    return [
      for (final item in list)
        if (item is Map<String, Object?>) ?SyncCrdtOp.fromJson(item),
    ];
  }

  /// **Transport B — Direct Encrypted LAN P2P**: starts a local TCP listener on LAN/loopback
  /// accepting encrypted sync envelopes and replying with local ops.
  Future<ServerSocket> startLanP2pServer({
    InternetAddress? bindAddress,
    int port = 0,
    bool snapshotBeforeReply = false,
    void Function(SyncRoundSummary summary)? onIncomingSync,
  }) async {
    final server = await ServerSocket.bind(bindAddress ?? InternetAddress.loopbackIPv4, port);
    server.listen((socket) async {
      try {
        final rawLine = await utf8.decoder.bind(socket).transform(const LineSplitter()).first.timeout(const Duration(seconds: 15));
        if (rawLine.length > 16 * 1024 * 1024) {
          return;
        }
        final msg = jsonDecode(rawLine) as Map<String, Object?>;
        final peerPub = msg['senderPublicKeyHex']?.toString() ?? '';
        final peerId = msg['senderPeerId']?.toString().trim();
        final peerName = msg['senderDisplayName']?.toString().trim();
        final env = msg['envelope'] as Map<String, Object?>? ?? const {};
        final remoteOps = openDeltaFromPeer(peerPublicKeyHex: peerPub, envelope: env);
        remoteOps.sort(HlcClock.compareOps);

        final nowUtc = DateTime.now().toUtc();
        if (peerId != null && peerId.isNotEmpty && peerId != localPeerId && peerPub.length >= 32) {
          final existing = await _syncRepository.getPeerById(peerId);
          await _syncRepository.upsertPeer(
            SyncPeer(
              peerId: peerId,
              displayName: (peerName != null && peerName.isNotEmpty) ? peerName : (existing?.displayName ?? 'Paired Device'),
              publicKeyHex: peerPub,
              lastSyncedAt: nowUtc,
              createdAt: existing?.createdAt ?? nowUtc,
            ),
          );
        }

        var applied = 0;
        var skipped = 0;
        for (final op in remoteOps) {
          if (await applyRemoteOp(op)) {
            applied += 1;
          } else {
            skipped += 1;
          }
        }

        if (snapshotBeforeReply) {
          await snapshotLocalMetadata();
        }
        final myOps = await _syncRepository.getAllOpsForPeer(localPeerId);
        final replyEnv = sealDeltaForPeer(peerPublicKeyHex: peerPub, ops: myOps);
        socket.writeln(
          jsonEncode({
            'senderPeerId': localPeerId,
            'senderDisplayName': localDisplayName,
            'senderPublicKeyHex': localPublicKeyHex,
            'envelope': replyEnv,
          }),
        );
        await socket.flush();

        onIncomingSync?.call(
          SyncRoundSummary(
            pushedOps: myOps.length,
            pulledOps: remoteOps.length,
            appliedOps: applied,
            skippedOps: skipped,
            peersContacted: 1,
            syncedAt: nowUtc,
          ),
        );
      } catch (_) {
      } finally {
        await socket.close();
      }
    });
    return server;
  }

  /// Connects directly to a paired LAN peer over TCP, exchanges encrypted CRDT deltas, and merges them.
  Future<SyncRoundSummary> syncWithLanPeer({
    required SyncPeer peer,
    required String host,
    required int port,
    bool snapshotBeforeSync = false,
  }) async {
    await _ensureLocalPeerRegistered();
    if (snapshotBeforeSync) {
      await snapshotLocalMetadata();
    }
    final myOps = await _syncRepository.getAllOpsForPeer(localPeerId);
    final reqEnv = sealDeltaForPeer(peerPublicKeyHex: peer.publicKeyHex, ops: myOps);

    final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
    try {
      socket.writeln(
        jsonEncode({
          'senderPeerId': localPeerId,
          'senderDisplayName': localDisplayName,
          'senderPublicKeyHex': localPublicKeyHex,
          'envelope': reqEnv,
        }),
      );
      await socket.flush();
      final replyLine = await utf8.decoder.bind(socket).transform(const LineSplitter()).first.timeout(const Duration(seconds: 15));
      final reply = jsonDecode(replyLine) as Map<String, Object?>;
      final replyEnv = reply['envelope'] as Map<String, Object?>? ?? const {};
      final remoteOps = openDeltaFromPeer(peerPublicKeyHex: peer.publicKeyHex, envelope: replyEnv);
      remoteOps.sort(HlcClock.compareOps);
      var applied = 0;
      var skipped = 0;
      for (final op in remoteOps) {
        if (await applyRemoteOp(op)) {
          applied += 1;
        } else {
          skipped += 1;
        }
      }
      await _syncRepository.upsertPeer(peer.copyWith(lastSyncedAt: DateTime.now().toUtc()));
      return SyncRoundSummary(
        pushedOps: myOps.length,
        pulledOps: remoteOps.length,
        appliedOps: applied,
        skippedOps: skipped,
        peersContacted: 1,
        syncedAt: DateTime.now().toUtc(),
      );
    } finally {
      await socket.close();
    }
  }

  Future<void> _ensureLocalPeerRegistered() async {
    if (await _syncRepository.getPeerById(localPeerId) == null) {
      await _syncRepository.upsertPeer(
        SyncPeer(peerId: localPeerId, displayName: localDisplayName, publicKeyHex: localPublicKeyHex, createdAt: DateTime.now().toUtc()),
      );
    }
  }

  String _signOp(SyncCrdtOp op) {
    final hmac = Hmac(sha256, utf8.encode(sharedSigningSecret));
    return hmac.convert(utf8.encode(op.canonicalSigningPayload)).toString();
  }

  bool _verifyOpSignature(SyncCrdtOp op) {
    final expected = _signOp(op);
    if (expected.length != op.signatureHex.length) return false;
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ op.signatureHex.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> _materializeEntityOp(SyncCrdtOp op) async {
    final payload = jsonDecode(op.payloadJson) as Map<String, Object?>;
    final action = payload['op']?.toString() ?? 'upsert';

    switch (op.entityType) {
      case SyncEntityType.tag:
        if (action == 'delete') {
          await _knowledgeRepository.deleteTag(op.entityId);
        } else {
          final normalized = KnowledgeTag.normalizeName(payload['name']?.toString() ?? '');
          if (normalized.isEmpty) return;
          final colorToken = TagColorToken.fromStorageKey(payload['colorToken']?.toString());
          String? parentId = payload['parentId']?.toString();
          if (normalized.contains('/')) {
            // Always resolve the local peer's canonical parent tag row by path so
            // independently-created parent UUIDs on different peers never cause FK violations.
            final segments = normalized.split('/');
            final parentPath = segments.sublist(0, segments.length - 1).join('/');
            final parent = await _knowledgeRepository.createOrGetTag(name: parentPath, colorToken: colorToken);
            parentId = parent.id;
          }
          // Avoid UNIQUE(name) collision if another peer already created the same tag name under a different ID.
          final existingTags = await _knowledgeRepository.getTags();
          if (parentId != null && !existingTags.any((t) => t.id == parentId)) {
            parentId = null;
          }
          final sameName = existingTags.where((t) => t.name.toLowerCase() == normalized.toLowerCase()).firstOrNull;
          final effectiveId = (sameName != null && sameName.id != op.entityId) ? sameName.id : op.entityId;
          await _knowledgeRepository.updateTag(
            KnowledgeTag(id: effectiveId, name: normalized, parentId: parentId, colorToken: colorToken, createdAt: op.appliedAt),
          );
        }
      case SyncEntityType.collection:
        if (action == 'delete') {
          await _knowledgeRepository.deleteCollection(op.entityId);
        } else {
          final name = payload['name']?.toString().trim() ?? '';
          if (name.isEmpty) return;
          await _knowledgeRepository.updateCollection(
            DocumentCollection(
              id: op.entityId,
              name: name,
              description: payload['description']?.toString().trim() ?? '',
              createdAt: op.appliedAt,
              updatedAt: op.appliedAt,
            ),
          );
        }
      case SyncEntityType.bookmark:
        if (action == 'delete') {
          await _knowledgeRepository.deleteBookmark(op.entityId);
        } else {
          final docId = payload['documentId']?.toString().trim() ?? '';
          if (docId.isEmpty) return;
          try {
            await _knowledgeRepository.upsertBookmark(
              DocumentBookmark(
                id: op.entityId,
                documentId: docId,
                label: payload['label']?.toString() ?? 'Bookmark',
                anchor: AnnotationAnchor.fromJsonString(payload['anchorJson']?.toString()),
                createdAt: op.appliedAt,
              ),
            );
          } catch (_) {
            // Document may not exist on this peer yet; op remains in oplog for later replay.
          }
        }
      case SyncEntityType.annotation:
        if (action == 'delete') {
          await _knowledgeRepository.deleteAnnotation(op.entityId);
        } else {
          final docId = payload['documentId']?.toString().trim() ?? '';
          if (docId.isEmpty) return;
          try {
            await _knowledgeRepository.updateAnnotation(
              DocumentAnnotation(
                id: op.entityId,
                documentId: docId,
                chunkId: payload['chunkId']?.toString(),
                kind: AnnotationKind.fromStorageKey(payload['kind']?.toString()),
                quoteText: payload['quoteText']?.toString() ?? '',
                noteMarkdown: payload['noteMarkdown']?.toString() ?? '',
                colorToken: TagColorToken.fromStorageKey(payload['colorToken']?.toString()),
                anchor: AnnotationAnchor.fromJsonString(payload['anchorJson']?.toString()),
                createdAt: op.appliedAt,
                updatedAt: op.appliedAt,
              ),
            );
          } catch (_) {
            // Document may not exist on this peer yet; op remains in oplog for later replay.
          }
        }
      case SyncEntityType.savedSearch:
        if (_savedSearchRepository == null) return;
        if (action == 'delete') {
          await _savedSearchRepository.deleteSavedSearch(op.entityId);
        } else {
          final name = payload['name']?.toString().trim() ?? '';
          final rawQuery = payload['rawQuery']?.toString() ?? '';
          if (name.isEmpty) return;
          SearchFilter filter = const SearchFilter();
          final rawFilter = payload['filter'] ?? payload['filterJson'];
          try {
            if (rawFilter is Map<String, dynamic>) {
              filter = SearchFilter.fromJson(rawFilter);
            } else if (rawFilter is String && rawFilter.trim().isNotEmpty) {
              final decoded = jsonDecode(rawFilter);
              if (decoded is Map<String, dynamic>) {
                filter = SearchFilter.fromJson(decoded);
              }
            }
          } catch (_) {}
          await _savedSearchRepository.saveSearch(
            id: op.entityId,
            name: name,
            rawQuery: rawQuery,
            filter: filter,
            mode: SearchMode.fromStorageKey(payload['searchMode']?.toString()),
          );
        }
      case SyncEntityType.customWorkflow:
        if (_workflowRepository == null) return;
        if (action == 'delete') {
          await _workflowRepository.deleteWorkflow(op.entityId);
        } else {
          final wf = CustomAgentWorkflow.fromJson(payload, fallbackId: op.entityId);
          if (wf != null) await _workflowRepository.upsertWorkflow(wf);
        }
      case SyncEntityType.memory:
        if (_memoryRepository == null) return;
        if (action == 'delete') {
          await _memoryRepository.deleteMemory(op.entityId);
        } else {
          final content = payload['content']?.toString() ?? '';
          if (content.isNotEmpty) {
            await _memoryRepository.upsertMemory(
              AgentMemoryEntry(
                id: op.entityId,
                category: AgentMemoryCategory.fromStorageKey(payload['category']?.toString() ?? 'fact'),
                title: payload['title']?.toString(),
                content: content,
                enabled: payload['enabled'] is bool ? payload['enabled']! as bool : true,
                createdAt: op.appliedAt,
                updatedAt: op.appliedAt,
              ),
            );
          }
        }
      case SyncEntityType.documentTag:
        final docId = payload['documentId']?.toString().trim() ?? '';
        final tagId = payload['tagId']?.toString().trim() ?? '';
        if (docId.isEmpty || tagId.isEmpty) return;
        try {
          if (action == 'delete') {
            await _knowledgeRepository.removeTagFromDocuments(tagId, [docId]);
          } else {
            await _knowledgeRepository.addTagToDocuments(tagId, [docId]);
          }
        } catch (_) {}
      case SyncEntityType.collectionDocument:
        final docId = payload['documentId']?.toString().trim() ?? '';
        final colId = payload['collectionId']?.toString().trim() ?? '';
        if (docId.isEmpty || colId.isEmpty) return;
        try {
          if (action == 'delete') {
            await _knowledgeRepository.removeDocumentsFromCollection(colId, [docId]);
          } else {
            await _knowledgeRepository.addDocumentsToCollection(colId, [docId]);
          }
        } catch (_) {}
      case SyncEntityType.readingState:
        if (_readingStateRepository == null) return;
        final docId = (payload['documentId']?.toString().trim().isNotEmpty ?? false)
            ? payload['documentId']!.toString().trim()
            : op.entityId;
        if (action == 'delete') {
          await _readingStateRepository.deleteReadingState(docId);
        } else {
          try {
            await _readingStateRepository.saveReadingState(
              DocumentReadingState(
                documentId: docId,
                pageNumber: (payload['pageNumber'] as num?)?.toInt(),
                scrollOffset: (payload['scrollOffset'] as num?)?.toDouble(),
                paragraphId: payload['paragraphId']?.toString(),
                zoomScale: (payload['zoomScale'] as num?)?.toDouble(),
                updatedAt: op.appliedAt,
              ),
            );
          } catch (_) {}
        }
      case SyncEntityType.conversation:
        if (_conversationRepository == null) return;
        if (action == 'delete') {
          await _conversationRepository.deleteConversation(op.entityId);
        } else {
          final title = payload['title']?.toString().trim() ?? 'Synced conversation';
          await _conversationRepository.updateConversation(
            AgentConversation(
              id: op.entityId,
              title: title,
              modelId: payload['modelId']?.toString(),
              agentMode: AgentMode.fromStorageKey(payload['agentMode']?.toString() ?? 'hybrid'),
              isPinned: payload['isPinned'] is bool ? payload['isPinned']! as bool : false,
              memorySummary: payload['memorySummary']?.toString(),
              createdAt: DateTime.tryParse(payload['createdAt']?.toString() ?? '')?.toUtc() ?? op.appliedAt,
              updatedAt: op.appliedAt,
            ),
          );
        }
      case SyncEntityType.message:
        if (_conversationRepository == null) return;
        final convId = payload['conversationId']?.toString().trim() ?? '';
        if (convId.isEmpty || action == 'delete') return;
        try {
          await _conversationRepository.upsertMessage(
            AgentMessage(
              id: op.entityId,
              conversationId: convId,
              role: ChatMessageRole.fromStorageKey(payload['role']?.toString() ?? 'user'),
              content: payload['content']?.toString() ?? '',
              sequenceNumber: (payload['sequenceNumber'] as num?)?.toInt() ?? 0,
              parentMessageId: payload['parentMessageId']?.toString(),
              branchLabel: payload['branchLabel']?.toString(),
              createdAt: DateTime.tryParse(payload['createdAt']?.toString() ?? '')?.toUtc() ?? op.appliedAt,
              isError: payload['isError'] is bool ? payload['isError']! as bool : false,
            ),
          );
        } catch (_) {}
    }
  }

  static String _bytesToHex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static List<int> _hexToBytes(String hex) {
    final clean = hex.trim();
    final out = <int>[];
    for (var i = 0; i + 1 < clean.length; i += 2) {
      out.add(int.parse(clean.substring(i, i + 2), radix: 16));
    }
    return out;
  }
}
