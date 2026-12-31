import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/application/pages/settings/settings_screen.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _WidgetFakeSecureStorage implements ISecureStorage {
  final Map<String, String> values = {};

  @override
  String get backendName => 'Test OS Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test OS Keyring');

  @override
  Future<bool> containsSecret({required String key}) async => values.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => values.clear();

  @override
  Future<void> deleteSecret({required String key}) async => values.remove(key);

  @override
  Future<String?> readSecret({required String key}) async => values[key];

  @override
  Future<void> writeSecret({required String key, required String value}) async => values[key] = value;
}

class _ControllableStreamProvider implements IStreamingResponseProvider {
  @override
  final String providerId;
  @override
  final AiProviderType providerType;
  @override
  final String displayName;
  @override
  final bool isExternal;

  final Completer<void>? holdGate;
  int callCount = 0;

  _ControllableStreamProvider({
    required this.providerId,
    required this.providerType,
    required this.displayName,
    required this.isExternal,
    this.holdGate,
  });

  @override
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async {
    return ChatCompletionResponse(content: 'Complete reply', modelId: request.modelId);
  }

  @override
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async* {
    callCount += 1;
    if (holdGate != null) {
      yield const ChatStreamEvent(textDelta: 'Streaming partial response... ');
      final cancelled = Completer<void>();
      cancelToken?.addListener(() {
        if (!cancelled.isCompleted) cancelled.complete();
      });
      await Future.any([holdGate!.future, cancelled.future]);
      if (cancelToken?.isCancelled ?? false) {
        yield const ChatStreamEvent(isDone: true, finishReason: 'cancelled');
        return;
      }
      yield const ChatStreamEvent(textDelta: 'completed!');
      yield const ChatStreamEvent(
        isDone: true,
        finishReason: 'stop',
        usage: TokenUsage(promptTokens: 30, completionTokens: 12, contextWindowTokens: 8192),
      );
      return;
    }

    final reply = callCount == 1
        ? '# Summary\n\nUse **WAL mode** for fast search.\n\n```sql\nPRAGMA journal_mode = WAL;\n```'
        : 'Regenerated answer for your query.';
    yield ChatStreamEvent(textDelta: reply);
    yield const ChatStreamEvent(
      isDone: true,
      finishReason: 'stop',
      usage: TokenUsage(promptTokens: 42, completionTokens: 28, contextWindowTokens: 8192),
    );
  }

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async => const [
    DiscoveredModel(id: 'llama3.2'),
    DiscoveredModel(id: 'qwen2.5:7b'),
  ];

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async => const ProviderConnectionTestResult(
    isConnected: true,
    message: 'Connected (12 ms)',
    discoveredModels: [DiscoveredModel(id: 'llama3.2')],
  );

