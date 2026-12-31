import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/theme.dart';

/// Persisted theme mode supporting System, Light, and Dark.
class ThemeModeNotifier extends Notifier<ThemeMode> {
  bool _mutatedLocally = false;

  @override
  ThemeMode build() {
    _mutatedLocally = false;
    unawaited(_loadTheme());
    return ThemeMode.system;
  }

  Future<void> _loadTheme() async {
    try {
      final prefs = ref.read(sharedPreferencesServiceProvider);
      final saved = await prefs.getData('theme');
      if (_mutatedLocally) return;
      state = switch (saved) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {}
  }

  Future<void> setTheme(ThemeMode mode) async {
    _mutatedLocally = true;
    state = mode;
    try {
      final prefs = ref.read(sharedPreferencesServiceProvider);
      await prefs.saveData('theme', mode.name);
    } catch (_) {}
  }

  Future<void> toggleTheme() async {
    final next = state == ThemeMode.light ? ThemeMode.dark : ThemeMode.light;
    await setTheme(next);
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

/// Persisted Ink accent color preset.
class AccentColorNotifier extends Notifier<AppAccentColor> {
  static const String _storageKey = 'accent_color';
  bool _mutatedLocally = false;

  @override
  AppAccentColor build() {
    _mutatedLocally = false;
    unawaited(_loadAccent());
    return AppAccentColor.ink;
  }

  Future<void> _loadAccent() async {
    try {
      final prefs = ref.read(sharedPreferencesServiceProvider);
      final saved = await prefs.getData(_storageKey);
      if (_mutatedLocally) return;
      state = AppAccentColor.fromId(saved);
    } catch (_) {}
  }

  Future<void> setAccent(AppAccentColor accent) async {
    _mutatedLocally = true;
    state = accent;
    try {
      final prefs = ref.read(sharedPreferencesServiceProvider);
      await prefs.saveData(_storageKey, accent.id);
    } catch (_) {}
  }
}

final accentColorProvider = NotifierProvider<AccentColorNotifier, AppAccentColor>(AccentColorNotifier.new);
