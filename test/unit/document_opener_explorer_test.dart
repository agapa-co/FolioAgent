import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_document_opener.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Request #4: OS explorer reveal in DesktopDocumentOpener & AndroidSafDocumentOpener', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_explorer_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('DesktopDocumentOpener exposes supportsRevealInExplorer and invokes explorer launcher for existing file', () async {
      final file = File(p.join(tempDir.path, 'quarterly report.pdf'));
      await file.writeAsString('%PDF-1.7');

      String? revealedPath;
      final opener = DesktopDocumentOpener(
        explorerLauncherOverride: (path) async {
          revealedPath = path;
        },
      );

      expect(opener.supportsRevealInExplorer, isTrue);
      await opener.revealInExplorer(DocumentLocator.nativePath(file.path));
      expect(revealedPath, file.path);

      // Missing file fails cleanly with StorageAccessException.
      await file.delete();
      await expectLater(() => opener.revealInExplorer(DocumentLocator.nativePath(file.path)), throwsA(isA<StorageAccessException>()));

      // Non-native SAF URI is rejected on desktop.
      await expectLater(
        () => opener.revealInExplorer(DocumentLocator.androidSafDocument('content://example/doc/9')),
        throwsA(isA<StorageAccessException>()),
      );
    });

    test('AndroidSafDocumentOpener reports supportsRevealInExplorer == false and throws UserFacingException', () async {
      const channel = MethodChannel(kAndroidSafChannelName);
      final opener = AndroidSafDocumentOpener(channel: channel);

      expect(opener.supportsRevealInExplorer, isFalse);
      await expectLater(
        () => opener.revealInExplorer(DocumentLocator.androidSafDocument('content://example/doc/1')),
        throwsA(isA<UserFacingException>()),
      );
    });
  });
}
