import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/document_locator.dart';

void main() {
  group('DocumentLocator', () {
    test('Given a POSIX path, When created, Then extracts leaf label and preserves raw value', () {
      final locator = DocumentLocator.nativePath('/home/alice/Documents/specs/');

      expect(locator.kind, DocumentLocatorKind.nativePath);
      expect(locator.isNativePath, isTrue);
      expect(locator.isAndroidSaf, isFalse);
      expect(locator.rawValue, '/home/alice/Documents/specs/');
      expect(locator.displayLabel, 'specs');
    });

    test('Given Windows drive and UNC paths, When created, Then handles backslashes without POSIX assumptions', () {
      final driveFile = DocumentLocator.nativePath(r'D:\Archive\2026\report.pdf');
      final uncFolder = DocumentLocator.nativePath(r'\\fileserver\engineering\manuals');

      expect(driveFile.displayLabel, 'report.pdf');
      expect(uncFolder.displayLabel, 'manuals');
      expect(driveFile.displayPath, r'D:\Archive\2026\report.pdf');
    });

    test('Given Android SAF tree and document URIs, When created, Then decodes display labels and keeps rootTreeUri', () {
      const treeUri = 'content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FWork';
      const docUri =
          'content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FWork/document/primary%3ADocuments%2FWork%2Fnotes.md';

      final tree = DocumentLocator.androidSafTree(treeUri);
      final doc = DocumentLocator.androidSafDocument(docUri, rootTreeUri: treeUri);

      expect(tree.isAndroidSaf, isTrue);
      expect(tree.displayLabel, 'Work');
      expect(tree.rootTreeUri, treeUri);

      expect(doc.isAndroidSaf, isTrue);
      expect(doc.displayLabel, 'notes.md');
      expect(doc.rootTreeUri, treeUri);
    });

    test('Given invalid raw values, When constructed, Then throws ArgumentError', () {
      expect(() => DocumentLocator.nativePath('   '), throwsArgumentError);
      expect(() => DocumentLocator.androidSafTree('/not/a/content/uri'), throwsArgumentError);
      expect(() => DocumentLocator.androidSafDocument('file:///tmp/a.txt'), throwsArgumentError);
    });

    test('Given stored kind and raw value, When restored via fromStored, Then equals original locator', () {
      const treeUri = 'content://com.android.externalstorage.documents/tree/primary%3ANotes';
      const docUri = 'content://com.android.externalstorage.documents/tree/primary%3ANotes/document/primary%3ANotes%2Ftodo.txt';
      final original = DocumentLocator.androidSafDocument(docUri, rootTreeUri: treeUri);

      final restored = DocumentLocator.fromStored(
        rawValue: original.rawValue,
        kindKey: original.kind.name,
        rootTreeUri: original.rootTreeUri,
      );

      expect(restored, equals(original));
      expect(restored.hashCode, equals(original.hashCode));
    });
  });
}
