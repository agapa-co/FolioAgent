import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';
import 'package:folio_agent/services/parsers/common/safe_zip_archive.dart';

/// Pure-Dart collector that extracts, validates, filters, and SHA-256 deduplicates
/// embedded raster images from container formats (`DOCX`, `PPTX`, `XLSX`, `EPUB`).
class EmbeddedImageCollector {
  /// Maximum single embedded image size (20 MB).
  static const int maxSingleImageBytes = 20 * 1024 * 1024;

  /// Maximum cumulative raw image bytes collected per document (64 MB).
  static const int maxTotalImageBytes = 64 * 1024 * 1024;

  /// Minimum width or height (pixels) when header dimensions are known; filters
  /// out 1px tracking spacers and tiny decorative bullets.
  static const int minImageDimension = 24;

  final int maxImages;
  final List<EmbeddedImageAsset> _assets = [];
  final Set<String> _seenHashes = {};
  final Set<String> _seenPaths = {};
  int _totalBytes = 0;

  EmbeddedImageCollector({this.maxImages = 64});

  List<EmbeddedImageAsset> get assets => List.unmodifiable(_assets);

  bool get isFull => maxImages > 0 && _assets.length >= maxImages;

  /// Attempts to read and register raster image at [zipPath] from [zip].
  /// Returns `true` if a new unique raster image was collected.
  bool collectFromZip(
    SafeZipArchive zip, {
    required String zipPath,
    required String sourceName,
    String? altText,
    int? pageNumber,
    String? heading,
    Map<String, Object?> locationMetadata = const {},
  }) {
    if (isFull) return false;
    final lowerPath = zipPath.toLowerCase();
    if (!_looksLikeSupportedRasterPath(lowerPath)) return false;
    if (!_seenPaths.add(lowerPath)) return false;

    final Uint8List? bytes;
    try {
      bytes = zip.readBytes(zipPath);
    } catch (_) {
      return false;
    }
    if (bytes == null || bytes.isEmpty || bytes.length > maxSingleImageBytes) {
      return false;
    }
    if (_totalBytes + bytes.length > maxTotalImageBytes) {
      return false;
    }

    final header = ImageCodecUtils.inspectHeader(bytes);
    if (header == null) return false;
    if ((header.width > 0 && header.width < minImageDimension) || (header.height > 0 && header.height < minImageDimension)) {
      return false;
    }

    final digest = sha256.convert(bytes).toString();
    if (!_seenHashes.add(digest)) return false;

    _totalBytes += bytes.length;
    _assets.add(
      EmbeddedImageAsset(
        bytes: bytes,
        sourceName: sourceName,
        mimeType: header.mimeType,
        width: header.width,
        height: header.height,
        altText: altText,
        pageNumber: pageNumber,
        heading: heading,
        locationMetadata: {
          ...locationMetadata,
          'mediaPath': zipPath,
          'imageFormat': header.format,
          if (header.width > 0) 'imageWidth': header.width,
          if (header.height > 0) 'imageHeight': header.height,
        },
      ),
    );
    return true;
  }

  static bool _looksLikeSupportedRasterPath(String lowerPath) {
    return lowerPath.endsWith('.png') ||
        lowerPath.endsWith('.jpg') ||
        lowerPath.endsWith('.jpeg') ||
        lowerPath.endsWith('.webp') ||
        lowerPath.endsWith('.bmp') ||
        lowerPath.endsWith('.tif') ||
        lowerPath.endsWith('.tiff');
  }
}
