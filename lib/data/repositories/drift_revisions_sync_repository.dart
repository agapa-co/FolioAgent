import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/revisions_sync_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/documents/entities/revision_snapshot.dart';
import 'package:folio_agent/domain/sync/sync.dart';

class DriftRevisionSnapshotRepository implements IRevisionSnapshotRepository {
  final FolioDatabase _db;
  DriftRevisionSnapshotRepository(this._db);

  RevisionsSyncDao get _dao => _db.revisionsSyncDao;

  @override
  Future<void> saveSnapshot(DocumentRevisionSnapshot snapshot, {int maxSnapshotsPerDocument = 5}) {
    return _dao.insertSnapshotAndPrune(
      DocumentRevisionSnapshotsCompanion(
        id: Value(snapshot.id),
        documentId: Value(snapshot.documentId),
        contentHash: Value(snapshot.contentHash),
        compressedText: Value(snapshot.compressedText),
        capturedAt: Value(snapshot.capturedAt.toUtc()),
      ),
      documentId: snapshot.documentId,
      keepCount: maxSnapshotsPerDocument.clamp(1, 50),
    );
  }

  @override
  Future<List<DocumentRevisionSnapshot>> getSnapshotsForDocument(String documentId) async {
    final rows = await _dao.getSnapshotsForDocument(documentId);
    return [for (final r in rows) _mapSnapshot(r)];
  }

  @override
  Future<List<DocumentRevisionSnapshot>> getRecentSnapshots({int limit = 50}) async {
    final rows = await _dao.getRecentSnapshots(limit: limit);
    return [for (final r in rows) _mapSnapshot(r)];
  }

  @override
  Future<void> pruneForDocument(String documentId, {int keepCount = 5}) {
    return _dao.pruneSnapshotsForDocument(documentId, keepCount: keepCount);
  }

  DocumentRevisionSnapshot _mapSnapshot(DocumentRevisionSnapshotRow row) => DocumentRevisionSnapshot(
    id: row.id,
    documentId: row.documentId,
    contentHash: row.contentHash,
    compressedText: row.compressedText,
    capturedAt: row.capturedAt,
  );
}

class DriftSyncRepository implements ISyncRepository {
  final FolioDatabase _db;
  DriftSyncRepository(this._db);

  RevisionsSyncDao get _dao => _db.revisionsSyncDao;

  @override
  Stream<List<SyncPeer>> watchPeers() => _dao.watchPeers().map((rows) => [for (final r in rows) _mapPeer(r)]);

  @override
  Future<List<SyncPeer>> getPeers() async {
    final rows = await _dao.getPeers();
    return [for (final r in rows) _mapPeer(r)];
  }

  @override
  Future<SyncPeer?> getPeerById(String peerId) async {
    final row = await _dao.getPeerById(peerId);
    return row == null ? null : _mapPeer(row);
  }

  @override
  Future<void> upsertPeer(SyncPeer peer) {
    return _dao.upsertPeer(
      SyncPeersCompanion(
        peerId: Value(peer.peerId),
        displayName: Value(peer.displayName),
        publicKeyHex: Value(peer.publicKeyHex),
        lastSyncedAt: Value(peer.lastSyncedAt?.toUtc()),
        createdAt: Value(peer.createdAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deletePeer(String peerId) async {
    await _dao.deletePeerById(peerId);
  }

  @override
  Future<void> recordOp(SyncCrdtOp op) {
    return _dao.insertOp(_toOpCompanion(op));
  }

  @override
  Future<void> recordOps(List<SyncCrdtOp> ops) {
    return _dao.insertOps([for (final o in ops) _toOpCompanion(o)]);
  }

  @override
  Future<bool> hasOp(String opId) => _dao.hasOp(opId);

  @override
  Future<List<SyncCrdtOp>> getOpsSince(int sinceHlcExclusive, {int limit = 2000}) async {
    final rows = await _dao.getOpsSince(sinceHlcExclusive, limit: limit);
    return [for (final r in rows) ?_mapOp(r)];
  }

  @override
  Future<List<SyncCrdtOp>> getAllOpsForPeer(String peerId) async {
    final rows = await _dao.getAllOpsForPeer(peerId);
    return [for (final r in rows) ?_mapOp(r)];
  }

  @override
  Future<SyncCrdtOp?> getLatestOpForEntity(SyncEntityType entityType, String entityId) async {
    final row = await _dao.getLatestOpForEntity(entityType.storageKey, entityId);
    return row == null ? null : _mapOp(row);
  }

  @override
  Future<int> getMaxHlcTimestamp() => _dao.getMaxHlcTimestamp();

  SyncPeer _mapPeer(SyncPeerRow row) => SyncPeer(
    peerId: row.peerId,
    displayName: row.displayName,
    publicKeyHex: row.publicKeyHex,
    lastSyncedAt: row.lastSyncedAt,
    createdAt: row.createdAt,
  );

  SyncCrdtOplogCompanion _toOpCompanion(SyncCrdtOp op) => SyncCrdtOplogCompanion(
    opId: Value(op.opId),
    peerId: Value(op.peerId),
    hlcTimestamp: Value(op.hlcTimestamp),
    entityType: Value(op.entityType.storageKey),
    entityId: Value(op.entityId),
    payloadJson: Value(op.payloadJson),
    signatureHex: Value(op.signatureHex),
    appliedAt: Value(op.appliedAt.toUtc()),
  );

  SyncCrdtOp? _mapOp(SyncCrdtOpRow row) {
    final type = SyncEntityType.fromStorageKey(row.entityType);
    if (type == null) return null;
    return SyncCrdtOp(
      opId: row.opId,
      peerId: row.peerId,
      hlcTimestamp: row.hlcTimestamp,
      entityType: type,
      entityId: row.entityId,
      payloadJson: row.payloadJson,
      signatureHex: row.signatureHex,
      appliedAt: row.appliedAt,
    );
  }
}