  @override
  Future<void> dispose() async {}
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late _WidgetFakeSecureStorage secureStorage;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Globals.resetForTesting();
    db = FolioDatabase.inMemory();
    secureStorage = _WidgetFakeSecureStorage();
    router = createAppRouter(initialLocation: '/settings');
  });

  tearDown(() async {
    router.dispose();
    await db.close();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    required Size size,
    required String initialLocation,
    TextDirection textDirection = TextDirection.ltr,
    AiProviderRegistry? customRegistry,
    Future<String?> Function({required String suggestedName, required String content})? markdownSaver,
  }) async {
    router.dispose();
    router = createAppRouter(initialLocation: initialLocation);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          secureStorageProvider.overrideWithValue(secureStorage),
          if (customRegistry != null) aiProviderRegistryProvider.overrideWithValue(customRegistry),
          if (markdownSaver != null) markdownFileSaverProvider.overrideWithValue(markdownSaver),
        ],
        child: Directionality(
          textDirection: textDirection,
          child: App(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Settings privacy consent gate & global kill-switch', () {
    testWidgets('requires explicit consent before enabling external provider and disables all external providers on kill-switch off', (
      tester,
    ) async {
      final now = DateTime.now().toUtc();
      await db.providersDao.upsertProvider(
        ProviderConfigurationsCompanion.insert(
          id: 'ext-openai',
          providerType: AiProviderType.openaiCompatible.storageKey,
          name: 'OpenAI Cloud',
          endpoint: 'https://api.openai.com/v1',
          modelIdentifier: 'gpt-4o-mini',
          createdAt: now,
          updatedAt: now,
        ),
      );

      await pumpApp(tester, size: const Size(1280, 900), initialLocation: '/settings');

      // Select AI & Providers category in Settings hub.
      await tester.tap(find.byKey(const Key('settings_category_ai')));
      await tester.pumpAndSettle();

      expect(find.text('External AI providers'), findsOneWidget);
      expect(find.text('Disabled by default — all processing stays local'), findsOneWidget);

      final settingsScrollable = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).last;
      await tester.scrollUntilVisible(find.text('OpenAI Cloud'), 250, scrollable: settingsScrollable);
      await tester.pumpAndSettle();
      expect(find.text('OpenAI Cloud'), findsOneWidget);

      // Tapping the external provider's switch prompts global opt-in first, then per-endpoint consent!
      await tester.tap(find.byKey(const Key('settings_provider_switch_ext-openai')));
      await tester.pumpAndSettle();
      expect(find.text('Allow external AI providers?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('global_external_ai_confirm_button')));
      await tester.pumpAndSettle();

      // Now per-endpoint consent dialog appears naming the exact endpoint URL.
      expect(find.text('Allow external AI endpoint?'), findsOneWidget);
      expect(find.byKey(const Key('external_consent_endpoint_text')), findsOneWidget);
      expect(find.text('https://api.openai.com/v1'), findsWidgets);

      // Confirm button is disabled until the user checks the acknowledgment checkbox.
      await tester.tap(find.byKey(const Key('external_consent_confirm_button')));
      await tester.pumpAndSettle();
      expect(find.text('Allow external AI endpoint?'), findsOneWidget);

      // Check acknowledgment box and confirm.
      await tester.tap(find.byKey(const Key('external_consent_checkbox_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('external_consent_confirm_button')));
      await tester.pumpAndSettle();

      final enabledRow = await db.providersDao.getProviderById('ext-openai');
      expect(enabledRow!.enabled, isTrue);
      expect(Globals.externalAiProvidersEnabled, isTrue);

      // Scroll back to global kill-switch and flip OFF -> immediately disables all external providers!
      await tester.scrollUntilVisible(find.byKey(const Key('settings_external_ai_switch')), -250, scrollable: settingsScrollable);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_external_ai_switch')));
      await tester.pumpAndSettle();

      final disabledRow = await db.providersDao.getProviderById('ext-openai');
      expect(disabledRow!.enabled, isFalse);
      expect(Globals.externalAiProvidersEnabled, isFalse);

      // Verify Dark theme renders cleanly on General settings category.
      await tester.tap(find.byKey(const Key('settings_category_general')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('theme_mode_dark')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Drain toast timer cleanly.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });

  group('AI Assistant Chat UI (streaming, stop, Markdown, search, export, local vs external badge)', () {
    testWidgets('streams Markdown with code blocks, regenerates, searches, exports, and switches to warning-badged external provider', (
      tester,
    ) async {
      final now = DateTime.now().toUtc();
      await Globals.setExternalAiProvidersEnabled(true);

      await db.providersDao.upsertProvider(
        ProviderConfigurationsCompanion.insert(
          id: 'local-ollama',
          providerType: AiProviderType.ollama.storageKey,
          name: 'Local Ollama',
          endpoint: 'http://127.0.0.1:11434',
          modelIdentifier: 'llama3.2',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.providersDao.setProviderEnabled('local-ollama', true);
      await db.providersDao.setDefaultProvider('local-ollama');

      final consentedSettings = ProviderSettings(
        consent: ProviderConsentRecord(consentedAt: now, consentedEndpoint: 'https://api.openai.com/v1'),
      );
      await db.providersDao.upsertProvider(
        ProviderConfigurationsCompanion.insert(
          id: 'cloud-openai',
          providerType: AiProviderType.openaiCompatible.storageKey,
          name: 'OpenAI API',
          endpoint: 'https://api.openai.com/v1',
          modelIdentifier: 'gpt-4o-mini',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.providersDao.upsertProvider(
        ProviderConfigurationsCompanion(
          id: const Value('cloud-openai'),
          providerType: Value(AiProviderType.openaiCompatible.storageKey),
          name: const Value('OpenAI API'),
          endpoint: const Value('https://api.openai.com/v1'),
          modelIdentifier: const Value('gpt-4o-mini'),
          configurationJson: Value(consentedSettings.toJsonString()),
          enabled: const Value(true),
          isDefault: const Value(false),
          createdAt: Value(now),
          updatedAt: Value(now),
        ),
      );

      final ollamaStub = _ControllableStreamProvider(
        providerId: 'local-ollama',
        providerType: AiProviderType.ollama,
        displayName: 'Local Ollama',
        isExternal: false,
      );
      final openaiStub = _ControllableStreamProvider(
        providerId: 'cloud-openai',
        providerType: AiProviderType.openaiCompatible,
        displayName: 'OpenAI API',
        isExternal: true,
      );

      final customRegistry =
          AiProviderRegistry(
              secureStorage: secureStorage,
              privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => true),
            )
            ..registerAdapter(
              AiProviderType.ollama,
              ({required config, required secureStorage, required privacyGuard, dioFactory}) => ollamaStub,
            )
            ..registerAdapter(
              AiProviderType.openaiCompatible,
              ({required config, required secureStorage, required privacyGuard, dioFactory}) => openaiStub,
            );

      String? exportedFileName;
      String? exportedMarkdown;

      await pumpApp(
        tester,
        size: const Size(1280, 860),
        initialLocation: '/assistant',
        customRegistry: customRegistry,
        markdownSaver: ({required String suggestedName, required String content}) async {
          exportedFileName = suggestedName;
          exportedMarkdown = content;
          return '/tmp/$suggestedName';
        },
      );

      // Local monochrome pill visible, NOT external warning pill.
      expect(find.byKey(const Key('chat_local_provider_badge')), findsOneWidget);
      expect(find.byKey(const Key('chat_external_provider_badge')), findsNothing);

      // Send prompt -> renders Markdown heading & fenced SQL code block with copy button.
      await tester.enterText(find.byKey(const Key('chat_prompt_input')), 'How does WAL work?');
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await tester.pumpAndSettle();

      expect(find.text('Summary'), findsOneWidget);
      expect(find.byKey(const Key('markdown_copy_code_button')), findsOneWidget);

      // Token usage appears cleanly inside the conversation overflow menu.
      await tester.tap(find.byKey(const Key('chat_more_menu_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat_token_usage_pill')), findsOneWidget);
      expect(find.text('70 / 8192 tok'), findsOneWidget);
      await tester.tapAt(const Offset(500, 500));
      await tester.pumpAndSettle();

      // Search within conversation finds matching message.
      await tester.tap(find.byKey(const Key('chat_search_toggle_button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('chat_search_input')), 'PRAGMA');
      await tester.pumpAndSettle();
      expect(find.text('1 / 1'), findsOneWidget);

      // Regenerate replaces reply with second response.
      await tester.tap(find.byKey(const Key('chat_regenerate_button')));
      await tester.pumpAndSettle();
      expect(find.text('Regenerated answer for your query.'), findsOneWidget);

      // Export to Markdown via overflow menu invokes explicit saver.
      await tester.tap(find.byKey(const Key('chat_more_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export as Markdown'));
      await tester.pumpAndSettle();
      expect(exportedFileName, endsWith('.md'));
      expect(exportedMarkdown, contains('Regenerated answer for your query.'));

      // Clear conversation context renders context-cleared divider.
      await tester.tap(find.byKey(const Key('chat_more_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear conversation context'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat_context_cleared_badge')), findsOneWidget);

      // Switch conversation provider to External OpenAI -> header badge immediately switches to warning External badge.
      await tester.tap(find.byKey(const Key('chat_provider_selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat_provider_picker_select')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI API · External API'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat_provider_picker_apply_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_external_provider_badge')), findsOneWidget);
      expect(find.byKey(const Key('chat_local_provider_badge')), findsNothing);

      // Drain toast timers cleanly.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('Stop generation cancels active stream cleanly and compact RTL renders without overflow', (tester) async {
      final now = DateTime.now().toUtc();
      await db.providersDao.upsertProvider(
        ProviderConfigurationsCompanion.insert(
          id: 'ol-stop',
          providerType: AiProviderType.ollama.storageKey,
          name: 'Local Ollama',
          endpoint: 'http://127.0.0.1:11434',
          modelIdentifier: 'llama3.2',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.providersDao.setProviderEnabled('ol-stop', true);

      final gate = Completer<void>();
      final stub = _ControllableStreamProvider(
        providerId: 'ol-stop',
        providerType: AiProviderType.ollama,
        displayName: 'Local Ollama',
        isExternal: false,
        holdGate: gate,
      );
      final registry = AiProviderRegistry(
        secureStorage: secureStorage,
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
      )..registerAdapter(AiProviderType.ollama, ({required config, required secureStorage, required privacyGuard, dioFactory}) => stub);

      await pumpApp(
        tester,
        size: const Size(390, 844),
        initialLocation: '/assistant',
        textDirection: TextDirection.rtl,
        customRegistry: registry,
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('chat_open_drawer_button')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('chat_prompt_input')), 'Long response please');
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Streaming bubble & Stop button are visible while waiting on gate.
      expect(find.byKey(const Key('chat_streaming_bubble')), findsOneWidget);
      expect(find.byKey(const Key('chat_stop_button')), findsOneWidget);

      // Tap Stop -> cancels cleanly and persists partial text.
      await tester.tap(find.byKey(const Key('chat_stop_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_stop_button')), findsNothing);
      expect(find.textContaining('Streaming partial response'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
