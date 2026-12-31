import 'package:folio_agent/domain/ai/entities/provider_configuration.dart';

/// Pure-Dart repository port for persisting [ProviderConfiguration] metadata.
///
/// Never persists raw API keys in SQLite.
abstract interface class IProviderRepository {
  Stream<List<ProviderConfiguration>> watchProviders();

  Future<List<ProviderConfiguration>> getProviders();

  Future<ProviderConfiguration?> getProviderById(String id);

  Future<ProviderConfiguration?> getDefaultProvider();

  Future<void> upsertProvider(ProviderConfiguration provider);

  Future<void> setDefaultProvider(String? providerId);

  Future<void> setProviderEnabled(String providerId, bool enabled);

  /// Immediately disables every external API provider (global kill-switch).
  Future<int> disableAllExternalProviders();

  Future<void> deleteProvider(String providerId);
}
