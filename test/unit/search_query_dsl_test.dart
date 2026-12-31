import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/search/search.dart';

void main() {
  group('SearchQueryDslParser', () {
    test('parses all inline DSL operators and strips them from semanticQueryText', () {
      const raw =
          'type:pdf ext:md,rs,cs folder:"Specs/v2" tag:architecture collection:"Q4 Audit" '
          'after:2026-01-15 before:2026-12-31 size:>10mb size:<50mb has:notes has:highlights '
          '"exact phrase" billing -draft -"old spec"';

      final parsed = SearchQueryDslParser.parse(raw);

      expect(parsed.hasOperators, isTrue);
      expect(parsed.fileTypes, containsAll(['pdf', 'md', 'rs', 'cs']));
      expect(parsed.folderTerms, contains('Specs/v2'));
      expect(parsed.tags, contains('architecture'));
      expect(parsed.collections, contains('q4 audit'));
      expect(parsed.modifiedAfter, DateTime.utc(2026, 1, 15));
      expect(parsed.modifiedBefore, DateTime.utc(2026, 12, 31, 23, 59, 59, 999));
      expect(parsed.minFileSizeBytes, 10 * 1024 * 1024 + 1);
      expect(parsed.maxFileSizeBytes, 50 * 1024 * 1024 - 1);
      expect(parsed.hasFlags, containsAll(['notes', 'highlights']));
      expect(parsed.exactPhrases, ['exact phrase']);
      expect(parsed.excludedTerms, containsAll(['draft', 'old spec']));
      expect(parsed.freeText, '"exact phrase" billing');
      expect(parsed.semanticQueryText, 'exact phrase billing');
    });

    test('preserves negative numbers and malformed dates as plain search terms', () {
      final parsed = SearchQueryDslParser.parse('temperature -42 after:not-a-date');
      expect(parsed.excludedTerms, isEmpty);
      expect(parsed.modifiedAfter, isNull);
      expect(parsed.freeText, 'temperature -42 after:not-a-date');
    });

    test('SearchFilter merges with DSL and round-trips through JSON cleanly', () {
      final base = SearchFilter(folderIds: const {'f1'}, fileTypes: const {'pdf'}, sortOrder: SearchSortOrder.lastModifiedDesc);
      final dsl = SearchQueryDslParser.parse('ext:cs size:>=500kb after:2026-03-01 -legacy');
      final merged = base.mergeWithDsl(dsl);

      expect(merged.folderIds, {'f1'});
      expect(merged.fileTypes, containsAll(['pdf', 'cs']));
      expect(merged.minFileSizeBytes, 500 * 1024);
      expect(merged.modifiedAfter, DateTime.utc(2026, 3, 1));
      expect(merged.excludedTerms, contains('legacy'));

      final restored = SearchFilter.fromJson(merged.toJson());
      expect(restored.folderIds, merged.folderIds);
      expect(restored.fileTypes, merged.fileTypes);
      expect(restored.minFileSizeBytes, merged.minFileSizeBytes);
      expect(restored.modifiedAfter, merged.modifiedAfter);
      expect(restored.excludedTerms, merged.excludedTerms);
      expect(restored.sortOrder, SearchSortOrder.lastModifiedDesc);
    });
  });
}
