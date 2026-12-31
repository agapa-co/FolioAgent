import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Offline-first Globals configuration', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      Globals.resetForTesting();
    });

    test('Given fresh startup, When Globals.init runs, Then no remote backend URL or external AI provider is enabled', () async {
      await Globals.init();

      expect(Globals.defaultUrl, isEmpty);
      expect(Globals.customUrl, isNull);
      expect(Globals.hasConfiguredUrl, isFalse);
      expect(Globals().url, isEmpty);
      expect(Globals.externalAiProvidersEnabled, isFalse);
    });

    test('Given opt-in endpoint override, When setCustomUrl and resetToDefault run, Then persists and clears cleanly', () async {
      await Globals.init();
      await Globals.setCustomUrl('http://127.0.0.1:11434');

      expect(Globals.hasConfiguredUrl, isTrue);
      expect(Globals().url, 'http://127.0.0.1:11434/');

      await Globals.resetToDefault();
      expect(Globals.hasConfiguredUrl, isFalse);
      expect(Globals().url, isEmpty);
    });
  });

  group('Domain exception hierarchy', () {
    test('all FolioAgent domain exceptions extend UserFacingException with structured metadata', () {
      const storage = StorageAccessException('Folder missing', locator: '/tmp/missing');
      const parse = DocumentParseException('Corrupted PDF', locator: '/tmp/a.pdf', format: 'pdf');
      const model = ModelCompatibilityException('Unsupported GGUF', modelId: 'm1', architecture: 'llama');
      const memory = InsufficientMemoryException('Not enough RAM', requiredBytes: 4096, availableBytes: 2048);
      const consent = ProviderConsentRequiredException('Consent needed', providerName: 'OpenAI');
      const tool = ToolPermissionDeniedException('Export denied', toolName: 'export_summary');
      const unauth = UnauthorizedException();

      for (final err in [storage, parse, model, memory, consent, tool, unauth]) {
        expect(err, isA<UserFacingException>());
        expect(err.toString(), isNotEmpty);
      }

      expect(storage.locator, '/tmp/missing');
      expect(parse.format, 'pdf');
      expect(model.architecture, 'llama');
      expect(memory.requiredBytes, 4096);
      expect(consent.providerName, 'OpenAI');
      expect(tool.toolName, 'export_summary');
    });
  });
}
