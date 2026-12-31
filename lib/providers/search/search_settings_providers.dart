import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/providers/core/core_providers.dart';

/// Persisted search & embedding ranking configuration.
class SearchSettingsNotifier extends Notifier<SearchRankingConfig> {
  static const String _modeKey = 'search_preferred_mode';
  static const String _profileKey = 'search_performance_profile';
  static const String _semanticWeightKey = 'search_semantic_weight';
  static const String _rerankerEnabledKey = 'search_reranker_enabled';

  bool _mutatedLocally = false;
  bool _hasExplicitPreferredMode = false;

  /// Whether the user has explicitly selected or previously persisted a search mode.
  bool get hasExplicitPreferredMode => _hasExplicitPreferredMode;

  @override
  SearchRankingConfig build() {
    _mutatedLocally = false;
    _hasExplicitPreferredMode = false;
    unawaited(_load());
    return const SearchRankingConfig(
      preferredMode: SearchMode.keyword,
      profile: SearchPerformanceProfile.balanced,
      semanticWeight: 0.55,
      enableReranker: false,
    );
  }

  SharedPreferencesService get _prefs => ref.read(sharedPreferencesServiceProvider);

  Future<void> _load() async {
    try {
      final modeRaw = await _prefs.getData(_modeKey);
      final profileRaw = await _prefs.getData(_profileKey);
      final weightRaw = await _prefs.getData(_semanticWeightKey);
      final rerankerRaw = await _prefs.getData(_rerankerEnabledKey);
      if (!ref.mounted || _mutatedLocally) return;

      final profile = SearchPerformanceProfile.fromStorageKey(profileRaw);
      final hasExplicitMode = modeRaw != null;
      _hasExplicitPreferredMode = hasExplicitMode;
      final mode = hasExplicitMode ? SearchMode.fromStorageKey(modeRaw) : state.preferredMode;
      final weight = double.tryParse(weightRaw ?? '')?.clamp(0.0, 1.0) ?? state.semanticWeight;
      final reranker = rerankerRaw == null ? (profile == SearchPerformanceProfile.highQuality) : (rerankerRaw == 'true');

      state = state.copyWith(preferredMode: mode, profile: profile, semanticWeight: weight, enableReranker: reranker);
    } catch (_) {
      // Keep safe defaults when SharedPreferences is unavailable (isolated tests).
    }
  }

  Future<void> setPreferredMode(SearchMode mode) async {
    _mutatedLocally = true;
    _hasExplicitPreferredMode = true;
    state = state.copyWith(preferredMode: mode);
    try {
      await _prefs.saveData(_modeKey, mode.storageKey);
    } catch (_) {}
  }

  Future<void> setPerformanceProfile(SearchPerformanceProfile profile) async {
    _mutatedLocally = true;
    final defaultReranker = profile == SearchPerformanceProfile.highQuality;
    state = state.copyWith(profile: profile, enableReranker: defaultReranker);
    try {
      await _prefs.saveData(_profileKey, profile.storageKey);
      await _prefs.saveData(_rerankerEnabledKey, defaultReranker ? 'true' : 'false');
    } catch (_) {}
  }

  Future<void> setSemanticWeight(double weight) async {
    _mutatedLocally = true;
    final clamped = (weight.clamp(0.0, 1.0) * 20).round() / 20.0;
    state = state.copyWith(semanticWeight: clamped);
    try {
      await _prefs.saveData(_semanticWeightKey, clamped.toStringAsFixed(2));
    } catch (_) {}
  }

  Future<void> setEnableReranker(bool enabled) async {
    _mutatedLocally = true;
    state = state.copyWith(enableReranker: enabled);
    try {
      await _prefs.saveData(_rerankerEnabledKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }
}

final searchSettingsProvider = NotifierProvider<SearchSettingsNotifier, SearchRankingConfig>(SearchSettingsNotifier.new);
