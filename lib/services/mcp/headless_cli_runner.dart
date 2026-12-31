import 'dart:convert';

import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/mcp/local_mcp_server.dart';

/// Parsed headless invocation request for CLI / MCP stdio mode.
sealed class HeadlessCommand {
  const HeadlessCommand();
}

final class HeadlessMcpStdioCommand extends HeadlessCommand {
  const HeadlessMcpStdioCommand();
}

final class HeadlessCliSearchCommand extends HeadlessCommand {
  final String query;
  final Set<String> fileTypes;
  final int limit;
  final bool jsonOutput;

  const HeadlessCliSearchCommand({required this.query, this.fileTypes = const {}, this.limit = 20, this.jsonOutput = false});
}

final class HeadlessCliStatsCommand extends HeadlessCommand {
  final bool jsonOutput;

  const HeadlessCliStatsCommand({this.jsonOutput = false});
}

/// Parses and executes headless CLI & `--mcp-stdio` invocations without launching Flutter GUI.
class HeadlessCliRunner {
  /// Returns a [HeadlessCommand] if [args] request `--mcp-stdio`, `--cli <subcommand>`,
  /// or shorthand `search ...` / `stats` invocations, otherwise `null`.
  static HeadlessCommand? parseArgs(List<String> args) {
    if (args.contains('--mcp-stdio')) {
      return const HeadlessMcpStdioCommand();
    }
    final String sub;
    final List<String> rest;
    final cliIdx = args.indexOf('--cli');
    if (cliIdx >= 0) {
      if (cliIdx + 1 >= args.length) return null;
      sub = args[cliIdx + 1].toLowerCase();
      rest = args.sublist(cliIdx + 2);
    } else if (args.isNotEmpty && (args.first.toLowerCase() == 'search' || args.first.toLowerCase() == 'stats')) {
      sub = args.first.toLowerCase();
      rest = args.sublist(1);
    } else {
      return null;
    }
    final jsonOut = rest.contains('--json');

    if (sub == 'stats') {
      return HeadlessCliStatsCommand(jsonOutput: jsonOut);
    }

    if (sub == 'search') {
      final types = <String>{};
      var limit = 20;
      final queryParts = <String>[];

      for (var i = 0; i < rest.length; i++) {
        final token = rest[i];
        if (token == '--json') continue;
        if (token == '--type' && i + 1 < rest.length) {
          types.addAll(rest[++i].split(',').map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty));
          continue;
        }
        if (token == '--limit' && i + 1 < rest.length) {
          limit = (int.tryParse(rest[++i]) ?? 20).clamp(1, 200);
          continue;
        }
        queryParts.add(token);
      }
      return HeadlessCliSearchCommand(query: queryParts.join(' ').trim(), fileTypes: types, limit: limit, jsonOutput: jsonOut);
    }
    return null;
  }

  /// Executes [command] and returns the formatted stdout string (or streams stdio for MCP).
  static Future<String> execute({
    required HeadlessCommand command,
    required IHybridSearchEngine searchEngine,
    required IDocumentRepository documentRepository,
    required IFolderRepository folderRepository,
    required IKnowledgeRepository knowledgeRepository,
  }) async {
    switch (command) {
      case HeadlessMcpStdioCommand():
        final server = LocalMcpServer(
          searchEngine: searchEngine,
          documentRepository: documentRepository,
          folderRepository: folderRepository,
          knowledgeRepository: knowledgeRepository,
        );
        await server.serveStdio();
        return '';
      case HeadlessCliStatsCommand(:final jsonOutput):
        final stats = await documentRepository.getLibraryStats();
        final folders = await folderRepository.getFolders();
        final payload = {
          'totalDocuments': stats.totalDocuments,
          'indexedDocuments': stats.indexedDocuments,
          'totalSizeBytes': stats.totalSizeBytes,
          'folders': folders.length,
        };
        if (jsonOutput) return jsonEncode(payload);
        return 'Documents: ${stats.totalDocuments} (indexed: ${stats.indexedDocuments}), Size: ${stats.totalSizeBytes} bytes, Folders: ${folders.length}';
      case HeadlessCliSearchCommand(:final query, :final fileTypes, :final limit, :final jsonOutput):
        final result = await searchEngine.search(
          SearchQuery(
            rawText: query,
            mode: SearchMode.hybrid,
            filter: SearchFilter(fileTypes: fileTypes, limit: limit),
          ),
        );
        if (jsonOutput) {
          return jsonEncode({
            'query': query,
            'totalMatches': result.totalMatches,
            'elapsedMs': result.elapsed.inMilliseconds,
            'hits': [
              for (final h in result.hits)
                {
                  'documentId': h.documentId,
                  'fileName': h.fileName,
                  'folderName': h.folderName,
                  'location': h.anchor.displayLabel,
                  'excerpt': h.excerpt,
                  'score': h.score,
                },
            ],
          });
        }
        final buf = StringBuffer();
        for (final h in result.hits) {
          buf.writeln('${h.fileName} (${h.anchor.displayLabel}) — ${h.excerpt}');
        }
        return buf.toString().trimRight();
    }
  }
}
