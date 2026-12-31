import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/app_version_info.dart';

void main() {
  group('AppVersionInfo', () {
    test('formats version and build number labels accurately', () {
      const info = AppVersionInfo(appName: 'FolioAgent', packageName: 'dev.agapa.folioagent', version: '0.2.1', buildNumber: '13');

      expect(info.hasVersion, isTrue);
      expect(info.displayAppName, 'FolioAgent');
      expect(info.shortLabel, 'v0.2.1');
      expect(info.fullLabel, 'v0.2.1 (13)');
      expect(info.versionWithBuild, '0.2.1+13');
      expect(info.copyableSummary, 'FolioAgent v0.2.1 (13)');
    });

    test('omits build number when blank', () {
      const info = AppVersionInfo(appName: 'FolioAgent', packageName: 'dev.agapa.folioagent', version: '1.0.0', buildNumber: '');

      expect(info.hasVersion, isTrue);
      expect(info.shortLabel, 'v1.0.0');
      expect(info.fullLabel, 'v1.0.0');
      expect(info.versionWithBuild, '1.0.0');
      expect(info.copyableSummary, 'FolioAgent v1.0.0');
    });

    test('falls back cleanly for unknown or blank metadata', () {
      expect(AppVersionInfo.unknown.hasVersion, isFalse);
      expect(AppVersionInfo.unknown.displayAppName, 'FolioAgent');
      expect(AppVersionInfo.unknown.shortLabel, isEmpty);
      expect(AppVersionInfo.unknown.fullLabel, isEmpty);
      expect(AppVersionInfo.unknown.versionWithBuild, isEmpty);
      expect(AppVersionInfo.unknown.copyableSummary, 'FolioAgent');

      const blankName = AppVersionInfo(appName: '  ', packageName: 'folio_agent', version: '0.2.1', buildNumber: '13');
      expect(blankName.displayAppName, 'FolioAgent');
      expect(blankName.copyableSummary, 'FolioAgent v0.2.1 (13)');
    });

    test('implements value equality and hashCode', () {
      const a = AppVersionInfo(appName: 'FolioAgent', packageName: 'folio_agent', version: '0.2.1', buildNumber: '13');
      const b = AppVersionInfo(appName: 'FolioAgent', packageName: 'folio_agent', version: '0.2.1', buildNumber: '13');
      const c = AppVersionInfo(appName: 'FolioAgent', packageName: 'folio_agent', version: '0.2.2', buildNumber: '14');

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });
}
