import 'dart:convert';

/// Entity families replicated via the conflict-free `.foliosync/` CRDT oplog.
///
/// Raw user documents are NEVER replicated by the CRDT oplog.
enum SyncEntityType {
  tag,
  documentTag,
  collection,
  collectionDocument,
  bookmark,
  annotation,
  readingState,
  savedSearch,
  customWorkflow,
  memory,
  conversation,
  message;

  String get storageKey => name;

  static SyncEntityType? fromStorageKey(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return null;
  }
}

/// Trusted device paired for zero-cloud CRDT synchronization.
class SyncPeer {
  final String peerId;
  final String displayName;
  final String publicKeyHex;
  final DateTime? lastSyncedAt;
  final DateTime createdAt;

  const SyncPeer({required this.peerId, required this.displayName, required this.publicKeyHex, this.lastSyncedAt, required this.createdAt});

  SyncPeer copyWith({String? peerId, String? displayName, String? publicKeyHex, DateTime? lastSyncedAt, DateTime? createdAt}) {
    return SyncPeer(
      peerId: peerId ?? this.peerId,
      displayName: displayName ?? this.displayName,
      publicKeyHex: publicKeyHex ?? this.publicKeyHex,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

/// Signed append-only CRDT operation entry (`sync_crdt_oplog`).
class SyncCrdtOp {
  final String opId;
  final String peerId;

  /// Packed 64-bit Hybrid Logical Clock timestamp `(physicalMs << 16) | logicalCounter`.
  final int hlcTimestamp;
  final SyncEntityType entityType;
  final String entityId;

  /// JSON payload including `'op': 'upsert'|'delete'` and entity fields.
  final String payloadJson;

  /// Authenticated MAC/signature over canonical op fields.
  final String signatureHex;
  final DateTime appliedAt;

  const SyncCrdtOp({
    required this.opId,
    required this.peerId,
    required this.hlcTimestamp,
    required this.entityType,
    required this.entityId,
    required this.payloadJson,
    required this.signatureHex,
    required this.appliedAt,
  });

  /// Canonical deterministic string signed and verified across peers.
  String get canonicalSigningPayload => '$opId|$peerId|$hlcTimestamp|${entityType.storageKey}|$entityId|$payloadJson';

  Map<String, Object?> toJson() => {
    'opId': opId,
    'peerId': peerId,
    'hlcTimestamp': hlcTimestamp,
    'entityType': entityType.storageKey,
    'entityId': entityId,
    'payloadJson': payloadJson,
    'signatureHex': signatureHex,
  };

  String toJsonLine() => jsonEncode(toJson());

  static SyncCrdtOp? fromJson(Map<String, Object?> raw, {DateTime? appliedAt}) {
    final opId = raw['opId']?.toString() ?? '';
    final peerId = raw['peerId']?.toString() ?? '';
    final hlc = (raw['hlcTimestamp'] as num?)?.toInt();
    final entityType = SyncEntityType.fromStorageKey(raw['entityType']?.toString());
    final entityId = raw['entityId']?.toString() ?? '';
    final payloadJson = raw['payloadJson']?.toString() ?? '';
    final sig = raw['signatureHex']?.toString() ?? '';
    if (opId.isEmpty || peerId.isEmpty || hlc == null || entityType == null || entityId.isEmpty) {
      return null;
    }
    return SyncCrdtOp(
      opId: opId,
      peerId: peerId,
      hlcTimestamp: hlc,
      entityType: entityType,
      entityId: entityId,
      payloadJson: payloadJson,
      signatureHex: sig,
      appliedAt: (appliedAt ?? DateTime.now()).toUtc(),
    );
  }
}

/// Deterministic Hybrid Logical Clock ensuring total causal order across offline peers.
///
/// Packs 48-bit UTC physical milliseconds in the upper bits and a 16-bit logical counter
/// in the lower bits: `(physicalMs << 16) | counter`.
class HlcClock {
  static const int _counterMask = 0xFFFF;
  int _lastPhysicalMs = 0;
  int _counter = 0;

  HlcClock({int initialHlc = 0}) {
    if (initialHlc > 0) {
      _lastPhysicalMs = initialHlc >> 16;
      _counter = initialHlc & _counterMask;
    }
  }

  /// Generates the next strictly monotonic HLC timestamp for a local mutation.
  int tick({DateTime? now}) {
    final physicalMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    if (physicalMs > _lastPhysicalMs) {
      _lastPhysicalMs = physicalMs;
      _counter = 0;
    } else {
      _counter = (_counter + 1) & _counterMask;
      if (_counter == 0) {
        _lastPhysicalMs += 1;
      }
    }
    return (_lastPhysicalMs << 16) | _counter;
  }

  /// Merges a received remote HLC timestamp into the local clock.
  int receive(int remoteHlc, {DateTime? now}) {
    final physicalMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final remotePhysical = remoteHlc >> 16;
    final remoteCounter = remoteHlc & _counterMask;

    if (physicalMs > _lastPhysicalMs && physicalMs > remotePhysical) {
      _lastPhysicalMs = physicalMs;
      _counter = 0;
    } else if (_lastPhysicalMs == remotePhysical) {
      _counter = ((_counter > remoteCounter ? _counter : remoteCounter) + 1) & _counterMask;
    } else if (remotePhysical > _lastPhysicalMs) {
      _lastPhysicalMs = remotePhysical;
      _counter = (remoteCounter + 1) & _counterMask;
    } else {
      _counter = (_counter + 1) & _counterMask;
    }
    return (_lastPhysicalMs << 16) | _counter;
  }

  /// Deterministic LWW comparator: higher HLC wins; ties break lexicographically on `peerId` then `opId`.
  static int compareOps(SyncCrdtOp a, SyncCrdtOp b) {
    final hlcCmp = a.hlcTimestamp.compareTo(b.hlcTimestamp);
    if (hlcCmp != 0) return hlcCmp;
    final peerCmp = a.peerId.compareTo(b.peerId);
    if (peerCmp != 0) return peerCmp;
    return a.opId.compareTo(b.opId);
  }
}

/// Summary returned after a Shared-Folder or LAN P2P sync round.
class SyncRoundSummary {
  final int pushedOps;
  final int pulledOps;
  final int appliedOps;
  final int skippedOps;
  final int peersContacted;
  final DateTime syncedAt;

  const SyncRoundSummary({
    this.pushedOps = 0,
    this.pulledOps = 0,
    this.appliedOps = 0,
    this.skippedOps = 0,
    this.peersContacted = 0,
    required this.syncedAt,
  });
}

/// Parsed `folio-sync://pair?...` payload for Direct Encrypted LAN P2P pairing.
class ParsedLanPairingUri {
  final SyncPeer peer;
  final String host;
  final int port;
  final String? sharedSecret;

  const ParsedLanPairingUri({required this.peer, required this.host, required this.port, this.sharedSecret});
}

/// Persisted user configuration for zero-cloud CRDT sync (LAN P2P & Shared Folder).
///
/// Secrets (X25519 private key and HMAC signing secret) are NEVER stored here;
/// they live exclusively in OS-native encrypted storage (`ISecureStorage`).
class PeerSyncConfig {
  static const int defaultLanPort = 48421;

  final String? localPeerId;
  final String displayName;
  final int lanPort;
  final String? sharedFolderPath;
  final Map<String, String> peerEndpoints;

  const PeerSyncConfig({
    this.localPeerId,
    this.displayName = 'FolioAgent Device',
    this.lanPort = defaultLanPort,
    this.sharedFolderPath,
    this.peerEndpoints = const {},
  });

  int get effectiveLanPort => (lanPort >= 0 && lanPort <= 65535) ? lanPort : defaultLanPort;

  PeerSyncConfig copyWith({
    String? localPeerId,
    String? displayName,
    int? lanPort,
    String? sharedFolderPath,
    bool clearSharedFolderPath = false,
    Map<String, String>? peerEndpoints,
  }) {
    return PeerSyncConfig(
      localPeerId: localPeerId ?? this.localPeerId,
      displayName: displayName ?? this.displayName,
      lanPort: lanPort ?? this.lanPort,
      sharedFolderPath: clearSharedFolderPath ? null : (sharedFolderPath ?? this.sharedFolderPath),
      peerEndpoints: peerEndpoints ?? this.peerEndpoints,
    );
  }

  Map<String, Object?> toJson() => {
    if (localPeerId != null) 'localPeerId': localPeerId,
    'displayName': displayName,
    'lanPort': effectiveLanPort,
    if (sharedFolderPath != null) 'sharedFolderPath': sharedFolderPath,
    'peerEndpoints': peerEndpoints,
  };

  static PeerSyncConfig fromJson(Map<String, dynamic> raw, {String fallbackDisplayName = 'FolioAgent Device'}) {
    final endpoints = <String, String>{};
    final rawEndpoints = raw['peerEndpoints'];
    if (rawEndpoints is Map) {
      for (final entry in rawEndpoints.entries) {
        final k = entry.key.toString().trim();
        final v = entry.value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) {
          endpoints[k] = v;
        }
      }
    }
    final parsedName = raw['displayName']?.toString().trim() ?? '';
    final parsedPeerId = raw['localPeerId']?.toString().trim();
    final parsedShared = raw['sharedFolderPath']?.toString().trim();
    final parsedPort = (raw['lanPort'] as num?)?.toInt() ?? defaultLanPort;
    return PeerSyncConfig(
      localPeerId: (parsedPeerId != null && parsedPeerId.isNotEmpty) ? parsedPeerId : null,
      displayName: parsedName.isNotEmpty ? parsedName : fallbackDisplayName,
      lanPort: (parsedPort >= 0 && parsedPort <= 65535) ? parsedPort : defaultLanPort,
      sharedFolderPath: (parsedShared != null && parsedShared.isNotEmpty) ? parsedShared : null,
      peerEndpoints: Map<String, String>.unmodifiable(endpoints),
    );
  }
}

/// Live state of the opt-in local encrypted LAN P2P TCP listener.
class LanSyncServerStatus {
  final bool isRunning;
  final int? boundPort;
  final List<String> lanAddresses;
  final String? selectedHost;
  final String? pairingUri;
  final String? pairingUriWithSecret;
  final bool nativeAeadActive;

  const LanSyncServerStatus({
    this.isRunning = false,
    this.boundPort,
    this.lanAddresses = const [],
    this.selectedHost,
    this.pairingUri,
    this.pairingUriWithSecret,
    this.nativeAeadActive = false,
  });

  LanSyncServerStatus copyWith({
    bool? isRunning,
    int? boundPort,
    bool clearBoundPort = false,
    List<String>? lanAddresses,
    String? selectedHost,
    bool clearSelectedHost = false,
    String? pairingUri,
    bool clearPairingUri = false,
    String? pairingUriWithSecret,
    bool clearPairingUriWithSecret = false,
    bool? nativeAeadActive,
  }) {
    return LanSyncServerStatus(
      isRunning: isRunning ?? this.isRunning,
      boundPort: clearBoundPort ? null : (boundPort ?? this.boundPort),
      lanAddresses: lanAddresses ?? this.lanAddresses,
      selectedHost: clearSelectedHost ? null : (selectedHost ?? this.selectedHost),
      pairingUri: clearPairingUri ? null : (pairingUri ?? this.pairingUri),
      pairingUriWithSecret: clearPairingUriWithSecret ? null : (pairingUriWithSecret ?? this.pairingUriWithSecret),
      nativeAeadActive: nativeAeadActive ?? this.nativeAeadActive,
    );
  }
}

/// Combined UI state exposed by `PeerSyncController`.
class PeerSyncState {
  final PeerSyncConfig config;
  final LanSyncServerStatus serverStatus;
  final bool isBusy;
  final String? localPublicKeyHex;
  final SyncRoundSummary? lastSummary;
  final String? lastActivityLabel;

  const PeerSyncState({
    this.config = const PeerSyncConfig(),
    this.serverStatus = const LanSyncServerStatus(),
    this.isBusy = false,
    this.localPublicKeyHex,
    this.lastSummary,
    this.lastActivityLabel,
  });

  /// Short human-readable X25519 public key fingerprint (first 16 hex chars grouped in 4s).
  String? get publicKeyFingerprint {
    final key = localPublicKeyHex;
    if (key == null || key.length < 16) return null;
    final prefix = key.substring(0, 16).toUpperCase();
    return '${prefix.substring(0, 4)}-${prefix.substring(4, 8)}-${prefix.substring(8, 12)}-${prefix.substring(12, 16)}';
  }

  PeerSyncState copyWith({
    PeerSyncConfig? config,
    LanSyncServerStatus? serverStatus,
    bool? isBusy,
    String? localPublicKeyHex,
    SyncRoundSummary? lastSummary,
    String? lastActivityLabel,
    bool clearLastActivity = false,
  }) {
    return PeerSyncState(
      config: config ?? this.config,
      serverStatus: serverStatus ?? this.serverStatus,
      isBusy: isBusy ?? this.isBusy,
      localPublicKeyHex: localPublicKeyHex ?? this.localPublicKeyHex,
      lastSummary: lastSummary ?? this.lastSummary,
      lastActivityLabel: clearLastActivity ? null : (lastActivityLabel ?? this.lastActivityLabel),
    );
  }
}

/// Repository port for CRDT sync peers and operation logs.
abstract interface class ISyncRepository {
  Stream<List<SyncPeer>> watchPeers();
  Future<List<SyncPeer>> getPeers();
  Future<SyncPeer?> getPeerById(String peerId);
  Future<void> upsertPeer(SyncPeer peer);
  Future<void> deletePeer(String peerId);
  Future<void> recordOp(SyncCrdtOp op);
  Future<void> recordOps(List<SyncCrdtOp> ops);
  Future<bool> hasOp(String opId);
  Future<List<SyncCrdtOp>> getOpsSince(int sinceHlcExclusive, {int limit = 2000});
  Future<List<SyncCrdtOp>> getAllOpsForPeer(String peerId);
  Future<SyncCrdtOp?> getLatestOpForEntity(SyncEntityType entityType, String entityId);
  Future<int> getMaxHlcTimestamp();
}
