import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Resolves the app's writable temporary directory (such as Android `cacheDir`),
/// falling back cleanly to [Directory.systemTemp] when `path_provider` is
/// unavailable (for example in headless unit/widget tests).
Future<Directory> resolveAppTempRoot() async {
  try {
    final dir = await getTemporaryDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  } on MissingPluginException {
    return Directory.systemTemp;
  } catch (_) {
    return Directory.systemTemp;
  }
}

/// Creates a uniquely named temporary directory inside [resolveAppTempRoot].
Future<Directory> createAppTempDirectory(String prefix) async {
  final root = await resolveAppTempRoot();
  return root.createTemp(prefix);
}
