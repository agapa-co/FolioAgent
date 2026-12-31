import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Enforces Clean Architecture dependency boundary rules:
/// 1. Pure-Dart domain models, locators, errors, search & platform contracts
///    must never import UI, IO, database, or HTTP libraries.
/// 2. Indexing, parser, and search services must never depend on AI agent
///    modules or Flutter UI.
void main() {
  final pureDomainRoots = [
    Directory('lib/domain/common'),
    Directory('lib/domain/documents'),
    Directory('lib/domain/knowledge'),
    Directory('lib/domain/models'),
    Directory('lib/domain/ai'),
    Directory('lib/domain/platform'),
    Directory('lib/domain/search'),
    Directory('lib/domain/sync'),
    Directory('lib/domain/updates'),
  ];
  final pureDomainFiles = [File('lib/domain/errors.dart')];

  final forbiddenDomainImport = RegExp(
    r'''^\s*import\s+['"](?:package:(?:flutter|drift|dio|file_selector|shared_preferences|path_provider|folio_rust)|dart:(?:io|ui|html|ffi))''',
  );

  final searchAndIndexingRoots = [Directory('lib/services/parsers'), Directory('lib/services/indexing'), Directory('lib/services/search')];

  final forbiddenSearchImport = RegExp(
    r'''^\s*import\s+['"](?:package:flutter/|package:folio_agent/services/ai/|package:folio_agent/application/)''',
  );

  test('pure-Dart domain directories contain zero Flutter, dart:io, Drift, or Dio imports', () {
    final files = <File>[
      ...pureDomainFiles.where((f) => f.existsSync()),
      for (final dir in pureDomainRoots)
        if (dir.existsSync()) ...dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')),
    ];

    expect(files, isNotEmpty);

    final violations = <String>[];
    for (final file in files) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (forbiddenDomainImport.hasMatch(lines[i])) {
          violations.add('${file.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }

    expect(violations, isEmpty, reason: 'Domain boundary violations detected:\n${violations.join('\n')}');
  });

  test('parsers, indexing, and search services never depend on Flutter UI or AI agent modules', () {
    final files = <File>[
      for (final dir in searchAndIndexingRoots)
        if (dir.existsSync()) ...dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')),
    ];

    expect(files, isNotEmpty);

    final violations = <String>[];
    for (final file in files) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (forbiddenSearchImport.hasMatch(lines[i])) {
          violations.add('${file.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }

    expect(violations, isEmpty, reason: 'Search/indexing isolation violations detected:\n${violations.join('\n')}');
  });
}
