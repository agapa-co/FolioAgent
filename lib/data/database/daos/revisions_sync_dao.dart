import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'revisions_sync_dao.g.dart';

@DriftAccessor(tables: [DocumentRevisionSnapshots, SyncPeers, SyncCrdtOplog])
class RevisionsSyncDao extends DatabaseAccessor<FolioDatabase> with _$RevisionsSyncDaoMixin {
  RevisionsSyncDao(super.db);

  // --- Revision Snapshots ---

  Future<void> insertSnapshotAndPrune(DocumentRevisionSnapshotsCompanion entry, {required String documentId, int keepCount = 5}) {
    return transaction(() async {
      await into(documentRevisionSnapshots).insertOnConflictUpdate(entry);
      await pruneSnapshotsForDocument(documentId, keepCount: keepCount);
    });
  }

  Future<List<DocumentRevisionSnapshotRow>> getSnapshotsForDocument(String documentId) {
    return (select(documentRevisionSnapshots)
          ..where((t) => t.documentId.equals(documentId))
          ..orderBy([(t) => OrderingTerm.desc(t.capturedAt)]))
        .get();
  }

  Future<List<DocumentRevisionSnapshotRow>> getRecentSnapshots({int limit = 50}) {
    return (select(documentRevisionSnapshots)
          ..orderBy([(t) => OrderingTerm.desc(t.capturedAt)])
          ..limit(limit))
        .get();
  }

  Future<void> pruneSnapshotsForDocument(String documentId, {int keepCount = 5}) async {
    final rows = await getSnapshotsForDocument(documentId);
    if (rows.length <= keepCount) return;
    final toDelete = [for (final r in rows.sublist(keepCount)) r.id];
    await (delete(documentRevisionSnapshots)..where((t) => t.id.isIn(toDelete))).go();
  }

  // --- Sync Peers & CRDT Oplog ---

  Stream<List<SyncPeerRow>> watchPeers() => (select(syncPeers)..orderBy([(t) => OrderingTerm.asc(t.displayName)])).watch();

  Future<List<SyncPeerRow>> getPeers() => (select(syncPeers)..orderBy([(t) => OrderingTerm.asc(t.displayName)])).get();

  Future<SyncPeerRow?> getPeerById(String peerId) {
    return (select(syncPeers)..where((t) => t.peerId.equals(peerId))).getSingleOrNull();
  }

  Future<void> upsertPeer(SyncPeersCompanion entry) => into(syncPeers).insertOnConflictUpdate(entry);

  Future<int> deletePeerById(String peerId) => (delete(syncPeers)..where((t) => t.peerId.equals(peerId))).go();

  Future<void> insertOp(SyncCrdtOplogCompanion entry) {
    return into(syncCrdtOplog).insert(entry, mode: InsertMode.insertOrIgnore);
  }

  Future<void> insertOps(List<SyncCrdtOplogCompanion> entries) {
    if (entries.isEmpty) return Future.value();
    return batch((b) {
      b.insertAll(syncCrdtOplog, entries, mode: InsertMode.insertOrIgnore);
    });
  }

  Future<bool> hasOp(String opId) async {
    final row = await (select(syncCrdtOplog)..where((t) => t.opId.equals(opId))).getSingleOrNull();
    return row != null;
  }

  Future<List<SyncCrdtOpRow>> getOpsSince(int sinceHlcExclusive, {int limit = 2000}) {
    return (select(syncCrdtOplog)
          ..where((t) => t.hlcTimestamp.isBiggerThanValue(sinceHlcExclusive))
          ..orderBy([(t) => OrderingTerm.asc(t.hlcTimestamp), (t) => OrderingTerm.asc(t.opId)])
          ..limit(limit))
        .get();
  }

  Future<List<SyncCrdtOpRow>> getAllOpsForPeer(String peerId) {
    return (select(syncCrdtOplog)
          ..where((t) => t.peerId.equals(peerId))
          ..orderBy([(t) => OrderingTerm.asc(t.hlcTimestamp), (t) => OrderingTerm.asc(t.opId)]))
        .get();
  }

  Future<SyncCrdtOpRow?> getLatestOpForEntity(String entityType, String entityId) {
    return (select(syncCrdtOplog)
          ..where((t) => t.entityType.equals(entityType) & t.entityId.equals(entityId))
          ..orderBy([(t) => OrderingTerm.desc(t.hlcTimestamp), (t) => OrderingTerm.desc(t.peerId), (t) => OrderingTerm.desc(t.opId)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<int> getMaxHlcTimestamp() async {
    final row = await customSelect(
      'SELECT COALESCE(MAX(hlc_timestamp), 0) AS max_hlc FROM sync_crdt_oplog',
      readsFrom: {syncCrdtOplog},
    ).getSingle();
    return row.read<int>('max_hlc');
  }
}
