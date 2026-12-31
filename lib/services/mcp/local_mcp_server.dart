import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/search/search.dart';

/// Strictly read-only, default-off local Model Context Protocol (MCP) server
/// supporting `--mcp-stdio` and authenticated `127.0.0.1` loopback HTTP/SSE
///.
///
/// Security invariants:
/// - Disabled by default; never binds any socket unless explicitly started.
/// - Loopback HTTP binds strictly to `InternetAddress.loopbackIPv4` (`127.0.0.1`)
/// and requires a constant-time verified bearer token persisted in OS keyring (`ISecureStorage`).
/// - Exposes ONLY 5 audited read-only tools: `search_documents`, `get_document_outline`,
/// `get_document_content`, `search_annotations`, `get_library_stats`.
/// Zero destructive or filesystem-write tools exist on this surface.
class LocalMcpServer {
  static const String tokenStorageKey = 'folio_mcp_loopback_bearer_token';
  static const String protocolVersion = '2024-11-05';

  static const Set<String> readOnlyAllowedTools = {
    'search_documents',
    'get_document_outline',
    'get_document_content',
    'search_annotations',
    'get_library_stats',
  };

  final IHybridSearchEngine _searchEngine;
  final IDocumentRepository _documentRepository;
  final IFolderRepository _folderRepository;
  final IKnowledgeRepository _knowledgeRepository;
  final ISecureStorage? _secureStorage;

  HttpServer? _httpServer;
  String? _activeBearerToken;

  LocalMcpServer({
    required IHybridSearchEngine searchEngine,
    required IDocumentRepository documentRepository,
    required IFolderRepository folderRepository,
    required IKnowledgeRepository knowledgeRepository,
    ISecureStorage? secureStorage,
  }) : _searchEngine = searchEngine,
       _documentRepository = documentRepository,
       _folderRepository = folderRepository,
       _knowledgeRepository = knowledgeRepository,
       _secureStorage = secureStorage;

  bool get isHttpRunning => _httpServer != null;
  int? get boundPort => _httpServer?.port;

  /// Loads or generates a 256-bit hex bearer token in the OS keyring.
  Future<String> getOrCreateBearerToken({bool rotate = false}) async {
    if (!rotate && _secureStorage != null) {
      final existing = await _secureStorage.readSecret(key: tokenStorageKey);
      if (existing != null && existing.trim().length >= 32) {
        _activeBearerToken = existing.trim();
        return _activeBearerToken!;
      }
    }
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    final token = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _activeBearerToken = token;
    if (_secureStorage != null) {
      await _secureStorage.writeSecret(key: tokenStorageKey, value: token);
    }
    return token;
  }

  /// Starts the opt-in `127.0.0.1` loopback HTTP JSON-RPC / SSE endpoint.
  Future<({int port, String bearerToken})> startLoopbackHttp({int port = 0}) async {
    await stopLoopbackHttp();
    final token = await getOrCreateBearerToken();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _httpServer = server;
    unawaited(_serveHttp(server, token));
    return (port: server.port, bearerToken: token);
  }

  Future<void> stopLoopbackHttp() async {
    final existing = _httpServer;
    _httpServer = null;
    if (existing != null) {
      await existing.close(force: true);
    }
  }

  Future<void> _serveHttp(HttpServer server, String expectedToken) async {
    await for (final req in server) {
      try {
        final authHeader = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
        if (!_isValidBearer(authHeader, expectedToken)) {
          req.response
            ..statusCode = HttpStatus.unauthorized
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'Unauthorized: valid FolioAgent bearer token required.'}));
          await req.response.close();
          continue;
        }

