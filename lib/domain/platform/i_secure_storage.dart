/// Status reported by [ISecureStorage.checkAvailability].
class SecureStorageStatus {
  final bool isAvailable;
  final String backendName;
  final String? statusMessage;

  const SecureStorageStatus({required this.isAvailable, required this.backendName, this.statusMessage});
}

/// Platform abstraction #7: OS-native encrypted credential storage.
///
/// - Android: Android Keystore-backed encrypted storage.
/// - Windows: Windows DPAPI / Credential Manager.
/// - Linux: Secret Service (`libsecret`).
///
/// Implementations must NEVER silently fall back to plaintext storage when the OS
/// keyring is unavailable; they must throw [StorageAccessException].
abstract interface class ISecureStorage {
  /// Human-readable OS keyring backend name (e.g. `'Android Keystore'`, `'Windows DPAPI'`, `'Linux Secret Service (libsecret)'`).
  String get backendName;

  /// Probes whether OS-native encrypted credential storage is available and unlocked.
  Future<SecureStorageStatus> checkAvailability();

  /// Stores [value] securely under opaque reference [key].
  Future<void> writeSecret({required String key, required String value});

  /// Reads the stored secret for opaque reference [key], or `null` if absent.
  Future<String?> readSecret({required String key});

  /// Deletes the secret stored under [key] if present.
  Future<void> deleteSecret({required String key});

  /// Returns `true` if a non-empty secret exists for [key].
  Future<bool> containsSecret({required String key});

  /// Deletes all FolioAgent-managed secrets stored in the OS keyring.
  Future<void> deleteAllSecrets();
}
