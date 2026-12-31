import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';
import 'package:path/path.dart' as p;

void main() {
  final logger = ProductionErrorLogger();
  late Directory logDirectory;

  setUp(() async {
    logDirectory = await Directory.systemTemp.createTemp('folio_error_logger_test_');
    await logger.initializeForTesting(logDirectory);
  });

  tearDown(() async {
    if (await logDirectory.exists()) await logDirectory.delete(recursive: true);
  });

  group('ProductionErrorLogger', () {
    test('persists errors sent through the application Log.e facade', () async {
      Log.e('Facade error marker');

      final logs = await logger.readLogs();

      expect(logs, contains('Facade error marker'));
    });

    test('serializes concurrent error writes without losing entries or their order', () async {
      const entryCount = 32;

      await Future.wait([
        for (var index = 0; index < entryCount; index++) logger.logError('ConcurrentTest', 'Concurrent error number [$index]'),
      ]);

      final logs = await logger.readLogs();
      final positions = [for (var index = 0; index < entryCount; index++) logs.indexOf('Concurrent error number [$index]')];

      expect(positions, everyElement(isNonNegative));
      expect(positions, orderedEquals([...positions]..sort()));
    });

    test('lists archived logs by modification time and reads a selected file', () async {
      await logger.logError('CurrentSession', 'current session error');
      final currentPath = (await logger.getAllLogFiles()).single;
      final archivedPath = p.join(logDirectory.path, '${ProductionErrorLogger.logFileName}_archived${ProductionErrorLogger.logExtension}');
      final archivedFile = File(archivedPath);
      await archivedFile.writeAsString('archived session error');
      await archivedFile.setLastModified(DateTime.now().subtract(const Duration(days: 1)));

      final files = await logger.getAllLogFiles();
      final archivedContents = await logger.readLogFile(archivedPath);

      expect(files, [currentPath, archivedPath]);
      expect(archivedContents, contains('archived session error'));
    });

    test('refuses to read a log path outside the application log directory', () async {
      final outsideDirectory = await Directory.systemTemp.createTemp('folio_error_logger_outside_');
      addTearDown(() async {
        if (await outsideDirectory.exists()) await outsideDirectory.delete(recursive: true);
      });
      final outsideFile = File(p.join(outsideDirectory.path, 'private.txt'));
      await outsideFile.writeAsString('outside application logs');

      final contents = await logger.readLogFile(outsideFile.path);

      expect(contents, startsWith('Refused to read a log file outside'));
      expect(contents, isNot(contains('outside application logs')));
    });

    test('exports every retained session without treating the export as a log session', () async {
      await logger.logError('CurrentSession', 'current session export marker');
      final archivedPath = p.join(logDirectory.path, '${ProductionErrorLogger.logFileName}_archived${ProductionErrorLogger.logExtension}');
      final archivedFile = File(archivedPath);
      await archivedFile.writeAsString('archived session export marker');
      await archivedFile.setLastModified(DateTime.now().subtract(const Duration(days: 1)));

      final export = await logger.exportLogs();
      final contents = await export!.readAsString();
      final retainedFiles = await logger.getAllLogFiles();

      expect(contents, contains('archived session export marker'));
      expect(contents, contains('current session export marker'));
      expect(retainedFiles, isNot(contains(export.path)));
    });

    test('clears all retained sessions and accepts new errors afterward', () async {
      await logger.logError('ClearTest', 'error before clearing');

      await logger.clearLogs();
      final filesAfterClear = await logger.getAllLogFiles();
      final logsAfterClear = await logger.readLogs();

      expect(filesAfterClear, isEmpty);
      expect(logsAfterClear, 'No logs available');

      await logger.logError('ClearTest', 'error after clearing');
      final logsAfterWritingAgain = await logger.readLogs();

      expect(logsAfterWritingAgain, contains('error after clearing'));
      expect(logsAfterWritingAgain, isNot(contains('error before clearing')));
    });

    test('migrates legacy desktop Documents/app_logs into app support storage and cleans up Documents', () async {
      final root = await Directory.systemTemp.createTemp('folio_log_migration_test_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final supportDir = Directory(p.join(root.path, 'app_support'));
      final docsDir = Directory(p.join(root.path, 'documents'));
      final legacyLogsDir = Directory(p.join(docsDir.path, ProductionErrorLogger.logDirName));
      await legacyLogsDir.create(recursive: true);
      final legacyLogFile = File(
        p.join(legacyLogsDir.path, '${ProductionErrorLogger.logFileName}12345${ProductionErrorLogger.logExtension}'),
      );
      await legacyLogFile.writeAsString('[legacy] previous session error\n');

      await logger.initialize(
        isDesktopOverride: true,
        supportDirProvider: () async => supportDir,
        documentsDirProvider: () async => docsDir,
      );

      final migratedFiles = await logger.getAllLogFiles();
      expect(migratedFiles, hasLength(1));
      expect(p.dirname(migratedFiles.single), p.join(supportDir.path, ProductionErrorLogger.logDirName));
      expect(await logger.readLogs(), contains('previous session error'));
      expect(await legacyLogsDir.exists(), isFalse);
    });
  });
}
