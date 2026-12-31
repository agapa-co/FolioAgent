import 'dart:typed_data';

import 'package:folio_rust/folio_rust.dart';

/// Basic validated header metadata inspected from raw image bytes.
class ImageHeaderInfo {
  final String format;
  final String mimeType;
  final int width;
  final int height;

  const ImageHeaderInfo({required this.format, required this.mimeType, required this.width, required this.height});
}

/// Pure-Dart image header inspection & lossless BGRA-to-BMP encoding utilities
/// shared by offline OCR adapters and [ImageOcrDocumentParser].
abstract final class ImageCodecUtils {
  /// Validates magic bytes and reads `(width, height)` for `PNG`, `JPEG`, `WEBP`,
  /// `BMP`, and `TIFF` images without external image libraries.
  static ImageHeaderInfo? inspectHeader(Uint8List bytes) {
    if (bytes.length < 8) return null;

    // PNG: 89 50 4E 47 0D 0A 1A 0A, followed by IHDR chunk with width/height at offsets 16..23.
    if (bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      final bd = ByteData.sublistView(bytes);
      final width = bd.getUint32(16, Endian.big);
      final height = bd.getUint32(20, Endian.big);
      return ImageHeaderInfo(format: 'png', mimeType: 'image/png', width: width, height: height);
    }

    // BMP: 'B' 'M', width & signed height in DIB header at offsets 18..25.
    if (bytes.length >= 26 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      final bd = ByteData.sublistView(bytes);
      final width = bd.getInt32(18, Endian.little).abs();
      final height = bd.getInt32(22, Endian.little).abs();
      return ImageHeaderInfo(format: 'bmp', mimeType: 'image/bmp', width: width, height: height);
    }

    // JPEG: FF D8 FF... scan for SOF0/SOF1/SOF2/SOF3/SOF5..SOF15 markers.
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      final dims = _parseJpegDimensions(bytes);
      return ImageHeaderInfo(format: 'jpeg', mimeType: 'image/jpeg', width: dims.width, height: dims.height);
    }

    // WEBP: 'RIFF' <len> 'WEBP'
    if (bytes.length >= 30 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      final dims = _parseWebpDimensions(bytes);
      return ImageHeaderInfo(format: 'webp', mimeType: 'image/webp', width: dims.width, height: dims.height);
    }

    // TIFF: 'II*\0' (little-endian) or 'MM\0*' (big-endian)
    final isLittleTiff = bytes[0] == 0x49 && bytes[1] == 0x49 && bytes[2] == 0x2A && bytes[3] == 0x00;
    final isBigTiff = bytes[0] == 0x4D && bytes[1] == 0x4D && bytes[2] == 0x00 && bytes[3] == 0x2A;
    if (isLittleTiff || isBigTiff) {
      final dims = _parseTiffDimensions(bytes, isLittleTiff ? Endian.little : Endian.big);
      return ImageHeaderInfo(format: 'tiff', mimeType: 'image/tiff', width: dims.width, height: dims.height);
    }

