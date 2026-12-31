import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/feedback/app_error_handler.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_knowledge_repository.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/mcp/headless_cli_runner.dart';
import 'package:folio_agent/services/platform/common/portable_mode_service.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';
import 'package:folio_agent/services/search/keyword/fts_keyword_search_engine.dart';
import 'package:folio_agent/services/search/hybrid_search_engine.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';
import 'package:pdfrx/pdfrx.dart';

void main(List<String> args) {
  // Dispatch CLI subcommands headlessly without mounting the Flutter UI tree.
  final headlessCmd = HeadlessCliRunner.parseArgs(args);
  if (headlessCmd != null) {
    runZonedGuarded(() => _runHeadless(args, headlessCmd), handleUncaughtError);
    return;
  }
  runZonedGuarded(() => _bootstrap(args), handleUncaughtError);
}

Future<void> _runHeadless(List<String> args, HeadlessCommand command) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Resolve portable data root before opening SQLite so CLI queries target the active vault.
  await PortableModeService.initialize(executableArguments: args);
  final db = FolioDatabase();
  try {
    final docRepo = DriftDocumentRepository(db);
    final folderRepo = DriftFolderRepository(db);
    final knowledgeRepo = DriftKnowledgeRepository(db);
    final embRepo = DriftEmbeddingRepository(db);
    final search = HybridSearchEngine(
      keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
      chunksDao: db.chunksDao,
      vectorIndex: InMemoryVectorIndex(embeddingRepository: embRepo),
      embeddingProviderResolver: () => null,
    );
    final output = await HeadlessCliRunner.execute(
      command: command,
      searchEngine: search,
      documentRepository: docRepo,
      folderRepository: folderRepo,
      knowledgeRepository: knowledgeRepo,
    );
    if (output.isNotEmpty) {
      stdout.writeln(output);
    }
  } finally {
    await db.close();
  }
  exit(0);
}

Future<void> _bootstrap(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // Install redacted file-backed crash logging before any platform or DB calls.
  final errorLogger = ProductionErrorLogger();
  await errorLogger.initialize();
  installFlutterErrorHandler(errorLogger);

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Must run before Globals.init() so portable settings.json overrides OS preferences.
  await PortableModeService.initialize(executableArguments: args);

  await Globals.init();

  // Eagerly warm PDFium where supported; failures degrade gracefully to lazy init on first PDF open.
  try {
    await pdfrxFlutterInitialize();
  } catch (e) {
    Log.w('PDFium runtime initialization deferred: $e');
  }

  if (isWeb) {
    usePathUrlStrategy();
  }

  runApp(ProviderScope(observers: [AppProviderErrorObserver()], child: const App()));
}
