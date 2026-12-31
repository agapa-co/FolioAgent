import 'dart:convert';
import 'dart:io';

import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:path/path.dart' as p;

/// Resolved storage layout when Optional Windows Portable Mode is active.
///
/// Stores the SQLite database, settings JSON, and local model assets beside the
/// application executable whenever a portable marker (`portable.flag`,
/// `folio_agent.portable`, or `portable.json`) or `--portable` launch flag is present.
class PortableModeConfig {
  static const List<String> markerFileNames = ['portable.flag', 'folio_agent.portable', 'portable.json'];

  final bool isPortable;
  final String? rootDirectoryPath;
  final String? markerSource;

  const PortableModeConfig({required this.isPortable, this.rootDirectoryPath, this.markerSource});

  const PortableModeConfig.standard() : isPortable = false, rootDirectoryPath = null, markerSource = null;

  Directory? get dataDirectory => rootDirectoryPath == null ? null : Directory(p.join(rootDirectoryPath!, 'data'));

  File? get databaseFile => dataDirectory == null ? null : File(p.join(dataDirectory!.path, 'folio_agent.sqlite'));

  Directory? get configDirectory => rootDirectoryPath == null ? null : Directory(p.join(rootDirectoryPath!, 'config'));

  File? get settingsFile => configDirectory == null ? null : File(p.join(configDirectory!.path, 'settings.json'));

  Directory? get modelsDirectory => rootDirectoryPath == null ? null : Directory(p.join(rootDirectoryPath!, 'models'));

  /// Ensures portable subdirectories exist beside the executable before reads/writes.
  Future<void> ensureDirectoriesExist() async {
    if (!isPortable) return;
    await dataDirectory?.create(recursive: true);
    await configDirectory?.create(recursive: true);
    await modelsDirectory?.create(recursive: true);
  }
}

/// Detects and initializes Optional Windows Portable Mode and provides
/// a lightweight atomic JSON key-value store for portable settings persistence.
class PortableModeService {
  static PortableModeConfig _current = const PortableModeConfig.standard();
  static PortableJsonPreferencesStore? _preferencesStore;

  static PortableModeConfig get current => _current;

  static PortableJsonPreferencesStore? get preferencesStore => _preferencesStore;

  /// Probes the executable directory and CLI arguments at startup.
  ///
  /// On Windows (or when [allowNonWindowsForTesting] is true in tests), checks
  /// for `--portable`, `FOLIO_PORTABLE_DIR`, or any marker file in
  /// [PortableModeConfig.markerFileNames] beside the executable.
  static Future<PortableModeConfig> initialize({
    List<String> executableArguments = const [],
    String? executableDirectoryOverride,
    Map<String, String>? environmentOverride,
    bool allowNonWindowsForTesting = false,
  }) async {
    final config = detect(
      executableArguments: executableArguments,
      executableDirectoryOverride: executableDirectoryOverride,
      environmentOverride: environmentOverride,
      allowNonWindowsForTesting: allowNonWindowsForTesting,
    );
    if (config.isPortable && config.settingsFile != null && config.dataDirectory != null) {
      try {
        await config.ensureDirectoriesExist();
        await _verifyDirectoryWritable(config.dataDirectory!);
        _current = config;
        _preferencesStore = PortableJsonPreferencesStore(config.settingsFile!);
        await _preferencesStore!.load();
        Log.d('Windows Portable Mode active at ${config.rootDirectoryPath} (${config.markerSource})');
      } catch (e) {
        Log.w(
          'Portable Mode directory "${config.rootDirectoryPath}" is not writable ($e); '
          'falling back to standard user AppData storage.',
        );
        _current = const PortableModeConfig.standard();
        _preferencesStore = null;
      }
    } else {
      _current = config;
      _preferencesStore = null;
    }
    return _current;
  }

  static Future<void> _verifyDirectoryWritable(Directory dir) async {
    final probe = File(p.join(dir.path, '.folio_portable_probe_${DateTime.now().microsecondsSinceEpoch}'));
    await probe.writeAsString('', flush: true);
    await probe.delete();
  }