    return null;
  }

  /// Encodes a top-down BGRA8888 raw pixel buffer (e.g. from PDFium
  /// `IDocumentRenderSession.renderPage`) into a standard uncompressed 24-bit
  /// bottom-up Windows BMP byte buffer, alpha-composited over a white page
  /// background for crisp offline OCR.
  static Uint8List encodeBgraToBmp(Uint8List bgraPixels, {required int width, required int height}) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Bitmap dimensions must be positive ($width x $height).');
    }
    final expectedMinLength = width * height * 4;
    if (bgraPixels.length < expectedMinLength) {
      throw ArgumentError('BGRA buffer too short: expected at least $expectedMinLength bytes, got ${bgraPixels.length}.');
    }

    // Native Rust BGRA->BMP encoder fast-path.
    final native = FolioRustEngine.tryLoad();
    if (native != null) {
      try {
        return FolioRustVision(native).encodeBgraToBmp(bgraPixels, width: width, height: height);
      } catch (_) {}
    }

    final rowStride = ((width * 3) + 3) & ~3; // 4-byte aligned scanlines
    final pixelDataSize = rowStride * height;
    const headerSize = 54; // 14-byte BITMAPFILEHEADER + 40-byte BITMAPINFOHEADER
    final fileSize = headerSize + pixelDataSize;

    final out = Uint8List(fileSize);
    final bd = ByteData.sublistView(out);

    // BITMAPFILEHEADER (14 bytes)
    out[0] = 0x42; // 'B'
    out[1] = 0x4D; // 'M'
    bd.setUint32(2, fileSize, Endian.little);
    bd.setUint32(6, 0, Endian.little);
    bd.setUint32(10, headerSize, Endian.little);

    // BITMAPINFOHEADER (40 bytes)
    bd.setUint32(14, 40, Endian.little); // header size
    bd.setInt32(18, width, Endian.little);
    bd.setInt32(22, height, Endian.little); // positive = bottom-up rows (universally supported)
    bd.setUint16(26, 1, Endian.little); // planes
    bd.setUint16(28, 24, Endian.little); // 24-bit BGR
    bd.setUint32(30, 0, Endian.little); // BI_RGB (uncompressed)
    bd.setUint32(34, pixelDataSize, Endian.little);
    bd.setInt32(38, 5669, Endian.little); // ~144 DPI X pixels/meter
    bd.setInt32(42, 5669, Endian.little); // ~144 DPI Y pixels/meter
    bd.setUint32(46, 0, Endian.little);
    bd.setUint32(50, 0, Endian.little);

    for (var y = 0; y < height; y++) {
      final srcRowStart = (height - 1 - y) * width * 4;
      final dstRowStart = headerSize + y * rowStride;
      for (var x = 0; x < width; x++) {
        final s = srcRowStart + x * 4;
        final d = dstRowStart + x * 3;
        final b = bgraPixels[s];
        final g = bgraPixels[s + 1];
        final r = bgraPixels[s + 2];
        final a = bgraPixels[s + 3];
        if (a == 255) {
          out[d] = b;
          out[d + 1] = g;
          out[d + 2] = r;
        } else if (a == 0) {
          out[d] = 255;
          out[d + 1] = 255;
          out[d + 2] = 255;
        } else {
          final inv = 255 - a;
          out[d] = (b * a + 255 * inv) ~/ 255;
          out[d + 1] = (g * a + 255 * inv) ~/ 255;
          out[d + 2] = (r * a + 255 * inv) ~/ 255;
        }
      }
    }

    return out;
  }

  static ({int width, int height}) _parseJpegDimensions(Uint8List bytes) {
    var offset = 2;
    while (offset + 4 < bytes.length) {
      if (bytes[offset] != 0xFF) {
        offset += 1;
        continue;
      }
      while (offset < bytes.length && bytes[offset] == 0xFF) {
        offset += 1;
      }
      if (offset >= bytes.length) break;
      final marker = bytes[offset];
      offset += 1;

      if (marker == 0xD9 || marker == 0xDA) break; // EOI / SOS
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8)) continue; // standalone

      if (offset + 2 > bytes.length) break;
      final segmentLen = (bytes[offset] << 8) | bytes[offset + 1];
      if (segmentLen < 2 || offset + segmentLen > bytes.length) break;

      final isSof =
          (marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF);
      if (isSof && offset + 7 < bytes.length) {
        final height = (bytes[offset + 3] << 8) | bytes[offset + 4];
        final width = (bytes[offset + 5] << 8) | bytes[offset + 6];
        return (width: width, height: height);
      }
      offset += segmentLen;
    }
    return (width: 0, height: 0);
  }

  static ({int width, int height}) _parseWebpDimensions(Uint8List bytes) {
    final chunkTag = String.fromCharCodes(bytes.sublist(12, 16));
    if (chunkTag == 'VP8X' && bytes.length >= 30) {
      final w = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
      final h = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
      return (width: w, height: h);
    }
    if (chunkTag == 'VP8 ' && bytes.length >= 30 && bytes[23] == 0x9D && bytes[24] == 0x01 && bytes[25] == 0x2A) {
      final w = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
      final h = (bytes[28] | (bytes[29] << 8)) & 0x3FFF;
      return (width: w, height: h);
    }
    if (chunkTag == 'VP8L' && bytes.length >= 25 && bytes[20] == 0x2F) {
      final bits = bytes[21] | (bytes[22] << 8) | (bytes[23] << 16) | (bytes[24] << 24);
      final w = (bits & 0x3FFF) + 1;
      final h = ((bits >> 14) & 0x3FFF) + 1;
      return (width: w, height: h);
    }
    return (width: 0, height: 0);
  }

  static ({int width, int height}) _parseTiffDimensions(Uint8List bytes, Endian endian) {
    if (bytes.length < 8) return (width: 0, height: 0);
    final bd = ByteData.sublistView(bytes);
    final ifdOffset = bd.getUint32(4, endian);
    if (ifdOffset < 8 || ifdOffset + 2 > bytes.length) return (width: 0, height: 0);
    final entryCount = bd.getUint16(ifdOffset, endian);
    var width = 0;
    var height = 0;
    var pos = ifdOffset + 2;
    for (var i = 0; i < entryCount && pos + 12 <= bytes.length; i++, pos += 12) {
      final tag = bd.getUint16(pos, endian);
      final fieldType = bd.getUint16(pos + 2, endian);
      int readVal() {
        if (fieldType == 3) return bd.getUint16(pos + 8, endian); // SHORT
        if (fieldType == 4) return bd.getUint32(pos + 8, endian); // LONG
        return 0;
      }

      if (tag == 256) width = readVal();
      if (tag == 257) height = readVal();
    }
    return (width: width, height: height);
  }
}
