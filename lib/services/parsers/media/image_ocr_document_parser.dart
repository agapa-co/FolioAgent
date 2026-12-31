import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';

/// Replaceable offline OCR image parser indexing `PNG`, `JPG`, `JPEG`, `WEBP`,
/// `BMP`, and `TIFF` documents with normalized bounding boxes.
class ImageOcrDocumentParser implements IDocumentParser {
  static const int maxWordsStoredPerBlock = 160;

  final IOcrEngine _ocrEngine;
  final OcrConfig _ocrConfig;

  const ImageOcrDocumentParser({required IOcrEngine ocrEngine, OcrConfig ocrConfig = const OcrConfig()})
    : _ocrEngine = ocrEngine,
      _ocrConfig = ocrConfig;

  @override
  String get id => 'image';

  @override
  String get formatName => 'Image (OCR)';

  @override
  Set<String> get supportedExtensions => const {'png', 'jpg', 'jpeg', 'webp', 'bmp', 'tif', 'tiff'};

  @override
  Set<String> get supportedMimeTypes => const {'image/png', 'image/jpeg', 'image/webp', 'image/bmp', 'image/x-ms-bmp', 'image/tiff'};

  @override
  int get maxFileBytes => DocumentParseInput.unlimitedMaxBytes;

  @override
  bool get runsInDedicatedWorker => true;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final ext = _extensionOf(fileName);
    if (supportedExtensions.contains(ext)) return true;
    return supportedMimeTypes.contains(mimeType.toLowerCase());
  }

  @override
  Future<ExtractedDocument> parse(DocumentParseInput input) async {
    final bytes = input.bytes;
    final effectiveLimit = input.maxBytes > 0 ? input.maxBytes : maxFileBytes;
    if (bytes.isEmpty) {
      throw DocumentParseException('Image file is empty.', locator: input.locator, format: id);
    }
    if (effectiveLimit > 0 && bytes.length > effectiveLimit) {
      final limitMb = (effectiveLimit / (1024 * 1024)).toStringAsFixed(1);
      throw DocumentParseException('Image exceeds the $limitMb MB indexing size limit.', locator: input.locator, format: id);
    }

    final header = ImageCodecUtils.inspectHeader(bytes);
    if (header == null) {
      throw DocumentParseException('File is not a supported or valid image format.', locator: input.locator, format: id);
    }

    if (!_ocrConfig.enabled) {
      return ExtractedDocument(
        rawText: '',
        format: id,
        encoding: header.format,
        metadata: {'ocrDisabled': true, 'imageFormat': header.format, 'imageWidth': header.width, 'imageHeight': header.height},
        blocks: const [],
      );
    }

    final OcrResult ocrResult;
    try {
      ocrResult = await _ocrEngine.recognize(
        OcrImageInput.encoded(
          bytes: bytes,
          sourceName: input.locator ?? input.fileName,
          mimeType: header.mimeType,
          width: header.width > 0 ? header.width : null,
          height: header.height > 0 ? header.height : null,
        ),
        languages: _ocrConfig.effectiveLanguages,
      );
    } on OcrException catch (e) {
      throw DocumentParseException(e.message, locator: input.locator, format: id, cause: e);
    }

    final imageWidth = ocrResult.imageWidth > 0 ? ocrResult.imageWidth : header.width;
    final imageHeight = ocrResult.imageHeight > 0 ? ocrResult.imageHeight : header.height;

    final rawBuffer = StringBuffer();
    final blocks = <ExtractedBlock>[];

    for (var i = 0; i < ocrResult.blocks.length; i++) {
      final block = ocrResult.blocks[i];
      final cleaned = block.text.trim();
      if (cleaned.isEmpty) continue;

      if (rawBuffer.isNotEmpty) {
        rawBuffer.write('\n\n');
      }
      final startOffset = rawBuffer.length;
      rawBuffer.write(cleaned);
      final endOffset = rawBuffer.length;

      blocks.add(
        ExtractedBlock(
          type: ExtractedBlockType.paragraph,
          text: cleaned,
          startOffset: startOffset,
          endOffset: endOffset,
          locationMetadata: {
            'kind': 'image',
            'isOcr': true,
            'ocrBlockIndex': i,
            'ocrEngine': ocrResult.engineName,
            'ocrLanguage': ocrResult.languageCode,
            'imageWidth': imageWidth,
            'imageHeight': imageHeight,
            'ocrBbox': block.boundingBox.toJson(),
            if (block.words.isNotEmpty) 'ocrWords': [for (final w in block.words.take(maxWordsStoredPerBlock)) w.toCompactJson()],
          },
        ),
      );
    }

    return ExtractedDocument(
      rawText: rawBuffer.toString(),
      format: id,
      encoding: header.format,
      metadata: {
        'isOcr': true,
        'imageFormat': header.format,
        'imageWidth': imageWidth,
        'imageHeight': imageHeight,
        'ocrEngine': ocrResult.engineName,
        'ocrLanguage': ocrResult.languageCode,
        'ocrBlockCount': blocks.length,
      },
      blocks: blocks,
    );
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
