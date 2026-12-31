import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';
import 'package:folio_agent/services/logging/secret_redactor.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _InMemorySecureStorage implements ISecureStorage {
  final Map<String, String> _values = {};

  @override
  String get backendName => 'In-Memory Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async =>
      const SecureStorageStatus(isAvailable: true, backendName: 'In-Memory Test Keyring');

  @override
  Future<bool> containsSecret({required String key}) async => _values.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => _values.clear();

  @override
  Future<void> deleteSecret({required String key}) async => _values.remove(key);

  @override
  Future<String?> readSecret({required String key}) async => _values[key];

  @override
  Future<void> writeSecret({required String key, required String value}) async => _values[key] = value;
}

class _FakeOcrEngine implements IOcrEngine {
  @override
  String get engineName => 'FakeOcr';

  @override
  Future<OcrEngineStatus> getStatus() async => const OcrEngineStatus(isAvailable: false, engineName: 'FakeOcr');

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async => const [];

  @override
  Future<void> dispose() async {}

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    return const OcrResult(fullText: '', blocks: [], engineName: 'FakeOcr', languageCode: 'eng', imageWidth: 1, imageHeight: 1);
  }
}

class _RecordingPdfRenderer implements IDocumentRenderer {
  String? openedFilePath;
  bool openedFromBytes = false;

  @override
  String get engineName => 'RecordingPdfRenderer';

  @override
  bool supportsFormat({required String fileName, required String mimeType}) => fileName.toLowerCase().endsWith('.pdf');

  @override
  Future<IDocumentRenderSession> openPdfBytes({required Uint8List bytes, required String sourceName, String? password}) async {
    openedFromBytes = true;
    return _StubPdfSession();
  }

  @override
  Future<IDocumentRenderSession> openPdfFile({required String filePath, String? password}) async {
    openedFilePath = filePath;
    return _StubPdfSession();
  }
}

class _StubPdfSession implements IDocumentRenderSession {
  @override
  final RenderedDocumentMetadata metadata = const RenderedDocumentMetadata(pageCount: 1, title: 'Large Native PDF');

  @override
  Future<void> dispose() async {}

  @override
  Future<String> extractPageText(int pageNumber) async => 'Page $pageNumber extracted via streaming file path without 250 MB RAM copy.';

  @override
  Future<RenderedPageTextLayout> extractPageTextLayout(int pageNumber) async =>
      RenderedPageTextLayout(fullText: await extractPageText(pageNumber), hasEmbeddedImagesHint: false);

  @override
  Future<RenderedPageSize> getPageSize(int pageNumber) async => RenderedPageSize(pageNumber: pageNumber, width: 612, height: 792);

  @override
  Future<RenderedPageBitmap> renderPage(int pageNumber, {double scale = 1.5}) async {
    return RenderedPageBitmap(pageNumber: pageNumber, width: 1, height: 1, bgraPixels: Uint8List(4));
  }

  @override
  Future<List<RenderedTextMatch>> searchText(String query, {bool caseSensitive = false}) async => const [];
}

class _CustomStubProvider implements IStreamingResponseProvider {
  @override
  final String providerId;
  @override
  final AiProviderType providerType;
  @override
  final String displayName;
  @override
  final bool isExternal;

  _CustomStubProvider({required this.providerId, required this.providerType, required this.displayName, required this.isExternal});

  @override
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async {
    return ChatCompletionResponse(content: 'custom-ok', modelId: request.modelId);
  }

  @override
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async* {
    yield const ChatStreamEvent(textDelta: 'custom-ok');
    yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
  }

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async => const [DiscoveredModel(id: 'custom-1')];

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async =>
      const ProviderConnectionTestResult(isConnected: true, message: 'ok');

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Unbounded large-file indexing support & streaming native PDF path', () {
    const legacy250Mb = 250 * 1024 * 1024;

