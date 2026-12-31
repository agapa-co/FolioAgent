import 'package:folio_agent/domain/documents/entities/folder_exclusion.dart';

/// Pure-Dart matcher for folder subpath and glob exclusions.
///
/// Supports:
/// - Exact relative paths (`notes/private.txt`, `drafts/todo.md`)
/// - Directory names or relative directory prefixes (`node_modules`, `.git`, `build/cache`)
/// - Wildcard globs (`*.tmp`, `**/*.bak`, `temp_?.csv`, `archive/**`)
///
/// Path separators are normalized to `/` before matching so rules work
/// consistently across Windows, Linux, and Android SAF relative paths.
class ExclusionMatcher {
  final List<FolderExclusion> exclusions;
  final bool caseSensitive;

  const ExclusionMatcher(this.exclusions, {this.caseSensitive = false});

  /// Normalizes a relative path by converting backslashes to `/`, collapsing
  /// repeated slashes, and stripping leading/trailing slashes.
  static String normalizeRelativePath(String path) {
    var normalized = path.trim().replaceAll(r'\', '/');
    while (normalized.contains('//')) {
      normalized = normalized.replaceAll('//', '/');
    }
    if (normalized.startsWith('./')) {
      normalized = normalized.substring(2);
    }
    while (normalized.startsWith('/')) {
      normalized = normalized.substring(1);
    }
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  /// Returns a root-anchored exact-file exclusion pattern (prefixed with `/`)
  /// matching ONLY [relativePath] literally, without glob expansion and without
  /// matching same-named files inside nested subdirectories.
  static String exactFilePattern(String relativePath) {
    final normalized = normalizeRelativePath(relativePath);
    return normalized.isEmpty ? '' : '/$normalized';
  }

  /// Returns `true` if [relativePath] (relative to the indexed folder root)
  /// matches any exclusion rule.
  bool isExcluded(String relativePath, {bool isDirectory = false}) {
    if (exclusions.isEmpty) return false;
    final normalizedPath = normalizeRelativePath(relativePath);
    if (normalizedPath.isEmpty) return false;

    final segments = normalizedPath.split('/');
    for (final rule in exclusions) {
      if (_matchesRule(normalizedPath, segments, rule, isDirectory: isDirectory)) {
        return true;
      }
    }
    return false;
  }

  bool _matchesRule(String normalizedPath, List<String> segments, FolderExclusion rule, {required bool isDirectory}) {
    final trimmedRaw = rule.pattern.trim().replaceAll(r'\', '/');
    final isRootAnchoredExact = !rule.isDirectory && trimmedRaw.startsWith('/');
    final rawPattern = normalizeRelativePath(rule.pattern);
    if (rawPattern.isEmpty) return false;

    if (isRootAnchoredExact) {
      return !isDirectory && _equals(normalizedPath, rawPattern);
    }

    final hasGlob = rawPattern.contains('*') || rawPattern.contains('?');
    final hasSlash = rawPattern.contains('/');

    if (rule.isDirectory && !hasGlob) {
      if (!hasSlash) {
        // Match any path segment equal to the directory name (e.g. `.git`, `node_modules`).
        return segments.any((seg) => _equals(seg, rawPattern));
      }
      // Match the directory prefix itself or any descendant beneath it.
      return _equals(normalizedPath, rawPattern) || _startsWithPrefix(normalizedPath, '$rawPattern/');
    }

    if (!hasGlob) {
      if (!hasSlash) {
        // Exact basename match, or directory segment match if path descends through it.
        return segments.any((seg) => _equals(seg, rawPattern));
      }
      return _equals(normalizedPath, rawPattern) || _startsWithPrefix(normalizedPath, '$rawPattern/');
    }

    final regex = _globToRegExp(rawPattern, caseSensitive: caseSensitive);
    if (!hasSlash) {
      // Single-segment glob (e.g. `*.tmp`) applies to the filename / any directory segment.
      return segments.any(regex.hasMatch);
    }
    return regex.hasMatch(normalizedPath);
  }

  bool _equals(String a, String b) => caseSensitive ? a == b : a.toLowerCase() == b.toLowerCase();

  bool _startsWithPrefix(String value, String prefix) =>
      caseSensitive ? value.startsWith(prefix) : value.toLowerCase().startsWith(prefix.toLowerCase());

  static RegExp _globToRegExp(String pattern, {required bool caseSensitive}) {
    final buffer = StringBuffer('^');
    var i = 0;
    while (i < pattern.length) {
      final char = pattern[i];
      if (char == '*') {
        final isDoubleStar = i + 1 < pattern.length && pattern[i + 1] == '*';
        if (isDoubleStar) {
          final hasTrailingSlash = i + 2 < pattern.length && pattern[i + 2] == '/';
          if (hasTrailingSlash) {
            // `**/` matches zero or more directories.
            buffer.write('(?:.*/)?');
            i += 3;
          } else {
            buffer.write('.*');
            i += 2;
          }
        } else {
          buffer.write('[^/]*');
          i += 1;
        }
      } else if (char == '?') {
        buffer.write('[^/]');
        i += 1;
      } else {
        buffer.write(RegExp.escape(char));
        i += 1;
      }
    }
    buffer.write(r'$');
    return RegExp(buffer.toString(), caseSensitive: caseSensitive);
  }
}