  /// Pure synchronous detection usable in unit tests without side effects.
  static PortableModeConfig detect({
    List<String> executableArguments = const [],
    String? executableDirectoryOverride,
    Map<String, String>? environmentOverride,
    bool allowNonWindowsForTesting = false,
  }) {
    final env = environmentOverride ?? Platform.environment;
    final envPortableDir = env['FOLIO_PORTABLE_DIR']?.trim();
    if (envPortableDir != null && envPortableDir.isNotEmpty) {
      return PortableModeConfig(isPortable: true, rootDirectoryPath: p.normalize(envPortableDir), markerSource: 'FOLIO_PORTABLE_DIR');
    }

    if (!isWindows && !allowNonWindowsForTesting) {
      return const PortableModeConfig.standard();
    }

    String exeDir;
    if (executableDirectoryOverride != null && executableDirectoryOverride.trim().isNotEmpty) {
      exeDir = p.normalize(executableDirectoryOverride.trim());
    } else {
      try {
        exeDir = p.dirname(Platform.resolvedExecutable);
      } catch (_) {
        return const PortableModeConfig.standard();
      }
    }

    if (executableArguments.contains('--portable')) {
      return PortableModeConfig(isPortable: true, rootDirectoryPath: exeDir, markerSource: '--portable');
    }

    for (final marker in PortableModeConfig.markerFileNames) {
      final candidate = File(p.join(exeDir, marker));
      if (candidate.existsSync()) {
        // Optional `portable.json` can specify a relative or absolute `dataRoot` directory.
        String resolvedRoot = exeDir;
        if (marker == 'portable.json') {
          try {
            final parsed = jsonDecode(candidate.readAsStringSync());
            if (parsed is Map<String, dynamic>) {
              final enabled = parsed['enabled'];
              if (enabled is bool && !enabled) {
                return const PortableModeConfig.standard();
              }
              final customRoot = parsed['dataRoot']?.toString().trim();
              if (customRoot != null && customRoot.isNotEmpty) {
                resolvedRoot = p.isAbsolute(customRoot) ? p.normalize(customRoot) : p.normalize(p.join(exeDir, customRoot));
              }
            }
          } catch (_) {
            // Presence of portable.json still activates portable mode at exeDir.
          }
        }
        return PortableModeConfig(isPortable: true, rootDirectoryPath: resolvedRoot, markerSource: marker);
      }
    }

    return const PortableModeConfig.standard();
  }

  /// Resets singleton state back to standard non-portable mode (for unit tests).
  static void resetForTesting() {
    _current = const PortableModeConfig.standard();
    _preferencesStore = null;
  }
}

/// Atomic file-backed key-value store beside the executable in Portable Mode.
class PortableJsonPreferencesStore {
  final File file;
  final Map<String, Object?> _values = {};
  bool _loaded = false;

  PortableJsonPreferencesStore(this.file);

  Future<void> load() async {
    _values.clear();
    try {
      if (await file.exists()) {
        final raw = await file.readAsString(encoding: utf8);
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              _values[entry.key.toString()] = entry.value;
            }
          }
        }
      }
    } catch (e) {
      Log.w('Could not read portable settings file ${file.path}: $e');
    }
    _loaded = true;
  }

  Future<void> _ensureLoaded() async {
    if (!_loaded) await load();
  }

  Future<String?> getString(String key) async {
    await _ensureLoaded();
    final value = _values[key];
    return value?.toString();
  }

  Future<bool?> getBool(String key) async {
    await _ensureLoaded();
    final value = _values[key];
    if (value is bool) return value;
    if (value is String) {
      if (value == 'true') return true;
      if (value == 'false') return false;
    }
    return null;
  }

  Future<void> setString(String key, String value) async {
    await _ensureLoaded();
    _values[key] = value;
    await _flush();
  }

  Future<void> setBool(String key, bool value) async {
    await _ensureLoaded();
    _values[key] = value;
    await _flush();
  }

  Future<void> remove(String key) async {
    await _ensureLoaded();
    if (_values.remove(key) != null) {
      await _flush();
    }
  }

  Future<void> _flush() async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    final encoded = const JsonEncoder.withIndent('  ').convert(_values);
    await temp.writeAsString(encoded, encoding: utf8, flush: true);
    await temp.rename(file.path);
  }
}
