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

  group('DesktopDocumentOpener', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_opener_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('opens original file path via launcher and throws StorageAccessException when file is missing', () async {
      final file = File(p.join(tempDir.path, 'notes.md'));
      await file.writeAsString('# Original');

      String? launchedPath;
      String? launchedMime;
      final opener = DesktopDocumentOpener(
        launcherOverride: (path, {mimeType}) async {
          launchedPath = path;
          launchedMime = mimeType;
        },
      );

      await opener.openExternally(DocumentLocator.nativePath(file.path), mimeType: 'text/markdown');
      expect(launchedPath, file.path);
      expect(launchedMime, 'text/markdown');

      await file.delete();
      await expectLater(() => opener.openExternally(DocumentLocator.nativePath(file.path)), throwsA(isA<StorageAccessException>()));

      await expectLater(
        () => opener.openExternally(DocumentLocator.androidSafDocument('content://example/doc/1')),
        throwsA(isA<StorageAccessException>()),
      );
    });
  });

  group('AndroidSafDocumentOpener', () {
    const channel = MethodChannel(kAndroidSafChannelName);
    final recordedCalls = <MethodCall>[];
    String? forcedErrorCode;

    setUp(() {
      recordedCalls.clear();
      forcedErrorCode = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        if (forcedErrorCode != null) {
          throw PlatformException(code: forcedErrorCode!, message: 'Simulated $forcedErrorCode');
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    test('invokes openDocument on SAF MethodChannel with original content:// URI and maps errors', () async {
      final opener = AndroidSafDocumentOpener(channel: channel);
      final safDoc = DocumentLocator.androidSafDocument('content://com.android.externalstorage.documents/document/primary%3ANotes%2Fa.md');

      await opener.openExternally(safDoc, mimeType: 'text/markdown');
      expect(recordedCalls, hasLength(1));
      expect(recordedCalls.single.method, 'openDocument');
      expect(recordedCalls.single.arguments, {'uri': safDoc.rawValue, 'mimeType': 'text/markdown'});

      forcedErrorCode = 'PERMISSION_DENIED';
      await expectLater(() => opener.openExternally(safDoc), throwsA(isA<StorageAccessException>()));

      forcedErrorCode = 'NO_APP_FOUND';
      await expectLater(() => opener.openExternally(safDoc), throwsA(isA<UserFacingException>()));
    });
  });
}
