import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/platform_info.dart';

/// Cross-platform OS-native encrypted credential storage backed by
/// `flutter_secure_storage`.
///
/// - Android: Android Keystore (RSA-OAEP + AES-GCM, isolated namespace).
/// - Windows: Windows DPAPI / Credential Manager.
/// - Linux: Secret Service (`libsecret`).
///
/// Lazy by design: never touches OS keyrings on offline startup.
/// Never silently falls back to plaintext if the OS keyring is locked or missing.
class FlutterSecureStorageAdapter implements ISecureStorage {
  static const String _availabilityProbeKey = 'folio_agent_keyring_probe_v1';

  final FlutterSecureStorage? _injectedStorage;
  FlutterSecureStorage? _lazyStorage;

  FlutterSecureStorageAdapter({FlutterSecureStorage? storage}) : _injectedStorage = storage;

  FlutterSecureStorage get _storage {
    return _injectedStorage ??
        (_lazyStorage ??= const FlutterSecureStorage(
          aOptions: AndroidOptions(storageNamespace: 'dev.folioagent.app.secrets', resetOnError: false),
          iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
          mOptions: MacOsOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
          lOptions: LinuxOptions(),
          wOptions: WindowsOptions(),
        ));
  }

  @override
  String get backendName {
    if (isAndroid) return 'Android Keystore';
    if (isWindows) return 'Windows DPAPI';
    if (isLinux) return 'Linux Secret Service (libsecret)';
    if (isMacOS) return 'macOS Keychain';
    if (isIOS) return 'iOS Keychain';
    return 'OS Secure Storage';
  }

  @override
  Future<SecureStorageStatus> checkAvailability() async {
    try {
      await _storage.containsKey(key: _availabilityProbeKey);
      return SecureStorageStatus(
        isAvailable: true,
        backendName: backendName,
        statusMessage: 'Protected by $backendName. API keys are never stored in SQLite or logs.',
      );
    } catch (e) {
      return SecureStorageStatus(isAvailable: false, backendName: backendName, statusMessage: _formatUnavailableMessage(e));
    }
  }

  @override
  Future<void> writeSecret({required String key, required String value}) async {
    _validateKey(key);
    try {
      await _storage.write(key: key, value: value);
    } catch (e) {
      throw StorageAccessException(_formatUnavailableMessage(e), locator: key, cause: e);
    }
  }

  @override
  Future<String?> readSecret({required String key}) async {
    _validateKey(key);
    try {
      return await _storage.read(key: key);
    } catch (e) {
      throw StorageAccessException(_formatUnavailableMessage(e), locator: key, cause: e);
    }
  }

  @override
  Future<void> deleteSecret({required String key}) async {
    _validateKey(key);
    try {
      await _storage.delete(key: key);
    } catch (e) {
      throw StorageAccessException(_formatUnavailableMessage(e), locator: key, cause: e);
    }
  }

  @override
  Future<bool> containsSecret({required String key}) async {
    _validateKey(key);
    try {
      final value = await _storage.read(key: key);
      return value != null && value.isNotEmpty;
    } catch (e) {
      throw StorageAccessException(_formatUnavailableMessage(e), locator: key, cause: e);
    }
  }

  @override
  Future<void> deleteAllSecrets() async {
    try {
      await _storage.deleteAll();
    } catch (e) {
      throw StorageAccessException(_formatUnavailableMessage(e), cause: e);
    }
  }

  void _validateKey(String key) {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'Secret storage reference key must not be empty.');
    }
  }

  String _formatUnavailableMessage(Object error) {
    final detail = error is PlatformException ? (error.message ?? error.code) : '$error';
    if (isLinux) {
      return 'OS keyring ($backendName) is unavailable or locked. '
          'Install and unlock gnome-keyring or KWallet with Secret Service enabled. '
          'FolioAgent will not fall back to plaintext key storage. ($detail)';
    }
    return '$backendName is unavailable or locked ($detail). FolioAgent will not store API keys in plaintext.';
  }
}