        if (req.method == 'GET' && req.uri.path == '/health') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'status': 'ok', 'readOnly': true, 'tools': readOnlyAllowedTools.toList()..sort()}));
          await req.response.close();
          continue;
        }

        if (req.method == 'POST' && (req.uri.path == '/mcp' || req.uri.path == '/')) {
          final rawBody = await utf8.decoder.bind(req).join();
          final responsePayload = await handleJsonRpcLine(rawBody);
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(responsePayload));
          await req.response.close();
          continue;
        }

        req.response
          ..statusCode = HttpStatus.notFound
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'error': 'Not found'}));
        await req.response.close();
      } catch (e) {
        try {
          req.response
            ..statusCode = HttpStatus.internalServerError
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'Internal server error'}));
          await req.response.close();
        } catch (_) {}
      }
    }
  }

  /// Runs the line-delimited JSON-RPC 2.0 `--mcp-stdio` transport loop.
  Future<void> serveStdio({Stream<String>? inputLines, void Function(String line)? writeLine}) async {
    final lines = inputLines ?? stdin.transform(utf8.decoder).transform(const LineSplitter());
    final emit = writeLine ?? stdout.writeln;
    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final response = await handleJsonRpcLine(line);
      if (response != null) {
        emit(jsonEncode(response));
      }
    }
  }

  /// Processes a single MCP JSON-RPC 2.0 message and returns the JSON-RPC response map.
  Future<Map<String, Object?>?> handleJsonRpcLine(String rawJson) async {
    Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return _jsonRpcError(null, -32700, 'Parse error');
    }
    if (decoded is! Map<String, dynamic>) {
      return _jsonRpcError(null, -32600, 'Invalid Request');
    }

    final id = decoded['id'];
    final method = decoded['method']?.toString() ?? '';
    final params = decoded['params'] is Map<String, dynamic> ? decoded['params'] as Map<String, dynamic> : const <String, dynamic>{};

    switch (method) {
      case 'initialize':
        return _jsonRpcResult(id, {
          'protocolVersion': protocolVersion,
          'serverInfo': {'name': 'folioagent-local-mcp', 'version': '0.5.0'},
          'capabilities': {
            'tools': {'listChanged': false},
          },
        });
      case 'notifications/initialized':
        return null;
      case 'ping':
        return _jsonRpcResult(id, const <String, Object?>{});
      case 'tools/list':
        return _jsonRpcResult(id, {'tools': _toolDefinitions});
      case 'tools/call':
        final toolName = params['name']?.toString().trim() ?? '';
        final args = params['arguments'] is Map<String, dynamic> ? params['arguments'] as Map<String, dynamic> : const <String, dynamic>{};
        if (!readOnlyAllowedTools.contains(toolName)) {
          return _jsonRpcError(id, -32601, 'Tool "$toolName" is forbidden or not registered on FolioAgent read-only MCP.');
        }
        try {
          final resultData = await _executeReadOnlyTool(toolName, args);
          return _jsonRpcResult(id, {
            'content': [
              {'type': 'text', 'text': jsonEncode(resultData)},
            ],
            'isError': false,
          });
        } catch (e) {
          return _jsonRpcResult(id, {
            'content': [
              {'type': 'text', 'text': 'Error: $e'},
            ],
            'isError': true,
          });
        }
      default:
        return _jsonRpcError(id, -32601, 'Method not found: $method');
    }
  }

  Future<Map<String, Object?>> _executeReadOnlyTool(String toolName, Map<String, dynamic> args) async {
    switch (toolName) {
      case 'search_documents':
        final query = args['query']?.toString().trim() ?? '';
        final limit = ((args['limit'] as num?)?.toInt() ?? 10).clamp(1, 50);
        final res = await _searchEngine.search(
          SearchQuery(
            rawText: query,
            mode: SearchMode.hybrid,
            filter: SearchFilter(limit: limit),
          ),
        );
        return {
          'query': query,
          'totalMatches': res.totalMatches,
          'hits': [
            for (final h in res.hits.take(limit))
              {
                'document_id': h.documentId,
                'file_name': h.fileName,
                'folder': h.folderName,
                'location': h.anchor.displayLabel,
                'excerpt': h.excerpt,
                'score': h.score,
              },
          ],
        };
      case 'get_document_outline':
        final docId = _validateId(args['document_id']?.toString() ?? '');
        final doc = await _documentRepository.getDocumentById(docId);
        if (doc == null) throw ArgumentError('Document not found: $docId');
        final chunks = await _documentRepository.getDocumentChunks(docId);
        final seen = <String>{};
        final headings = <Map<String, Object?>>[];
        for (final c in chunks) {
          final h = c.heading?.trim() ?? '';
          if (h.isNotEmpty && seen.add(h)) {
            headings.add({'heading': h, 'chunk_index': c.chunkIndex, if (c.pageNumber != null) 'page': c.pageNumber});
          }
        }
        return {'document_id': doc.id, 'file_name': doc.fileName, 'total_chunks': chunks.length, 'outline': headings};
      case 'get_document_content':
        final docId = _validateId(args['document_id']?.toString() ?? '');
        final doc = await _documentRepository.getDocumentById(docId);
        if (doc == null) throw ArgumentError('Document not found: $docId');
        final startChunk = ((args['start_chunk'] as num?)?.toInt() ?? 0).clamp(0, 100000);
        final maxChunks = ((args['max_chunks'] as num?)?.toInt() ?? 10).clamp(1, 30);
        final chunks = await _documentRepository.getDocumentChunks(docId);
        final slice = chunks.skip(startChunk).take(maxChunks).toList();
        return {
          'document_id': doc.id,
          'file_name': doc.fileName,
          'total_chunks': chunks.length,
          'chunks': [
            for (final c in slice) {'chunk_index': c.chunkIndex, 'heading': c.heading, 'page': c.pageNumber, 'text': c.extractedText},
          ],
        };
      case 'search_annotations':
        final query = args['query']?.toString().trim() ?? '';
        final limit = ((args['limit'] as num?)?.toInt() ?? 20).clamp(1, 50);
        final hits = query.isEmpty
            ? [
                for (final a in await _knowledgeRepository.getAllAnnotations(limit: limit))
                  AnnotationSearchHit(annotation: a, documentFileName: a.documentId, folderName: ''),
              ]
            : await _knowledgeRepository.searchAnnotations(query, limit: limit);
        return {
          'count': hits.length,
          'annotations': [
            for (final h in hits)
              {
                'id': h.annotation.id,
                'document_id': h.annotation.documentId,
                'file_name': h.documentFileName,
                'quote': h.annotation.quoteText,
                'note': h.annotation.noteMarkdown,
                'location': h.annotation.anchor.displayLabel,
              },
          ],
        };
      case 'get_library_stats':
        final stats = await _documentRepository.getLibraryStats();
        final folders = await _folderRepository.getFolders();
        final tags = await _knowledgeRepository.getTags();
        final collections = await _knowledgeRepository.getCollections();
        return {
          'total_documents': stats.totalDocuments,
          'indexed_documents': stats.indexedDocuments,
          'total_size_bytes': stats.totalSizeBytes,
          'folders': folders.length,
          'tags': tags.length,
          'collections': collections.length,
        };
      default:
        throw UnsupportedError('Read-only MCP refused tool "$toolName".');
    }
  }

  static String _validateId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.contains('..') || trimmed.contains('/') || trimmed.contains(r'\')) {
      throw ArgumentError('Invalid document_id.');
    }
    return trimmed;
  }

  static bool _isValidBearer(String authHeader, String expected) {
    const prefix = 'Bearer ';
    if (!authHeader.startsWith(prefix)) return false;
    final provided = authHeader.substring(prefix.length).trim();
    if (provided.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= provided.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }

  static Map<String, Object?> _jsonRpcResult(Object? id, Object? result) => {'jsonrpc': '2.0', 'id': id, 'result': result};

  static Map<String, Object?> _jsonRpcError(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };

  static const List<Map<String, Object?>> _toolDefinitions = [
    {
      'name': 'search_documents',
      'description': 'Run offline hybrid/DSL search across FolioAgent indexed documents (read-only).',
      'inputSchema': {
        'type': 'object',
        'required': ['query'],
        'properties': {
          'query': {'type': 'string'},
          'limit': {'type': 'integer', 'default': 10},
        },
      },
    },
    {
      'name': 'get_document_outline',
      'description': 'Retrieve section headings and chunk counts for an indexed document (read-only).',
      'inputSchema': {
        'type': 'object',
        'required': ['document_id'],
        'properties': {
          'document_id': {'type': 'string'},
        },
      },
    },
    {
      'name': 'get_document_content',
      'description': 'Read indexed text chunks of a document by chunk range (read-only).',
      'inputSchema': {
        'type': 'object',
        'required': ['document_id'],
        'properties': {
          'document_id': {'type': 'string'},
          'start_chunk': {'type': 'integer', 'default': 0},
          'max_chunks': {'type': 'integer', 'default': 10},
        },
      },
    },
    {
      'name': 'search_annotations',
      'description': 'Search the user\'s saved highlights and Markdown notes via annotations_fts (read-only).',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'query': {'type': 'string'},
          'limit': {'type': 'integer', 'default': 20},
        },
      },
    },
    {
      'name': 'get_library_stats',
      'description': 'Return local indexed library counts for documents, chunks, folders, tags, and collections (read-only).',
      'inputSchema': {'type': 'object', 'properties': {}},
    },
  ];
}
