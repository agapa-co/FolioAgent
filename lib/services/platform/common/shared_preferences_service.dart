import 'package:folio_agent/services/platform/common/portable_mode_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted lightweight key-value settings wrapper.
///
/// Automatically routes reads & writes to `<portableRoot>/config/settings.json`
/// when Optional Windows Portable Mode is active, and falls back to
/// standard OS [SharedPreferences] otherwise.
class SharedPreferencesService {
  Future<void> saveData(String key, String data) async {
    final portable = PortableModeService.preferencesStore;
    if (portable != null) {
      await portable.setString(key, data);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, data);
  }

  Future<void> saveBool(String key, bool value) async {
    final portable = PortableModeService.preferencesStore;
    if (portable != null) {
      await portable.setBool(key, value);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<void> removeData(String key) async {
    final portable = PortableModeService.preferencesStore;
    if (portable != null) {
      await portable.remove(key);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }

  Future<String?> getData(String key) async {
    final portable = PortableModeService.preferencesStore;
    if (portable != null) {
      return portable.getString(key);
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  }

  Future<bool?> getBool(String key) async {
    final portable = PortableModeService.preferencesStore;
    if (portable != null) {
      return portable.getBool(key);
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(key);
  }
}
