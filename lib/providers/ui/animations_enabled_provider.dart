import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/providers/core/core_providers.dart';

class AnimationsEnabledNotifier extends Notifier<bool> {
  bool _mutatedLocally = false;

  @override
  bool build() {
    _mutatedLocally = false;
    unawaited(_loadMode());
    return true;
  }

  Future<void> _loadMode() async {
    try {
      final prefsService = ref.read(sharedPreferencesServiceProvider);
      final savedMode = await prefsService.getData('animations_enabled');
      if (_mutatedLocally) return;
      if (savedMode != null) {
        state = savedMode == 'true';
      }
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    _mutatedLocally = true;
    state = enabled;
    try {
      final prefsService = ref.read(sharedPreferencesServiceProvider);
      await prefsService.saveData('animations_enabled', enabled.toString());
    } catch (_) {}
  }

  Future<void> toggle() async {
    await setEnabled(!state);
  }
}

final animationsEnabledProvider = NotifierProvider<AnimationsEnabledNotifier, bool>(AnimationsEnabledNotifier.new);
