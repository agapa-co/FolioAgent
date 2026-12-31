import 'dart:io';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/secret_redactor.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

abstract interface class ErrorLogStore {
  Future<String> readLogs();

  Future<List<String>> getAllLogFiles();

  Future<String> readLogFile(String path);

  Future<void> clearLogs();

  Future<File?> exportLogs();
}

class ProductionErrorLogger implements ErrorLogStore {
  static final ProductionErrorLogger _instance = ProductionErrorLogger._internal();

  factory ProductionErrorLogger() {
    return _instance;
  }

  ProductionErrorLogger._internal();

  static const String logDirName = 'app_logs';
  static const String logFileName = 'error_log';
  static const String logExtension = '.txt';
  static const int maxLogFileSizeInBytes = 10 * 1024 * 1024; // 10MB
  static const int maxLogFiles = 5;

  // Browsers have no filesystem to persist logs to — an in-memory ring buffer
  // (lost on reload, which is an acceptable trade-off for debug logs) stands
  // in for the disk-backed log file used on every other platform.
  static const int maxMemoryLogEntries = 500;
  final List<String> _memoryLogs = [];

  Directory? _logDirectory;
  File? _currentLogFile;
  Future<void> _writeQueue = Future<void>.value();

  Future<void> initialize({
    bool? isDesktopOverride,
    Future<Directory> Function()? supportDirProvider,
    Future<Directory> Function()? documentsDirProvider,
  }) async {
    if (isWeb) return;
    await _writeQueue;

    try {
      final desktop = isDesktopOverride ?? isDesktop;
      final getSupport = supportDirProvider ?? getApplicationSupportDirectory;
      final getDocs = documentsDirProvider ?? getApplicationDocumentsDirectory;

      final baseDir = desktop ? await getSupport() : await getDocs();
      _logDirectory = Directory(p.join(baseDir.path, logDirName));

      if (!_logDirectory!.existsSync()) {
        await _logDirectory!.create(recursive: true);
      }

      if (desktop) {
        await _migrateLegacyDocumentsLogs(targetLogDir: _logDirectory!, getDocs: getDocs);
      }

      _currentLogFile = await _getOrCreateLogFile();
    } catch (e) {
      if (kDebugMode) debugPrint('[ProductionErrorLogger] Initialization failed: $e');
    }
  }

  /// Migrates legacy `Documents/app_logs` files into the app-support log
  /// directory and removes the legacy folder once empty.
  Future<void> _migrateLegacyDocumentsLogs({required Directory targetLogDir, required Future<Directory> Function() getDocs}) async {
    try {
      final docsDir = await getDocs();
      final legacyLogDir = Directory(p.join(docsDir.path, logDirName));
      if (p.normalize(legacyLogDir.path) == p.normalize(targetLogDir.path)) return;
      if (!await legacyLogDir.exists()) return;

      final entries = await legacyLogDir.list().toList();
      for (final entity in entries) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.startsWith(logFileName) && !name.startsWith('app_logs_export_')) continue;
        final dest = File(p.join(targetLogDir.path, name));
        if (!await dest.exists()) {
          await entity.copy(dest.path);
          if (await dest.length() == await entity.length()) {
            await entity.delete();
          }
        } else {
          await entity.delete();
        }
      }

