import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/providers/core/core_providers.dart';

/// Persisted collapsed state for the desktop navigation sidebar (`AppShell`).
///
/// When `true`, the expanded-layout navigation menu collapses to a compact
/// icon-only rail (`AppLayout.collapsedNavigationRailWidth`).
class SidebarCollapsedNotifier extends Notifier<bool> {
  static const String _storageKey = 'sidebar_collapsed';
  bool _mutatedLocally = false;

  @override
  bool build() {
    _mutatedLocally = false;
    unawaited(_loadCollapsed());
    return false;
  }

  Future<void> _loadCollapsed() async {
    try {
      final prefs = ref.read(sharedPreferencesServiceProvider);
      final saved = await prefs.getBool(_storageKey);
      if (_mutatedLocally) return;
      if (saved != null) {
        state = saved;
      }
    } catch (_) {}
  }

  Future<void> setCollapsed(bool collapsed) async {
    _mutatedLocally = true;
    state = collapsed;
    try {
      final prefs = ref.read(sharedPreferencesServiceProvider);
      await prefs.saveBool(_storageKey, collapsed);
    } catch (_) {}
  }

  Future<void> toggle() => setCollapsed(!state);
}

final sidebarCollapsedProvider = NotifierProvider<SidebarCollapsedNotifier, bool>(SidebarCollapsedNotifier.new);
