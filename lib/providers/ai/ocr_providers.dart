import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/platform/ocr/composite_ocr_engine.dart';

/// Persisted offline OCR configuration.
class OcrSettingsNotifier extends Notifier<OcrConfig> {
  static const String _enabledKey = 'ocr_enabled';
  static const String _autoScannedPdfsKey = 'ocr_auto_scanned_pdfs';
  static const String _ocrEmbeddedImagesKey = 'ocr_embedded_images';
  static const String _enginePreferenceKey = 'ocr_engine_preference';
  static const String _languagesKey = 'ocr_languages';

  bool _mutatedLocally = false;

  @override
  OcrConfig build() {
    _mutatedLocally = false;
    unawaited(_load());
    return const OcrConfig();
  }

  SharedPreferencesService get _prefs => ref.read(sharedPreferencesServiceProvider);

  Future<void> _load() async {
    try {
      final enabledRaw = await _prefs.getData(_enabledKey);
      final autoPdfRaw = await _prefs.getData(_autoScannedPdfsKey);
      final embeddedImgRaw = await _prefs.getData(_ocrEmbeddedImagesKey);
      final enginePrefRaw = await _prefs.getData(_enginePreferenceKey);
      final langsRaw = await _prefs.getData(_languagesKey);
      if (_mutatedLocally) return;

      final enabled = enabledRaw == null ? state.enabled : enabledRaw == 'true';
      final autoPdf = autoPdfRaw == null ? state.autoOcrScannedPdfs : autoPdfRaw == 'true';
      final embeddedImg = embeddedImgRaw == null ? state.ocrEmbeddedImages : embeddedImgRaw == 'true';
      final enginePref = enginePrefRaw == null ? state.enginePreference : OcrEnginePreference.fromStorageKey(enginePrefRaw);
      final languages = (langsRaw == null || langsRaw.trim().isEmpty)
          ? state.languages
          : langsRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

      ref.read(ocrEnginePreferenceHolderProvider).value = enginePref;
      state = state.copyWith(
        enabled: enabled,
        autoOcrScannedPdfs: autoPdf,
        ocrEmbeddedImages: embeddedImg,
        enginePreference: enginePref,
        languages: languages.isEmpty ? const ['eng'] : languages,
      );
    } catch (_) {
      // Keep safe defaults when SharedPreferences is unavailable (e.g. isolated unit tests).
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _mutatedLocally = true;
    state = state.copyWith(enabled: enabled);
    try {
      await _prefs.saveData(_enabledKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }

  Future<void> setAutoOcrScannedPdfs(bool enabled) async {
    _mutatedLocally = true;
    state = state.copyWith(autoOcrScannedPdfs: enabled);
    try {
      await _prefs.saveData(_autoScannedPdfsKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }

  Future<void> setOcrEmbeddedImages(bool enabled) async {
    _mutatedLocally = true;
    state = state.copyWith(ocrEmbeddedImages: enabled);
    try {
      await _prefs.saveData(_ocrEmbeddedImagesKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }

  Future<void> setEnginePreference(OcrEnginePreference preference) async {
    _mutatedLocally = true;
    ref.read(ocrEnginePreferenceHolderProvider).value = preference;
    state = state.copyWith(enginePreference: preference);
    try {
      await _prefs.saveData(_enginePreferenceKey, preference.storageKey);
    } catch (_) {}
  }

  Future<void> setLanguages(List<String> languages) async {
    _mutatedLocally = true;
    final cleaned = <String>[];
    for (final lang in languages) {
      final code = OcrLanguageCatalog.normalizeToIso3(lang);
      if (code.isNotEmpty && !cleaned.contains(code)) {
        cleaned.add(code);
      }
    }
    final next = cleaned.isEmpty ? const ['eng'] : List<String>.unmodifiable(cleaned);
    state = state.copyWith(languages: next);
    try {
      await _prefs.saveData(_languagesKey, next.join(','));
    } catch (_) {}
  }

  Future<void> toggleLanguage(String code) async {
    final normalized = OcrLanguageCatalog.normalizeToIso3(code);
    final current = List<String>.of(state.effectiveLanguages);
    if (current.contains(normalized)) {
      if (current.length <= 1) return; // Always keep at least one active OCR language.
      current.remove(normalized);
    } else {
      current.add(normalized);
    }
    await setLanguages(current);
  }
}

final ocrSettingsProvider = NotifierProvider<OcrSettingsNotifier, OcrConfig>(OcrSettingsNotifier.new);

/// Live availability, loaded-in-memory state, and installed language packs for the active [IOcrEngine].
final ocrEngineStatusProvider = FutureProvider<OcrEngineStatus>((ref) {
  ref.watch(ocrSettingsProvider.select((c) => c.enginePreference));
  ref.watch(activeOcrModelProvider);
  final engine = ref.watch(ocrEngineProvider);
  if (engine is CompositeOcrEngine) {
    final sub = engine.statusChanges.listen((_) => ref.invalidateSelf());
    ref.onDispose(sub.cancel);
  }
  return engine.getStatus();
});
