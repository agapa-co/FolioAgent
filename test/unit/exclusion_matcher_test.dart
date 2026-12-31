import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/documents/entities/exclusion_matcher.dart';
import 'package:folio_agent/domain/documents/entities/folder_exclusion.dart';

FolderExclusion _rule(String pattern, {bool isDirectory = false}) {
  return FolderExclusion(id: pattern, folderId: 'folder-1', pattern: pattern, isDirectory: isDirectory, createdAt: DateTime.utc(2026));
}

void main() {
  group('ExclusionMatcher', () {
    test('Given directory segment rules, When matching nested files or directories, Then excludes matching subtrees', () {
      final matcher = ExclusionMatcher([
        _rule('node_modules', isDirectory: true),
        _rule('.git', isDirectory: true),
        _rule('build/cache', isDirectory: true),
      ]);

      expect(matcher.isExcluded('node_modules', isDirectory: true), isTrue);
      expect(matcher.isExcluded('packages/app/node_modules/pkg/index.js'), isTrue);
      expect(matcher.isExcluded('.git/HEAD'), isTrue);
      expect(matcher.isExcluded('build/cache/index.bin'), isTrue);
      expect(matcher.isExcluded('build/output/readme.md'), isFalse);
      expect(matcher.isExcluded('src/main.dart'), isFalse);
    });

    test('Given wildcard glob rules, When matching paths, Then supports *, **, and ?', () {
      final matcher = ExclusionMatcher([_rule('*.tmp'), _rule('drafts/**'), _rule('**/*.bak'), _rule('logs/run_?.txt')]);

      expect(matcher.isExcluded('scratch.tmp'), isTrue);
      expect(matcher.isExcluded('nested/dir/scratch.tmp'), isTrue);
      expect(matcher.isExcluded('drafts/v1/notes.md'), isTrue);
      expect(matcher.isExcluded('a/b/c/data.bak'), isTrue);
      expect(matcher.isExcluded('root.bak'), isTrue);
      expect(matcher.isExcluded('logs/run_1.txt'), isTrue);
      expect(matcher.isExcluded('logs/run_12.txt'), isFalse);
      expect(matcher.isExcluded('docs/final.md'), isFalse);
    });

    test('Given Windows backslashes, When matching relative paths, Then normalizes separators cleanly', () {
      final matcher = ExclusionMatcher([_rule(r'private\secrets')]);

      expect(matcher.isExcluded(r'private\secrets\keys.txt'), isTrue);
      expect(matcher.isExcluded('private/secrets/keys.txt'), isTrue);
    });

    test('Given caseSensitive flag, When matching patterns, Then respects case sensitivity', () {
      final insensitive = ExclusionMatcher([_rule('*.TMP')], caseSensitive: false);
      final sensitive = ExclusionMatcher([_rule('*.TMP')], caseSensitive: true);

      expect(insensitive.isExcluded('file.tmp'), isTrue);
      expect(sensitive.isExcluded('file.tmp'), isFalse);
      expect(sensitive.isExcluded('file.TMP'), isTrue);
    });
  });
}
