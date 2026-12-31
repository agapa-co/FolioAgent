import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/globals.dart';

/// Central privacy and consent gate enforced before any external AI API or
/// non-loopback local server network call.
class AiPrivacyGuard {
  final bool Function() _isExternalEnabledGlobally;

  const AiPrivacyGuard({bool Function()? isExternalEnabledGlobally})
    : _isExternalEnabledGlobally = isExternalEnabledGlobally ?? _defaultExternalFlag;

  static bool _defaultExternalFlag() => Globals.externalAiProvidersEnabled;

  bool get isExternalAllowedGlobally => _isExternalEnabledGlobally();

  /// Validates that [provider] is legally allowed to make outbound requests.
  ///
  /// When [requireProviderEnabled] is `true` (default for chat inference), the
  /// provider's own [ProviderConfiguration.enabled] switch must also be on.
  /// Connection tests during configuration pass `requireProviderEnabled: false`
  /// while still enforcing global opt-in and explicit endpoint consent!
  void assertAllowed(ProviderConfiguration provider, {bool requireProviderEnabled = true}) {
    if (provider.isInAppLocal) {
      if (requireProviderEnabled && !provider.enabled) {
        throw UserFacingException('Provider "${provider.name}" is currently disabled. Enable it in Settings before chatting.');
      }
      return;
    }

    final validation = EndpointValidator.validate(provider.endpoint, isExternal: provider.isExternal);
    if (!validation.isValid) {
      throw UserFacingException(validation.errorMessage ?? 'Invalid provider endpoint URL.');
    }

    if (provider.isExternal) {
      if (!isExternalAllowedGlobally) {
        throw ProviderConsentRequiredException(
          'External AI providers are disabled in Settings. Enable "Allow external AI providers" and grant consent for '
          '${provider.normalizedEndpoint} before using "${provider.name}".',
          providerName: provider.name,
        );
      }

      if (!provider.hasValidConsent) {
        throw ProviderConsentRequiredException(
          'Explicit privacy consent is required before sending prompts or excerpts to external endpoint '
          '${provider.normalizedEndpoint}.',
          providerName: provider.name,
        );
      }
    } else if (provider.isLocalServer && !validation.isLoopback && !provider.settings.allowNonLoopbackLocalServer) {
      throw ProviderConsentRequiredException(
        'Local server "${provider.name}" points to non-loopback host "${validation.host}". '
        'Confirm that you intentionally want to send prompts over the network, or bind the server to localhost (127.0.0.1).',
        providerName: provider.name,
      );
    }

    if (requireProviderEnabled && !provider.enabled) {
      throw UserFacingException('Provider "${provider.name}" is currently disabled. Enable it in Settings before chatting.');
    }
  }
}
