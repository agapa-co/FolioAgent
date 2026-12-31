import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'providers_dao.g.dart';

@DriftAccessor(tables: [ProviderConfigurations])
class ProvidersDao extends DatabaseAccessor<FolioDatabase> with _$ProvidersDaoMixin {
  ProvidersDao(super.db);

  Stream<List<ProviderConfigurationRow>> watchProviders() {
    return (select(
      providerConfigurations,
    )..orderBy([(t) => OrderingTerm.desc(t.isDefault), (t) => OrderingTerm.desc(t.enabled), (t) => OrderingTerm.asc(t.name)])).watch();
  }

  Future<List<ProviderConfigurationRow>> getProviders() {
    return (select(
      providerConfigurations,
    )..orderBy([(t) => OrderingTerm.desc(t.isDefault), (t) => OrderingTerm.desc(t.enabled), (t) => OrderingTerm.asc(t.name)])).get();
  }

  Future<ProviderConfigurationRow?> getProviderById(String id) {
    return (select(providerConfigurations)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<ProviderConfigurationRow?> getDefaultProvider() {
    return (select(providerConfigurations)
          ..where((t) => t.isDefault.equals(true))
          ..limit(1))
        .getSingleOrNull();
  }

  Future<void> upsertProvider(ProviderConfigurationsCompanion entry) {
    return transaction(() async {
      if (entry.isDefault.present && entry.isDefault.value) {
        await update(providerConfigurations).write(const ProviderConfigurationsCompanion(isDefault: Value(false)));
      }
      await into(providerConfigurations).insertOnConflictUpdate(entry);
    });
  }

  Future<void> setDefaultProvider(String? providerId) {
    return transaction(() async {
      await update(providerConfigurations).write(const ProviderConfigurationsCompanion(isDefault: Value(false)));
      if (providerId != null) {
        await (update(providerConfigurations)..where((t) => t.id.equals(providerId))).write(
          ProviderConfigurationsCompanion(isDefault: const Value(true), updatedAt: Value(DateTime.now().toUtc())),
        );
      }
    });
  }

  Future<void> setProviderEnabled(String providerId, bool enabled) {
    return (update(providerConfigurations)..where((t) => t.id.equals(providerId))).write(
      ProviderConfigurationsCompanion(enabled: Value(enabled), updatedAt: Value(DateTime.now().toUtc())),
    );
  }

  Future<int> disableProvidersByTypes(List<String> providerTypes) {
    if (providerTypes.isEmpty) return Future.value(0);
    return (update(providerConfigurations)..where((t) => t.providerType.isIn(providerTypes))).write(
      ProviderConfigurationsCompanion(enabled: const Value(false), updatedAt: Value(DateTime.now().toUtc())),
    );
  }

  Future<int> deleteProviderById(String id) {
    return (delete(providerConfigurations)..where((t) => t.id.equals(id))).go();
  }
}
