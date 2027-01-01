import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(kAndroidSafChannelName);
  const treeUri = 'content://com.android.externalstorage.documents/tree/primary%3ADocuments';
  const docUri = 'content://com.android.externalstorage.documents/tree/primary%3ADocuments/document/primary%3ADocuments%2Fnote.md';
  const ignoredUri = 'content://com.android.externalstorage.documents/tree/primary%3ADocuments/document/primary%3ADocuments%2Fcache.tmp';

  late List<MethodCall> recordedCalls;

  setUp(() {
    recordedCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      recordedCalls.add(call);
      switch (call.method) {
        case 'pickFolder':
          return {'uri': treeUri, 'displayName': 'Documents'};
        case 'pickFiles':
          return [
            {'uri': docUri, 'displayName': 'note.md', 'mimeType': 'text/markdown', 'sizeBytes': 42},
          ];
        case 'checkFolderAccess':
          return 'accessible';
        case 'checkFileAvailability':
          return 'permissionRevoked';
        case 'releaseFolderPermission':
          return null;
        case 'listFilesRecursively':
          return [
            {
              'uri': docUri,
              'rootTreeUri': treeUri,
              'relativePath': 'note.md',
              'fileName': 'note.md',
              'mimeType': 'text/markdown',
              'fileSize': 42,
              'lastModifiedMs': 1700000000000,
            },
            {
              'uri': ignoredUri,
              'rootTreeUri': treeUri,
              'relativePath': 'cache.tmp',
              'fileName': 'cache.tmp',
              'mimeType': 'application/octet-stream',
              'fileSize': 10,
              'lastModifiedMs': 1700000000000,
            },
          ];
        case 'readChunk':
          final offset = (call.arguments as Map)['offset'] as int;
          final payload = utf8.encode('SAF stream payload');
          if (offset >= payload.length) return Uint8List(0);
          return Uint8List.fromList(payload.sublist(offset));
        default:
          throw PlatformException(code: 'UNSUPPORTED', message: 'Unknown method');
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  group('Android SAF adapters', () {
    test('Given SAF channel, When picking folder and files, Then returns SAF DocumentLocators', () async {
      final folderPicker = AndroidSafFolderPicker(channel: channel);
      final filePicker = AndroidSafFilePicker(channel: channel);

      final pickedFolder = await folderPicker.pickFolder();
      expect(pickedFolder, isNotNull);
      expect(pickedFolder!.displayName, 'Documents');
      expect(pickedFolder.locator, DocumentLocator.androidSafTree(treeUri));

      // Re-grant flow passes initialUri hint so Android opens SAF picker near the revoked tree.
      final regranted = await folderPicker.pickFolder(initialLocator: DocumentLocator.androidSafTree(treeUri));
      expect(regranted?.locator, DocumentLocator.androidSafTree(treeUri));
      expect((recordedCalls.last.arguments as Map)['initialUri'], treeUri);

      final pickedFile = await filePicker.pickFile();
      expect(pickedFile, isNotNull);
      expect(pickedFile!.displayName, 'note.md');
      expect(pickedFile.locator, DocumentLocator.androidSafDocument(docUri));
    });

    test('Given SAF tree with exclusions, When listing and streaming, Then filters exclusions and reads stream cleanly', () async {
      final adapter = AndroidSafFileSystemAdapter(channel: channel);
      final treeLocator = DocumentLocator.androidSafTree(treeUri);

      expect(await adapter.checkFolderAccess(treeLocator), FolderAccessStatus.accessible);
      expect(await adapter.checkFileAvailability(DocumentLocator.androidSafDocument(docUri)), FileAvailabilityStatus.permissionRevoked);

      final entries = await adapter
          .listFilesRecursively(
            treeLocator,
            exclusions: [FolderExclusion(id: 'e1', folderId: 'f1', pattern: '*.tmp', createdAt: DateTime.utc(2026))],
          )
          .toList();

      expect(entries, hasLength(1));
      expect(entries.first.fileName, 'note.md');
      expect(entries.first.locator.rootTreeUri, treeUri);

      final bytes = await adapter.openReadStream(entries.first.locator).expand((chunk) => chunk).toList();
      expect(utf8.decode(bytes), 'SAF stream payload');

      await adapter.releaseFolderPermission(treeLocator);
      expect(recordedCalls.any((c) => c.method == 'releaseFolderPermission'), isTrue);
    });

    test('Given PlatformException from SAF channel, When picking folder, Then wraps in StorageAccessException', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'PERMISSION_DENIED', message: 'SAF access denied');
      });

      final folderPicker = AndroidSafFolderPicker(channel: channel);
      await expectLater(folderPicker.pickFolder(), throwsA(isA<StorageAccessException>()));
    });

    test('Given SAF copyToFile support, When copying with transferId, Then reports progress callbacks and returns SHA-256', () async {
      final tempDir = await Directory.systemTemp.createTemp('saf_copy_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final destFile = File('${tempDir.path}/model.gguf');

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'copyToFile') {
          final args = call.arguments as Map;
          final transferId = args['transferId'] as String?;
          if (transferId != null) {
            final bytes = const StandardMethodCodec().encodeMethodCall(
              MethodCall('onCopyProgress', {'transferId': transferId, 'bytesCopied': 1024}),
            );
            await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
              kAndroidSafChannelName,
              bytes,
              (_) {},
            );
          }
          return {'bytesCopied': 2048, 'sha256': 'ABCDEF0123456789'};
        }
        throw PlatformException(code: 'UNSUPPORTED', message: 'Unsupported');
      });

      final adapter = AndroidSafFileSystemAdapter(channel: channel);
      final progressUpdates = <int>[];
      final result = await adapter.copyToFileWithSha256(
        DocumentLocator.androidSafDocument(docUri),
        destFile,
        transferId: 'tx-1',
        onProgress: progressUpdates.add,
      );

      expect(result, isNotNull);
      expect(result!.bytesCopied, 2048);
      expect(result.sha256, 'abcdef0123456789');
      expect(progressUpdates, [1024]);
    });

    test('Given SAF saveFromFile and computeSha256 support, Then streams export progress and returns lowercase hash', () async {
      final tempDir = await Directory.systemTemp.createTemp('saf_save_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final srcFile = File('${tempDir.path}/qwen.gguf')..writeAsBytesSync([1, 2, 3, 4]);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'saveFromFile') {
          final args = call.arguments as Map;
          final transferId = args['transferId'] as String?;
          if (transferId != null) {
            final bytes = const StandardMethodCodec().encodeMethodCall(
              MethodCall('onCopyProgress', {'transferId': transferId, 'bytesCopied': 4}),
            );
            await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
              kAndroidSafChannelName,
              bytes,
              (_) {},
            );
          }
          return {'uri': docUri, 'displayName': 'qwen.gguf', 'bytesWritten': 4};
        }
        if (call.method == 'computeSha256') {
          return 'DEADBEEF1234';
        }
        throw PlatformException(code: 'UNSUPPORTED', message: 'Unsupported');
      });

      final adapter = AndroidSafFileSystemAdapter(channel: channel);
      final progress = <int>[];
      final saved = await adapter.saveFileToUserDestination(
        srcFile,
        suggestedName: 'qwen.gguf',
        transferId: 'save-1',
        onProgress: progress.add,
      );

      expect(saved, isNotNull);
      expect(saved!.destinationLabel, 'qwen.gguf');
      expect(saved.uri, docUri);
      expect(saved.bytesWritten, 4);
      expect(progress, [4]);

      final hash = await adapter.computeSha256(DocumentLocator.androidSafDocument(docUri));
      expect(hash, 'deadbeef1234');
    });

    test('Given SAF extractZipFromUri support, When extracting ZIP with transferId, Then reports progress and returns files', () async {
      final tempDir = await Directory.systemTemp.createTemp('saf_zip_extract_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'extractZipFromUri') {
          final args = call.arguments as Map;
          final transferId = args['transferId'] as String?;
          if (transferId != null) {
            final bytes = const StandardMethodCodec().encodeMethodCall(
              MethodCall('onCopyProgress', {'transferId': transferId, 'bytesCopied': 4096}),
            );
            await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
              kAndroidSafChannelName,
              bytes,
              (_) {},
            );
          }
          return {
            'files': ['model.onnx', 'tokenizer.json'],
            'totalBytes': 8192,
          };
        }
        throw PlatformException(code: 'UNSUPPORTED', message: 'Unsupported');
      });

      final adapter = AndroidSafFileSystemAdapter(channel: channel);
      final progress = <int>[];
      final result = await adapter.extractZipToDirectory(
        DocumentLocator.androidSafDocument(docUri),
        tempDir,
        transferId: 'zip-tx-1',
        onProgress: progress.add,
      );

      expect(result, isNotNull);
      expect(result!.files, ['model.onnx', 'tokenizer.json']);
      expect(result.totalBytes, 8192);
      expect(progress, [4096]);
    });
  });
}
