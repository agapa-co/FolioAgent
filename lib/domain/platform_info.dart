import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;

// dart:io's Platform.isX getters throw UnsupportedError on web (Platform._operatingSystem
// is unimplemented there). defaultTargetPlatform is safe on every platform, including web,
// so these are the primary platform checks used across FolioAgent.
bool get isWeb => kIsWeb;

bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool get isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

bool get isWindows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

bool get isLinux => !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

bool get isMacOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

bool get isDesktop => isWindows || isLinux || isMacOS;

/// Lowercase platform identifier used for diagnostics and adapter routing.
String get platformName {
  if (kIsWeb) return 'web';
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return 'android';
    case TargetPlatform.iOS:
      return 'ios';
    case TargetPlatform.linux:
      return 'linux';
    case TargetPlatform.macOS:
      return 'macos';
    case TargetPlatform.windows:
      return 'windows';
    default:
      return 'unknown';
  }
}