      if (await legacyLogDir.list().isEmpty) {
        await legacyLogDir.delete();
      }
    } catch (_) {
      // Never block app startup if Documents is inaccessible (e.g. Controlled Folder Access).
    }
  }

  /// Initializes the logger against a custom [directory] in automated tests.
  @visibleForTesting
  Future<void> initializeForTesting(Directory directory) async {
    await _writeQueue;
    _logDirectory = directory;
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
    }
    _currentLogFile = await _getOrCreateLogFile();
  }

  Future<File> _getOrCreateLogFile() async {
    if (_logDirectory == null) {
      throw StateError('Logger not initialized. Call initialize() first.');
    }

    // Get current log file (latest by modification time)
    final files = _logDirectory!.listSync().whereType<File>().where((f) => f.path.contains(logFileName)).toList();

    // Safely sort by modification time
    files.sort((a, b) {
      try {
        return b.lastModifiedSync().compareTo(a.lastModifiedSync());
      } catch (e) {
        return 0; // Fallback if file is gone
      }
    });

    if (files.isNotEmpty) {
      final latestFile = files.first;
      try {
        if (latestFile.existsSync() && latestFile.lengthSync() < maxLogFileSizeInBytes) {
          return latestFile;
        }
      } catch (e) {
        // If file access fails, proceed to create a new one
      }

      // If we're here, either the latest file is too large or access failed
      if (latestFile.existsSync() && latestFile.lengthSync() >= maxLogFileSizeInBytes) {
        await _rotateLogFiles();
      }
    }

    // Create new log file
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    return File('${_logDirectory!.path}/$logFileName$timestamp$logExtension');
  }

  Future<void> _rotateLogFiles() async {
    if (_logDirectory == null) return;

    final files = _logDirectory!.listSync().whereType<File>().where((f) => f.path.contains(logFileName)).toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));

    // Delete oldest files if we exceed max
    if (files.length >= maxLogFiles) {
      for (int i = maxLogFiles - 1; i < files.length; i++) {
        try {
          await files[i].delete();
        } catch (e) {
          if (kDebugMode) debugPrint('[ProductionErrorLogger] Failed to delete old log file: $e');
        }
      }
    }
  }

  String _formatTimestamp() {
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    String three(int n) => n.toString().padLeft(3, '0');
    return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}.${three(d.millisecond)}';
  }

  Future<void> _appendLogEntry(String entry) async {
    _currentLogFile ??= await _getOrCreateLogFile();

    if (_currentLogFile!.existsSync() && _currentLogFile!.lengthSync() >= maxLogFileSizeInBytes) {
      await _rotateLogFiles();
      _currentLogFile = await _getOrCreateLogFile();
    }

    await _currentLogFile!.writeAsString(entry, mode: FileMode.append, flush: true);
  }

  Future<void> _writeLog(String level, String source, String message, String? stackTrace, Map<String, dynamic>? context) async {
    final timestamp = _formatTimestamp();
    final safeSource = SecretRedactor.redact(source);
    final safeMessage = SecretRedactor.redact(message);
    final safeStack = stackTrace == null ? null : SecretRedactor.redact(stackTrace);
    final safeContext = context == null ? null : SecretRedactor.redactContext(context);
    final buffer = StringBuffer();

    buffer.writeln('[$timestamp] [$level] [$safeSource] $safeMessage');

    if (safeStack != null && safeStack.isNotEmpty) {
      buffer.writeln('StackTrace: $safeStack');
    }

    if (safeContext != null && safeContext.isNotEmpty) {
      buffer.writeln('Context: ${safeContext.toString()}');
    }

    buffer.writeln('---');

    if (isWeb) {
      _memoryLogs.add(buffer.toString());
      while (_memoryLogs.length > maxMemoryLogEntries) {
        _memoryLogs.removeAt(0);
      }
      return;
    }

    try {
      await _appendLogEntry(buffer.toString());
    } catch (e) {
      if (kDebugMode) debugPrint('[ProductionErrorLogger] Failed to write log: $e');
    }
  }

  Future<void> _enqueueWrite(String level, String source, String message, String? stackTrace, Map<String, dynamic>? context) {
    final write = _writeQueue.then((_) => _writeLog(level, source, message, stackTrace, context));
    _writeQueue = write.catchError((Object error, StackTrace stackTrace) {
      if (kDebugMode) debugPrint('[ProductionErrorLogger] Queued log write failed: $error');
    });
    return write;
  }

  Future<void> logError(String source, String message, {String? stackTrace, Map<String, dynamic>? context}) {
    return _enqueueWrite('ERROR', source, message, stackTrace, context);
  }

  Future<void> logWarning(String source, String message, {Map<String, dynamic>? context}) {
    return _enqueueWrite('WARNING', source, message, null, context);
  }

  Future<void> logInfo(String source, String message, {Map<String, dynamic>? context}) {
    return _enqueueWrite('INFO', source, message, null, context);
  }

  @override
  Future<String> readLogs() async {
    if (isWeb) return _memoryLogs.isEmpty ? 'No logs available' : _memoryLogs.join();
    await _writeQueue;

    try {
      _currentLogFile ??= await _getOrCreateLogFile();

      if (_currentLogFile!.existsSync()) {
        return await _currentLogFile!.readAsString();
      }
      return 'No logs available';
    } catch (e) {
      return 'Failed to read logs: $e';
    }
  }

  @override
  Future<List<String>> getAllLogFiles() async {
    if (isWeb) return [];
    await _writeQueue;

    try {
      if (_logDirectory == null) return [];

      final files = _logDirectory!.listSync().whereType<File>().where((f) => p.basename(f.path).startsWith(logFileName)).toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));

      return [for (final file in files) file.path];
    } catch (e) {
      return [];
    }
  }

  @override
  Future<String> readLogFile(String path) async {
    if (isWeb) return readLogs();
    await _writeQueue;

    final directory = _logDirectory;
    if (directory == null) return 'Logger has not been initialized.';

    final directoryPath = p.normalize(p.absolute(directory.path));
    final filePath = p.normalize(p.absolute(path));
    if (!p.isWithin(directoryPath, filePath)) return 'Refused to read a log file outside the application log directory.';

    try {
      final file = File(filePath);
      if (!await file.exists()) return 'Log file no longer exists.';
      return await file.readAsString();
    } catch (e) {
      return 'Failed to read logs: $e';
    }
  }

  @override
  Future<void> clearLogs() async {
    if (isWeb) {
      _memoryLogs.clear();
      return;
    }
    await _writeQueue;

    try {
      if (_logDirectory == null) return;

      final files = _logDirectory!.listSync().whereType<File>().where((f) => f.path.contains(logFileName));

      for (final file in files) {
        await file.delete();
      }

      _currentLogFile = null;
    } catch (e) {
      if (kDebugMode) debugPrint('[ProductionErrorLogger] Failed to clear logs: $e');
    }
  }

  /// Combines every retained log file into one local text export.
  ///
  /// Returns `null` on web or when no persisted logs are available.
  @override
  Future<File?> exportLogs() async {
    if (isWeb) return null;

    try {
      final directory = _logDirectory;
      if (directory == null) return null;
      final files = await getAllLogFiles();
      if (files.isEmpty) return null;

      final exportFile = File(p.join(directory.path, 'app_logs_export_${DateTime.now().millisecondsSinceEpoch}.txt'));
      final sink = exportFile.openWrite();
      try {
        for (final path in files.reversed) {
          sink.writeln('===== ${p.basename(path)} =====');
          await sink.addStream(File(path).openRead());
          sink.writeln();
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      return exportFile;
    } catch (e) {
      if (kDebugMode) debugPrint('[ProductionErrorLogger] Failed to export logs: $e');
      return null;
    }
  }
}
