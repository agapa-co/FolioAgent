import 'dart:ffi';
import 'dart:io';

/// Result of attempting to load `libfolio_rust`.
class LoadedRustLibrary {
  final DynamicLibrary library;
  final String resolvedPath;

  const LoadedRustLibrary({required this.library, required this.resolvedPath});
}

/// Cross-platform dynamic library loader for `libfolio_rust`.
///
/// Search order:
/// 1. Explicit [overridePath] parameter (for tests or custom installations).
/// 2. `FOLIO_RUST_LIB_PATH` environment variable.
/// 3. Platform-native bundle locations:
/// - **iOS / iPadOS:** `folio_rust.framework/folio_rust`, `<exeDir>/Frameworks/folio_rust.framework/folio_rust`,
/// `libfolio_rust.dylib`, and `DynamicLibrary.process()` (verified via `providesSymbol('folio_rust_ping')`
/// for statically linked XCFramework builds).
/// - **macOS:** `<exeDir>/../Frameworks/libfolio_rust.dylib` (`@executable_path/../Frameworks`),
/// `libfolio_rust.dylib`, `<exeDir>/libfolio_rust.dylib`, and workspace build outputs.
/// - **Android:** `libfolio_rust.so` resolved directly from APK `jniLibs`.
/// - **Linux / Windows:** standard dynamic loader (`$ORIGIN/lib`, executable dir) and workspace build outputs.
class RustLibraryLoader {
  const RustLibraryLoader._();

  static const String iosFrameworkBinaryPath = 'folio_rust.framework/folio_rust';
  static const String processLibraryMarker = '<process>';
  static const String requiredSentinelSymbol = 'folio_rust_ping';

  static String get defaultLibraryFileName => libraryFileNameForOs(Platform.operatingSystem);

  static String libraryFileNameForOs(String operatingSystem) {
    if (operatingSystem == 'windows') return 'folio_rust.dll';
    if (operatingSystem == 'macos') return 'libfolio_rust.dylib';
    if (operatingSystem == 'ios') return iosFrameworkBinaryPath;
    return 'libfolio_rust.so';
  }

  static LoadedRustLibrary load({String? overridePath}) {
    final errors = <String>[];
    final candidates = _buildCandidates(overridePath: overridePath);

    for (final candidate in candidates) {
      try {
        final lib = DynamicLibrary.open(candidate);
        return LoadedRustLibrary(library: lib, resolvedPath: candidate);
      } catch (e) {
        errors.add('$candidate -> $e');
      }
    }

    // On iOS (statically linked XCFramework) or embedded static macOS builds,
    // fall back to `DynamicLibrary.process()` only if the sentinel symbol is present.
    if (Platform.isIOS || Platform.isMacOS) {
      try {
        final processLib = DynamicLibrary.process();
        if (processLib.providesSymbol(requiredSentinelSymbol)) {
          return LoadedRustLibrary(library: processLib, resolvedPath: processLibraryMarker);
        }
        errors.add('$processLibraryMarker -> missing symbol $requiredSentinelSymbol');
      } catch (e) {
        errors.add('$processLibraryMarker -> $e');
      }
    }

    throw StateError(
      'Unable to load native Rust engine ($defaultLibraryFileName). '
      'Tried ${candidates.length} path(s): ${errors.take(6).join(' | ')}',
    );
  }

  static List<String> _buildCandidates({String? overridePath}) {
    String? executableDir;
    try {
      executableDir = File(Platform.resolvedExecutable).parent.path;
    } catch (_) {}

    return buildCandidatesForPlatform(
      operatingSystem: Platform.operatingSystem,
      pathSeparator: Platform.pathSeparator,
      overridePath: overridePath,
      envOverridePath: Platform.environment['FOLIO_RUST_LIB_PATH'],
      executableDir: executableDir,
      currentDirectory: Directory.current.path,
      existingFileCheck: (path) => File(path).existsSync(),
    );
  }

  /// Pure, deterministic candidate list builder exposed for cross-platform unit testing.
  static List<String> buildCandidatesForPlatform({
    required String operatingSystem,
    required String pathSeparator,
    String? overridePath,
    String? envOverridePath,
    String? executableDir,
    String? currentDirectory,
    bool Function(String path)? existingFileCheck,
  }) {
    final fileName = libraryFileNameForOs(operatingSystem);
    final sep = pathSeparator;
    final candidates = <String>[];

    void addIfNotEmpty(String? path) {
      if (path == null) return;
      final trimmed = path.trim();
      if (trimmed.isNotEmpty && !candidates.contains(trimmed)) {
        candidates.add(trimmed);
      }
    }

    addIfNotEmpty(overridePath);
    addIfNotEmpty(envOverridePath);

    // On Android, the linker resolves `libfolio_rust.so` directly from the APK's jniLibs.
    if (operatingSystem == 'android') {
      addIfNotEmpty(fileName);
      return candidates;
    }

    // On iOS / iPadOS, load the embedded `folio_rust.xcframework` dynamic framework first,
    // before `load()` falls back to `DynamicLibrary.process()` for static builds.
    if (operatingSystem == 'ios') {
      addIfNotEmpty(iosFrameworkBinaryPath);
      if (executableDir != null && executableDir.isNotEmpty) {
        addIfNotEmpty('$executableDir${sep}Frameworks$sep$iosFrameworkBinaryPath');
        addIfNotEmpty('$executableDir${sep}Frameworks${sep}libfolio_rust.dylib');
      }
      addIfNotEmpty('libfolio_rust.dylib');
      return candidates;
    }

    // On macOS, prioritize `FolioAgent.app/Contents/Frameworks/libfolio_rust.dylib`
    // (relative to `Contents/MacOS/FolioAgent` via `@executable_path/../Frameworks`),
    // followed by `@rpath`/`DYLD_LIBRARY_PATH` and workspace build outputs.
    if (operatingSystem == 'macos') {
      if (executableDir != null && executableDir.isNotEmpty) {
        addIfNotEmpty('$executableDir$sep..${sep}Frameworks$sep$fileName');
        addIfNotEmpty('$executableDir$sep$fileName');
      }
      addIfNotEmpty(fileName);
    } else {
      // Standard dynamic loader lookup (Linux $ORIGIN/lib, Windows executable dir, LD_LIBRARY_PATH).
      addIfNotEmpty(fileName);

      // Executable-adjacent lookup for desktop bundles & portable installs.
      if (executableDir != null && executableDir.isNotEmpty) {
        if (operatingSystem == 'linux') {
          addIfNotEmpty('$executableDir${sep}lib$sep$fileName');
        }
        addIfNotEmpty('$executableDir$sep$fileName');
      }
    }

    // Workspace build outputs for `flutter test` / `dart test` / `flutter run`.
    if (currentDirectory != null && currentDirectory.isNotEmpty && existingFileCheck != null) {
      final workspacePrefixes = <String>['$currentDirectory${sep}rust', '$currentDirectory$sep..$sep..${sep}rust'];
      for (final prefix in workspacePrefixes) {
        final releasePath = '$prefix${sep}target${sep}release$sep$fileName';
        if (existingFileCheck(releasePath)) {
          addIfNotEmpty(releasePath);
        }
        final debugPath = '$prefix${sep}target${sep}debug$sep$fileName';
        if (existingFileCheck(debugPath)) {
          addIfNotEmpty(debugPath);
        }
      }
    }

    return candidates;
  }
}
