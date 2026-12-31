import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/providers_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/ai/ai.dart';

/// Drift-backed implementation of [IProviderRepository].
///
/// Enforces strict credential separation: only opaque [ProviderConfiguration.encryptedApiKeyReference]
/// identifiers are persisted in SQLite; raw API keys are never written to the database.
class DriftProviderRepository implements IProviderRepository {
  final FolioDatabase _db;

  DriftProviderRepository(this._db);

  ProvidersDao get _dao => _db.providersDao;

  @override
  Stream<List<ProviderConfiguration>> watchProviders() {
    return _dao.watchProviders().map((rows) => [for (final row in rows) _mapRow(row)]);
  }

  @override
  Future<List<ProviderConfiguration>> getProviders() async {
    final rows = await _dao.getProviders();
    return [for (final row in rows) _mapRow(row)];
  }

  @override
  Future<ProviderConfiguration?> getProviderById(String id) async {
    final row = await _dao.getProviderById(id);
    return row == null ? null : _mapRow(row);
  }

  @override
  Future<ProviderConfiguration?> getDefaultProvider() async {
    final row = await _dao.getDefaultProvider();
    return row == null ? null : _mapRow(row);
  }

  @override
  Future<void> upsertProvider(ProviderConfiguration provider) {
    final ref = provider.encryptedApiKeyReference;
    if (ref != null && _looksLikeRawApiSecret(ref)) {
      throw StateError(
        'Refusing to persist raw API secret into SQLite. Store secrets via ISecureStorage and persist only an opaque reference key.',
      );
    }

    return _dao.upsertProvider(
      ProviderConfigurationsCompanion(
        id: Value(provider.id),
        providerType: Value(provider.providerType.storageKey),
        name: Value(provider.name),
        endpoint: Value(provider.endpoint),
        encryptedApiKeyReference: Value(provider.encryptedApiKeyReference),
        modelIdentifier: Value(provider.modelIdentifier),
        configurationJson: Value(provider.settings.toJsonString()),
        enabled: Value(provider.enabled),
        isDefault: Value(provider.isDefault),
        createdAt: Value(provider.createdAt.toUtc()),
        updatedAt: Value(provider.updatedAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> setDefaultProvider(String? providerId) {
    return _dao.setDefaultProvider(providerId);
  }

  @override
  Future<void> setProviderEnabled(String providerId, bool enabled) {
    return _dao.setProviderEnabled(providerId, enabled);
  }

  @override
  Future<int> disableAllExternalProviders() {
    final externalTypes = [
      for (final type in AiProviderType.values)
        if (type.isExternal) type.storageKey,
    ];
    return _dao.disableProvidersByTypes(externalTypes);
  }

  @override
  Future<void> deleteProvider(String providerId) async {
    await _dao.deleteProviderById(providerId);
  }

  ProviderConfiguration _mapRow(ProviderConfigurationRow row) {
    return ProviderConfiguration(
      id: row.id,
      providerType: AiProviderType.fromStorageKey(row.providerType),
      name: row.name,
      endpoint: row.endpoint,
      encryptedApiKeyReference: row.encryptedApiKeyReference,
      modelIdentifier: row.modelIdentifier,
      settings: ProviderSettings.fromJsonString(row.configurationJson),
      enabled: row.enabled,
      isDefault: row.isDefault,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
    );
  }

  static bool _looksLikeRawApiSecret(String value) {
    final trimmed = value.trim();
    return trimmed.startsWith('sk-') ||
        trimmed.startsWith('Bearer ') ||
        trimmed.startsWith('AIza') ||
        trimmed.startsWith('gsk_') ||
        trimmed.startsWith('xai-');
  }
}