    test('all document parsers default to unbounded indexing while archive guards keep default caps', () {
      expect(DocumentParseInput.unlimitedMaxBytes, 0);
      expect(DocumentParseInput.defaultMaxBytes, legacy250Mb);
      expect(DocumentParseInput.defaultRichDocumentMaxBytes, legacy250Mb);
      expect(SafeZipArchive.defaultMaxTotalDecompressedBytes, legacy250Mb);
      expect(DocxDocumentParser.defaultMaxTotalDecompressedBytes, legacy250Mb);

      final parsers = <IDocumentParser>[
        const TxtDocumentParser(),
        const MarkdownDocumentParser(),
        const CsvDocumentParser(),
        const PdfDocumentParser(),
        const DocxDocumentParser(),
        const XlsxDocumentParser(),
        const PptxDocumentParser(),
        const EpubDocumentParser(),
        ImageOcrDocumentParser(ocrEngine: _FakeOcrEngine()),
      ];
      for (final parser in parsers) {
        expect(
          parser.maxFileBytes,
          DocumentParseInput.unlimitedMaxBytes,
          reason: '${parser.id} should allow unbounded file sizes by default',
        );
      }
    });

    test('worker indexes > 250 MB files by default, respects explicit maxFileBytesOverride, and streams native desktop PDFs', () async {
      final tempDir = await Directory.systemTemp.createTemp('folio_250mb_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final pdfFile = File(p.join(tempDir.path, 'large_manual.pdf'));
      await pdfFile.writeAsBytes(utf8.encode('%PDF-1.7\n% minimal header fixture for streaming worker test\n%%EOF'));

      final recordingRenderer = _RecordingPdfRenderer();
      final registry = DocumentParserRegistry([PdfDocumentParser(renderer: recordingRenderer)]);
      final worker = DocumentExtractionWorker(parserRegistry: registry, useIsolate: false);
      final fs = DesktopFileSystemAdapter();

      final normalDoc = IndexedDocument(
        id: 'pdf-1',
        folderId: 'f1',
        locator: DocumentLocator.nativePath(pdfFile.path),
        relativePath: 'large_manual.pdf',
        fileName: 'large_manual.pdf',
        mimeType: 'application/pdf',
        fileSize: await pdfFile.length(),
        lastModified: DateTime.now().toUtc(),
      );

      final outcome = await worker.extractDocument(document: normalDoc, fileSystem: fs);
      expect(outcome.kind, DocumentExtractionOutcomeKind.indexed);
      expect(recordingRenderer.openedFilePath, pdfFile.path);
      expect(recordingRenderer.openedFromBytes, isFalse);
      expect(outcome.chunks.single.extractedText, contains('streaming file path'));

      // > 250 MB metadata is no longer skipped by default (unbounded indexing).
      final oversizedDoc = normalDoc.copyWith(fileSize: (251 * 1024 * 1024));
      final unboundedOutcome = await worker.extractDocument(document: oversizedDoc, fileSystem: fs);
      expect(unboundedOutcome.kind, DocumentExtractionOutcomeKind.indexed);

      // Explicit maxFileBytesOverride still enforces a hard cap when configured.
      final cappedWorker = DocumentExtractionWorker(parserRegistry: registry, useIsolate: false, maxFileBytesOverride: legacy250Mb);
      final skippedOutcome = await cappedWorker.extractDocument(document: oversizedDoc, fileSystem: fs);
      expect(skippedOutcome.kind, DocumentExtractionOutcomeKind.skipped);
      expect(skippedOutcome.message, contains('250.0 MB'));
    });
  });

  group('EndpointValidator, SecretRedactor, and ProductionErrorLogger zero-leak audit', () {
    test('classifies loopback vs non-loopback local servers and rejects embedded URL credentials', () {
      expect(EndpointValidator.isLoopbackHost('localhost'), isTrue);
      expect(EndpointValidator.isLoopbackHost('127.0.0.1'), isTrue);
      expect(EndpointValidator.isLoopbackHost('127.0.0.42'), isTrue);
      expect(EndpointValidator.isLoopbackHost('::1'), isTrue);
      expect(EndpointValidator.isLoopbackHost('[::1]'), isTrue);
      expect(EndpointValidator.isLoopbackHost('192.168.1.50'), isFalse);
      expect(EndpointValidator.isLoopbackHost('api.openai.com'), isFalse);

      final localOk = EndpointValidator.validate('http://127.0.0.1:11434/', isExternal: false);
      expect(localOk.isValid, isTrue);
      expect(localOk.isLoopback, isTrue);
      expect(localOk.warningMessage, isNull);
      expect(localOk.normalizedEndpoint, 'http://127.0.0.1:11434');

      final lanWarn = EndpointValidator.validate('http://192.168.1.25:11434', isExternal: false);
      expect(lanWarn.isValid, isTrue);
      expect(lanWarn.isLoopback, isFalse);
      expect(lanWarn.warningMessage, contains('192.168.1.25'));

      final credsInUrl = EndpointValidator.validate('https://user:sk-secret1234567890@api.openai.com/v1', isExternal: true);
      expect(credsInUrl.isValid, isFalse);

      final httpExternal = EndpointValidator.validate('http://api.example.com/v1', isExternal: true);
      expect(httpExternal.isValid, isTrue);
      expect(httpExternal.warningMessage, contains('unencrypted HTTP'));
    });

    test('SecretRedactor & ProductionErrorLogger never persist plaintext API keys or auth headers on disk', () async {
      const openaiSecret = 'sk-proj-TestLiveSecretKey9876543210ABC';
      const anthropicSecret = 'sk-ant-api03-SuperSecretAnthropicKey12345';

      final redacted = SecretRedactor.redact(
        'Authorization: Bearer $openaiSecret | x-api-key: $anthropicSecret | {"api_key": "$openaiSecret"}',
      );
      expect(redacted, isNot(contains(openaiSecret)));
      expect(redacted, isNot(contains(anthropicSecret)));
      expect(redacted, contains('[REDACTED]'));

      final tempDir = await Directory.systemTemp.createTemp('folio_logger_redact_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final logger = ProductionErrorLogger();
      await logger.initializeForTesting(tempDir);
      await logger.logError(
        'OpenAiProvider',
        'Auth failed with Bearer $openaiSecret',
        stackTrace: 'Header x-api-key: $anthropicSecret at line 42',
        context: {'apiKey': openaiSecret, 'authorization': 'Bearer $openaiSecret', 'endpoint': 'https://api.openai.com/v1'},
      );

      final logContents = await logger.readLogs();
      expect(logContents, isNot(contains(openaiSecret)));
      expect(logContents, isNot(contains(anthropicSecret)));
      expect(logContents, contains('[REDACTED]'));
      expect(logContents, contains('https://api.openai.com/v1'));
    });
  });

  group('AiPrivacyGuard mandatory consent & loopback enforcement', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      Globals.resetForTesting();
    });

    ProviderConfiguration makeExternal({
      ProviderConsentRecord? consent,
      bool enabled = true,
      String endpoint = 'https://api.openai.com/v1',
    }) {
      final now = DateTime.now().toUtc();
      return ProviderConfiguration(
        id: 'ext-1',
        providerType: AiProviderType.openaiCompatible,
        name: 'OpenAI',
        endpoint: endpoint,
        encryptedApiKeyReference: ProviderConfiguration.secretReferenceFor('ext-1'),
        modelIdentifier: 'gpt-4o-mini',
        settings: ProviderSettings(consent: consent),
        enabled: enabled,
        createdAt: now,
        updatedAt: now,
      );
    }

    test('blocks external provider when global external toggle is disabled by default', () {
      final guard = AiPrivacyGuard(isExternalEnabledGlobally: () => false);
      final provider = makeExternal(
        consent: ProviderConsentRecord(consentedAt: DateTime.now().toUtc(), consentedEndpoint: 'https://api.openai.com/v1'),
      );
      expect(() => guard.assertAllowed(provider), throwsA(isA<ProviderConsentRequiredException>()));
    });

    test('blocks external provider when consent is missing or endpoint changed after consent', () {
      final guard = AiPrivacyGuard(isExternalEnabledGlobally: () => true);

      // No consent recorded
      expect(() => guard.assertAllowed(makeExternal()), throwsA(isA<ProviderConsentRequiredException>()));

      // Consent recorded for a different endpoint -> must re-consent!
      final mismatched = makeExternal(
        endpoint: 'https://other-host.example.com/v1',
        consent: ProviderConsentRecord(consentedAt: DateTime.now().toUtc(), consentedEndpoint: 'https://api.openai.com/v1'),
      );
      expect(() => guard.assertAllowed(mismatched), throwsA(isA<ProviderConsentRequiredException>()));

      // Valid matching consent passes
      final valid = makeExternal(
        consent: ProviderConsentRecord(consentedAt: DateTime.now().toUtc(), consentedEndpoint: 'https://api.openai.com/v1/'),
      );
      expect(() => guard.assertAllowed(valid), returnsNormally);
    });

    test('blocks non-loopback local server unless explicitly acknowledged', () {
      final guard = AiPrivacyGuard(isExternalEnabledGlobally: () => false);
      final now = DateTime.now().toUtc();
      final lanOllama = ProviderConfiguration(
        id: 'ol-lan',
        providerType: AiProviderType.ollama,
        name: 'LAN Ollama',
        endpoint: 'http://192.168.1.99:11434',
        modelIdentifier: 'llama3.2',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      expect(() => guard.assertAllowed(lanOllama), throwsA(isA<ProviderConsentRequiredException>()));

      final acknowledged = lanOllama.copyWith(settings: const ProviderSettings(allowNonLoopbackLocalServer: true));
      expect(() => guard.assertAllowed(acknowledged), returnsNormally);
    });
  });

  group('Real HTTP adapters over loopback sockets (OpenAI, Anthropic, Ollama, llama.cpp)', () {
    late HttpServer server;
    late String baseUrl;
    late _InMemorySecureStorage secureStorage;

    // Configurable server handler per test.
    late Future<void> Function(HttpRequest request) onRequest;

    setUp(() async {
      secureStorage = _InMemorySecureStorage();
      onRequest = (req) async {
        req.response.statusCode = 404;
        await req.response.close();
      };
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';
      unawaited(
        server.forEach((request) async {
          try {
            await onRequest(request);
          } catch (_) {
            try {
              await request.response.close();
            } catch (_) {}
          }
        }),
      );
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('OpenAI-compatible adapter authenticates, discovers models, streams SSE tokens, cancels, and maps 401/429/timeout', () async {
      const secretKey = 'sk-openai-test-secret-000111222';
      final now = DateTime.now().toUtc();
      final config = ProviderConfiguration(
        id: 'oai-1',
        providerType: AiProviderType.openaiCompatible,
        name: 'OpenAI Test',
        endpoint: '$baseUrl/v1',
        encryptedApiKeyReference: ProviderConfiguration.secretReferenceFor('oai-1'),
        modelIdentifier: 'gpt-4o-mini',
        settings: ProviderSettings(
          timeoutSeconds: 2,
          customHeaders: const {'X-Client': 'FolioAgent'},
          consent: ProviderConsentRecord(consentedAt: now, consentedEndpoint: '$baseUrl/v1'),
        ),
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      await secureStorage.writeSecret(key: config.encryptedApiKeyReference!, value: secretKey);

      final receivedAuthHeaders = <String?>[];
      final receivedCustomHeaders = <String?>[];

      onRequest = (req) async {
        receivedAuthHeaders.add(req.headers.value('authorization'));
        receivedCustomHeaders.add(req.headers.value('x-client'));

        if (req.method == 'GET' && req.uri.path == '/v1/models') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'data': [
                {'id': 'gpt-4o-mini', 'owned_by': 'openai'},
                {'id': 'gpt-4.1', 'owned_by': 'openai'},
              ],
            }),
          );
          await req.response.close();
          return;
        }

        if (req.method == 'POST' && req.uri.path == '/v1/chat/completions') {
          final bodyStr = await utf8.decoder.bind(req).join();
          final body = jsonDecode(bodyStr) as Map<String, dynamic>;
          final lastPrompt = ((body['messages'] as List).last as Map)['content'] as String;

          if (lastPrompt == 'trigger-401') {
            req.response.statusCode = 401;
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'error': {'message': 'Invalid API key provided.'},
              }),
            );
            await req.response.close();
            return;
          }
          if (lastPrompt == 'trigger-429') {
            req.response.statusCode = 429;
            req.response.headers.set('retry-after', '37');
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'error': {'message': 'Rate limit exceeded'},
              }),
            );
            await req.response.close();
            return;
          }
          if (lastPrompt == 'trigger-timeout') {
            await Future<void>.delayed(const Duration(seconds: 4));
            await req.response.close();
            return;
          }

          req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
          req.response.bufferOutput = false;
          req.response.write(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': 'Hello '},
                },
              ],
            })}\n\n',
          );
          await req.response.flush();

          if (lastPrompt == 'trigger-cancel') {
            await Future<void>.delayed(const Duration(seconds: 3));
          }

          req.response.write(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': 'FolioAgent!'},
                  'finish_reason': 'stop',
                },
              ],
            })}\n\n',
          );
          req.response.write(
            'data: ${jsonEncode({
              'choices': [],
              'usage': {'prompt_tokens': 12, 'completion_tokens': 5, 'total_tokens': 17},
            })}\n\n',
          );
          req.response.write('data: [DONE]\n\n');
          await req.response.close();
        }
      };

      final registry = AiProviderRegistry(
        secureStorage: secureStorage,
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => true),
      );

      // 1. Test connection & model discovery
      final testRes = await registry.testConnection(config);
      expect(testRes.isConnected, isTrue);
      expect(testRes.discoveredModels.map((m) => m.id), containsAll(['gpt-4o-mini', 'gpt-4.1']));
      expect(receivedAuthHeaders.first, 'Bearer $secretKey');
      expect(receivedCustomHeaders.first, 'FolioAgent');

      // 2. Streaming SSE completion & usage
      final provider = registry.createProvider(config);
      addTearDown(provider.dispose);

      final deltas = <String>[];
      TokenUsage? usage;
      await for (final ev in provider.streamCompletion(
        const ChatCompletionRequest(
          modelId: 'gpt-4o-mini',
          messages: [ChatMessagePayload(role: ChatMessageRole.user, content: 'Hi')],
        ),
      )) {
        if (ev.textDelta.isNotEmpty) deltas.add(ev.textDelta);
        if (ev.usage != null) usage = ev.usage;
      }
      expect(deltas.join(), 'Hello FolioAgent!');
      expect(usage?.totalTokens, 17);

      // 3. Cancellation mid-stream
      final cancelToken = ChatCancellationToken();
      final cancelledDeltas = <String>[];
      String? cancelledReason;
      await for (final ev in provider.streamCompletion(
        const ChatCompletionRequest(
          modelId: 'gpt-4o-mini',
          messages: [ChatMessagePayload(role: ChatMessageRole.user, content: 'trigger-cancel')],
        ),
        cancelToken: cancelToken,
      )) {
        if (ev.textDelta.isNotEmpty) {
          cancelledDeltas.add(ev.textDelta);
          cancelToken.cancel();
        }
        if (ev.isDone) cancelledReason = ev.finishReason;
      }
      expect(cancelledDeltas.join(), 'Hello ');
      expect(cancelledReason, 'cancelled');

      // 4. Typed 401 UnauthorizedException
      await expectLater(
        provider
            .streamCompletion(
              const ChatCompletionRequest(
                modelId: 'gpt-4o-mini',
                messages: [ChatMessagePayload(role: ChatMessageRole.user, content: 'trigger-401')],
              ),
            )
            .toList(),
        throwsA(isA<UnauthorizedException>()),
      );

      // 5. Typed 429 ApiException with Retry-After
      await expectLater(
        provider
            .streamCompletion(
              const ChatCompletionRequest(
                modelId: 'gpt-4o-mini',
                messages: [ChatMessagePayload(role: ChatMessageRole.user, content: 'trigger-429')],
              ),
            )
            .toList(),
        throwsA(
          isA<ApiException>().having((e) => e.status, 'status', 429).having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 37)),
        ),
      );

      // 6. Typed Timeout ApiException
      await expectLater(
        provider
            .streamCompletion(
              const ChatCompletionRequest(
                modelId: 'gpt-4o-mini',
                messages: [ChatMessagePayload(role: ChatMessageRole.user, content: 'trigger-timeout')],
              ),
            )
            .toList(),
        throwsA(isA<ApiException>().having((e) => e.errorCode, 'errorCode', 'Timeout')),
      );
    });

    test('Anthropic-compatible adapter sends x-api-key, separates system prompt, streams SSE events, and handles 401/429', () async {
      const anthropicKey = 'sk-ant-api03-test-secret-key-99999';
      final now = DateTime.now().toUtc();
      final config = ProviderConfiguration(
        id: 'ant-1',
        providerType: AiProviderType.anthropicCompatible,
        name: 'Anthropic Test',
        endpoint: '$baseUrl/v1',
        encryptedApiKeyReference: ProviderConfiguration.secretReferenceFor('ant-1'),
        modelIdentifier: 'claude-sonnet-4-20250514',
        settings: ProviderSettings(
          consent: ProviderConsentRecord(consentedAt: now, consentedEndpoint: '$baseUrl/v1'),
        ),
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      await secureStorage.writeSecret(key: config.encryptedApiKeyReference!, value: anthropicKey);

      String? capturedSystem;
      String? capturedKeyHeader;
      String? capturedVersionHeader;

      onRequest = (req) async {
        capturedKeyHeader = req.headers.value('x-api-key');
        capturedVersionHeader = req.headers.value('anthropic-version');

        if (req.method == 'GET' && req.uri.path == '/v1/models') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'data': [
                {'id': 'claude-sonnet-4-20250514', 'display_name': 'Claude Sonnet 4'},
              ],
            }),
          );
          await req.response.close();
          return;
        }

        if (req.method == 'POST' && req.uri.path == '/v1/messages') {
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
          capturedSystem = body['system'] as String?;
          final userText = ((body['messages'] as List).first as Map)['content'] as String;

          if (userText == 'bad-key') {
            req.response.statusCode = 401;
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'error': {'type': 'authentication_error', 'message': 'invalid x-api-key'},
              }),
            );
            await req.response.close();
            return;
          }

          req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
          req.response.write(
            'event: message_start\ndata: ${jsonEncode({
              'type': 'message_start',
              'message': {
                'usage': {'input_tokens': 20},
              },
            })}\n\n',
          );
          req.response.write(
            'event: content_block_delta\ndata: ${jsonEncode({
              'type': 'content_block_delta',
              'delta': {'type': 'text_delta', 'text': 'Grounded '},
            })}\n\n',
          );
          req.response.write(
            'event: content_block_delta\ndata: ${jsonEncode({
              'type': 'content_block_delta',
              'delta': {'type': 'text_delta', 'text': 'answer.'},
            })}\n\n',
          );
          req.response.write(
            'event: message_delta\ndata: ${jsonEncode({
              'type': 'message_delta',
              'delta': {'stop_reason': 'end_turn'},
              'usage': {'output_tokens': 9},
            })}\n\n',
          );
          req.response.write('event: message_stop\ndata: ${jsonEncode({'type': 'message_stop'})}\n\n');
          await req.response.close();
        }
      };

      final registry = AiProviderRegistry(
        secureStorage: secureStorage,
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => true),
      );
      final conn = await registry.testConnection(config);
      expect(conn.isConnected, isTrue);
      expect(conn.discoveredModels.single.id, 'claude-sonnet-4-20250514');
      expect(capturedKeyHeader, anthropicKey);
      expect(capturedVersionHeader, AnthropicChatProvider.defaultAnthropicVersion);

      final provider = registry.createProvider(config);
      addTearDown(provider.dispose);

      final chunks = <String>[];
      TokenUsage? usage;
      await for (final ev in provider.streamCompletion(
        const ChatCompletionRequest(
          modelId: 'claude-sonnet-4-20250514',
          messages: [
            ChatMessagePayload(role: ChatMessageRole.system, content: 'Be concise.'),
            ChatMessagePayload(role: ChatMessageRole.user, content: 'Explain WAL'),
          ],
        ),
      )) {
        if (ev.textDelta.isNotEmpty) chunks.add(ev.textDelta);
        if (ev.usage != null) usage = ev.usage;
      }

      expect(capturedSystem, 'Be concise.');
      expect(chunks.join(), 'Grounded answer.');
      expect(usage?.promptTokens, 20);
      expect(usage?.completionTokens, 9);
      expect(usage?.totalTokens, 29);

      await expectLater(
        provider
            .streamCompletion(
              const ChatCompletionRequest(
                modelId: 'claude-sonnet-4-20250514',
                messages: [ChatMessagePayload(role: ChatMessageRole.user, content: 'bad-key')],
              ),
            )
            .toList(),
        throwsA(isA<UnauthorizedException>()),
      );
    });

    test('Local Ollama & llama.cpp servers discover models and stream offline with global external toggle OFF', () async {
      final now = DateTime.now().toUtc();
      final ollamaConfig = ProviderConfiguration(
        id: 'ollama-1',
        providerType: AiProviderType.ollama,
        name: 'Local Ollama',
        endpoint: baseUrl,
        modelIdentifier: 'llama3.2:3b',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      final llamaCppConfig = ProviderConfiguration(
        id: 'llama-srv-1',
        providerType: AiProviderType.llamaCppServer,
        name: 'Local llama.cpp',
        endpoint: '$baseUrl/v1',
        modelIdentifier: 'qwen2.5-3b-q4',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );

      onRequest = (req) async {
        if (req.method == 'GET' && req.uri.path == '/api/tags') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'models': [
                {
                  'name': 'llama3.2:3b',
                  'size': 2019393189,
                  'details': {'family': 'llama', 'quantization_level': 'Q4_K_M'},
                },
              ],
            }),
          );
          await req.response.close();
          return;
        }
        if (req.method == 'POST' && req.uri.path == '/api/chat') {
          req.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
          req.response.writeln(
            jsonEncode({
              'model': 'llama3.2:3b',
              'message': {'role': 'assistant', 'content': 'Local '},
              'done': false,
            }),
          );
          req.response.writeln(
            jsonEncode({
              'model': 'llama3.2:3b',
              'message': {'role': 'assistant', 'content': 'Ollama!'},
              'done': true,
              'done_reason': 'stop',
              'prompt_eval_count': 14,
              'eval_count': 6,
            }),
          );
          await req.response.close();
          return;
        }
        if (req.method == 'GET' && req.uri.path == '/v1/models') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'data': [
                {'id': 'qwen2.5-3b-q4'},
              ],
            }),
          );
          await req.response.close();
          return;
        }
        if (req.method == 'POST' && req.uri.path == '/v1/chat/completions') {
          req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
          req.response.write(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': 'llama.cpp local stream'},
                },
              ],
            })}\n\n',
          );
          req.response.write('data: [DONE]\n\n');
          await req.response.close();
        }
      };

      // Global external toggle is strictly FALSE — local servers still work 100% offline!
      final registry = AiProviderRegistry(
        secureStorage: secureStorage,
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
      );

      final ollamaTest = await registry.testConnection(ollamaConfig);
      expect(ollamaTest.isConnected, isTrue);
      expect(ollamaTest.isNonLoopbackWarning, isFalse);
      expect(ollamaTest.discoveredModels.single.id, 'llama3.2:3b');
      expect(ollamaTest.discoveredModels.single.quantization, 'Q4_K_M');

      final ollamaProvider = registry.createProvider(ollamaConfig);
      addTearDown(ollamaProvider.dispose);
      final ollamaText = StringBuffer();
      TokenUsage? ollamaUsage;
      await for (final ev in ollamaProvider.streamCompletion(
        const ChatCompletionRequest(
          modelId: 'llama3.2:3b',
          messages: [ChatMessagePayload(role: ChatMessageRole.user, content: 'Hi')],
        ),
      )) {
        ollamaText.write(ev.textDelta);
        if (ev.usage != null) ollamaUsage = ev.usage;
      }
      expect(ollamaText.toString(), 'Local Ollama!');
      expect(ollamaUsage?.promptTokens, 14);
      expect(ollamaUsage?.completionTokens, 6);

      final llamaTest = await registry.testConnection(llamaCppConfig);
      expect(llamaTest.isConnected, isTrue);
      expect(llamaTest.discoveredModels.single.id, 'qwen2.5-3b-q4');

      final llamaProvider = registry.createProvider(llamaCppConfig);
      addTearDown(llamaProvider.dispose);
      final llamaText = StringBuffer();
      await for (final ev in llamaProvider.streamCompletion(
        const ChatCompletionRequest(
          modelId: 'qwen2.5-3b-q4',
          messages: [ChatMessagePayload(role: ChatMessageRole.user, content: 'Hi')],
        ),
      )) {
        llamaText.write(ev.textDelta);
      }
      expect(llamaText.toString(), 'llama.cpp local stream');
    });

    test('AiProviderRegistry supports registering extensible custom provider adapters', () async {
      final registry = AiProviderRegistry(
        secureStorage: secureStorage,
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
      );
      registry.registerAdapter(
        AiProviderType.inAppLlama,
        ({required config, required secureStorage, required privacyGuard, dioFactory}) =>
            _CustomStubProvider(providerId: config.id, providerType: config.providerType, displayName: config.name, isExternal: false),
      );

      final now = DateTime.now().toUtc();
      final cfg = ProviderConfiguration(
        id: 'custom-1',
        providerType: AiProviderType.inAppLlama,
        name: 'Custom Adapter',
        endpoint: 'http://127.0.0.1:9000',
        modelIdentifier: 'custom-1',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );

      final adapter = registry.createProvider(cfg);
      final res = await adapter.complete(const ChatCompletionRequest(modelId: 'custom-1', messages: []));
      expect(res.content, 'custom-ok');
    });
  });
}
