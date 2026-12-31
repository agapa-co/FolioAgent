import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/search/search_providers.dart';
import 'package:folio_agent/services/mcp/local_mcp_server.dart';

/// Immutable UI state for the strictly read-only, opt-in `127.0.0.1` loopback MCP server.
class LocalMcpState {
  static const int defaultPort = 48422;

  final bool isRunning;
  final bool isBusy;
  final int preferredPort;
  final int? boundPort;

  const LocalMcpState({this.isRunning = false, this.isBusy = false, this.preferredPort = defaultPort, this.boundPort});

  String? get endpointUrl => (isRunning && boundPort != null) ? 'http://127.0.0.1:$boundPort/mcp' : null;

  LocalMcpState copyWith({bool? isRunning, bool? isBusy, int? preferredPort, int? boundPort, bool clearBoundPort = false}) {
    return LocalMcpState(
      isRunning: isRunning ?? this.isRunning,
      isBusy: isBusy ?? this.isBusy,
      preferredPort: preferredPort ?? this.preferredPort,
      boundPort: clearBoundPort ? null : (boundPort ?? this.boundPort),
    );
  }
}

/// Controller for FolioAgent's strictly read-only, default-off local MCP server
/// (`127.0.0.1` loopback HTTP/JSON-RPC with OS-keyring bearer authentication).
///
/// Never binds any socket or touches `ISecureStorage` on startup.
class LocalMcpController extends Notifier<LocalMcpState> {
  static const String portStorageKey = 'local_mcp_preferred_port_v1';

  LocalMcpServer? _server;
  String? _activeToken;
  bool _mutatedLocally = false;
  Future<void>? _loadFuture;

  @override
  LocalMcpState build() {
    _server = null;
    _activeToken = null;
    _mutatedLocally = false;
    ref.onDispose(() {
      final server = _server;
      _server = null;
      if (server != null) {
        unawaited(server.stopLoopbackHttp());
      }
    });
    _loadFuture = _loadPreferredPort();
    return const LocalMcpState();
  }

  Future<void> ensureLoaded() async {
    final pending = _loadFuture;
    if (pending != null) await pending;
  }

  Future<void> _loadPreferredPort() async {
    try {
      final raw = await ref.read(sharedPreferencesServiceProvider).getData(portStorageKey);
      if (!ref.mounted || _mutatedLocally || raw == null) return;
      final parsed = int.tryParse(raw.trim());
      if (parsed != null && parsed >= 0 && parsed <= 65535) {
        state = state.copyWith(preferredPort: parsed);
      }
    } catch (_) {}
  }

  LocalMcpServer _ensureServerInstance() {
    return _server ??= LocalMcpServer(
      searchEngine: ref.read(hybridSearchEngineProvider),
      documentRepository: ref.read(documentRepositoryProvider),
      folderRepository: ref.read(folderRepositoryProvider),
      knowledgeRepository: ref.read(knowledgeRepositoryProvider),
      secureStorage: ref.read(secureStorageProvider),
    );
  }

  Future<void> setPreferredPort(int port) async {
    if (port < 0 || port > 65535) {
      throw const UserFacingException('Port must be between 0 (auto) and 65535.');
    }
    _mutatedLocally = true;
    state = state.copyWith(preferredPort: port);
    try {
      await ref.read(sharedPreferencesServiceProvider).saveData(portStorageKey, '$port');
    } catch (_) {}
    if (state.isRunning) {
      await stopServer();
      await startServer(port: port);
    }
  }

  /// Starts the opt-in `127.0.0.1` loopback MCP HTTP server.
  Future<({int port, String bearerToken})> startServer({int? port}) async {
    await ensureLoaded();
    if (state.isBusy) {
      return (port: state.boundPort ?? 0, bearerToken: _activeToken ?? '');
    }
    state = state.copyWith(isBusy: true);
    try {
      final server = _ensureServerInstance();
      final requestedPort = port ?? state.preferredPort;
      final ({int port, String bearerToken}) started;
      try {
        started = await server.startLoopbackHttp(port: requestedPort);
      } on SocketException catch (e) {
        throw UserFacingException(
          'Could not start local MCP server on 127.0.0.1:$requestedPort (${e.message}). '
          'Try a different port or set 0 for an automatic port.',
        );
      }
      _activeToken = started.bearerToken;
      if (ref.mounted) {
        state = state.copyWith(isRunning: true, isBusy: false, boundPort: started.port);
      }
      return started;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(isBusy: false);
      }
      if (e is UserFacingException) rethrow;
      throw UserFacingException('Could not start local MCP server: $e');
    }
  }

  /// Stops the loopback MCP HTTP server immediately.
  Future<void> stopServer() async {
    final server = _server;
    if (ref.mounted) {
      state = state.copyWith(isRunning: false, clearBoundPort: true);
    }
    if (server != null) {
      await server.stopLoopbackHttp();
    }
  }

  /// Reads (or rotates) the 256-bit bearer token persisted in OS-native `ISecureStorage`.
  Future<String> getOrRotateBearerToken({bool rotate = false}) async {
    final server = _ensureServerInstance();
    try {
      final token = await server.getOrCreateBearerToken(rotate: rotate);
      _activeToken = token;
      if (rotate && state.isRunning) {
        final activePort = state.boundPort ?? state.preferredPort;
        await stopServer();
        await startServer(port: activePort);
      }
      return token;
    } catch (e) {
      if (e is UserFacingException) rethrow;
      throw UserFacingException('Could not access MCP bearer token in OS keyring: $e');
    }
  }

  /// Builds a ready-to-paste client MCP configuration JSON block.
  Future<String> buildClientConfigJson({bool includeBearerToken = false}) async {
    final url = state.endpointUrl ?? 'http://127.0.0.1:${state.preferredPort == 0 ? LocalMcpState.defaultPort : state.preferredPort}/mcp';
    final token = includeBearerToken ? await getOrRotateBearerToken() : '<PASTE_FOLIO_MCP_BEARER_TOKEN>';
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'folio-agent': {
          'url': url,
          'headers': {'Authorization': 'Bearer $token'},
          'readOnly': true,
        },
      },
    });
  }
}

final localMcpControllerProvider = NotifierProvider<LocalMcpController, LocalMcpState>(LocalMcpController.new);
