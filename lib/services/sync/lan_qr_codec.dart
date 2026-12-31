import 'dart:io';
import 'dart:typed_data';

import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/image_pixel_decoder.dart';
import 'package:zxing2/qrcode.dart';

/// Immutable square QR code module matrix (`size × size`).
class LanQrMatrix {
  final int size;
  final Uint8List modules;

  const LanQrMatrix({required this.size, required this.modules});

  bool isDark(int x, int y) {
    if (x < 0 || y < 0 || x >= size || y >= size) return false;
    return modules[y * size + x] != 0;
  }
}

/// Pure-Dart, zero-network QR code encoder, PNG renderer, and image decoder
/// powered by `zxing2` for encrypted LAN P2P pairing URIs (`folio-sync://pair?...`).
abstract final class LanQrCodec {
  /// Encodes [payload] into a standard ISO/IEC 18004 QR matrix (Error Correction M by default).
  static LanQrMatrix encode(String payload, {ErrorCorrectionLevel? errorCorrection}) {
    final qr = Encoder.encode(payload, errorCorrection ?? ErrorCorrectionLevel.m);
    final matrix = qr.matrix;
    if (matrix == null || matrix.width <= 0 || matrix.height <= 0) {
      throw const FormatException('Failed to encode QR matrix.');
    }
    final size = matrix.width;
    final flat = Uint8List(size * size);
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        flat[y * size + x] = matrix.get(x, y) == 1 ? 1 : 0;
      }
    }
    return LanQrMatrix(size: size, modules: flat);
  }

  /// Renders [matrix] into an uncompressed/deflated 8-bit grayscale PNG image with a white quiet zone.
  static Uint8List renderPngBytes(LanQrMatrix matrix, {int modulePixels = 8, int quietZoneModules = 4}) {
    final scale = modulePixels.clamp(2, 32);
    final quiet = quietZoneModules.clamp(2, 16);
    final totalModules = matrix.size + quiet * 2;
    final imgSize = totalModules * scale;

    // Raw PNG scanlines: 1 filter byte (0 = None) + imgSize grayscale bytes per row.
    final raw = Uint8List(imgSize * (imgSize + 1));
    for (var y = 0; y < imgSize; y++) {
      final rowStart = y * (imgSize + 1);
      raw[rowStart] = 0; // filter type None
      final modY = (y ~/ scale) - quiet;
      for (var x = 0; x < imgSize; x++) {
        final modX = (x ~/ scale) - quiet;
        final dark = modX >= 0 && modY >= 0 && modX < matrix.size && modY < matrix.size && matrix.isDark(modX, modY);
        raw[rowStart + 1 + x] = dark ? 0x00 : 0xFF;
      }
    }

    final compressed = zlib.encode(raw);
    final out = BytesBuilder(copy: false)
      // PNG signature
      ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
      // IHDR: width, height, bitDepth=8, colorType=0 (grayscale), compression=0, filter=0, interlace=0
      ..add(_pngChunk('IHDR', _ihdrData(imgSize, imgSize)))
      // IDAT
      ..add(_pngChunk('IDAT', compressed))
      // IEND
      ..add(_pngChunk('IEND', const []));
    return out.toBytes();
  }

  /// Renders [matrix] directly into an [RgbImage] (useful for tests and headless round-trips).
  static RgbImage renderRgbImage(LanQrMatrix matrix, {int modulePixels = 8, int quietZoneModules = 4}) {
    final scale = modulePixels.clamp(2, 32);
    final quiet = quietZoneModules.clamp(2, 16);
    final imgSize = (matrix.size + quiet * 2) * scale;
    final data = Uint8List(imgSize * imgSize * 3);
    for (var y = 0; y < imgSize; y++) {
      final modY = (y ~/ scale) - quiet;
      for (var x = 0; x < imgSize; x++) {
        final modX = (x ~/ scale) - quiet;
        final dark = modX >= 0 && modY >= 0 && modX < matrix.size && modY < matrix.size && matrix.isDark(modX, modY);
        final v = dark ? 0 : 255;
        final idx = (y * imgSize + x) * 3;
        data[idx] = v;
        data[idx + 1] = v;
        data[idx + 2] = v;
      }
    }
    return RgbImage(width: imgSize, height: imgSize, channels: 3, data: data);
  }

  /// Decodes a QR code payload from an [RgbImage] (1-channel grayscale or 3-channel RGB).
  static String? decodeFromRgbImage(RgbImage image) {
    if (image.width <= 0 || image.height <= 0) return null;
    final count = image.width * image.height;
    final pixels = Int32List(count);
    if (image.channels == 1) {
      for (var i = 0; i < count; i++) {
        final v = image.data[i];
        pixels[i] = 0xFF000000 | (v << 16) | (v << 8) | v;
      }
    } else {
      for (var i = 0; i < count; i++) {
        final s = i * image.channels;
        final r = image.data[s];
        final g = image.data[s + 1];
        final b = image.data[s + 2];
        pixels[i] = 0xFF000000 | (r << 16) | (g << 8) | b;
      }
    }

    final source = RGBLuminanceSource(image.width, image.height, pixels);
    final reader = QRCodeReader();
    final hints = DecodeHints()..put(DecodeHintType.tryHarder);

    final candidates = <BinaryBitmap>[
      BinaryBitmap(HybridBinarizer(source)),
      BinaryBitmap(GlobalHistogramBinarizer(source)),
      BinaryBitmap(HybridBinarizer(InvertedLuminanceSource(source))),
    ];

    for (final bitmap in candidates) {
      try {
        final result = reader.decode(bitmap, hints: hints);
        final text = result.text.trim();
        if (text.isNotEmpty) return text;
      } catch (_) {
        // Try next binarizer candidate.
      }
    }
    return null;
  }

  /// Decodes a QR code payload from encoded image bytes (`PNG`, `JPEG`, `WEBP`, `BMP`, `TIFF`).
  static Future<String?> decodeFromImageBytes(Uint8List bytes, {EncodedImageDecoder? imageDecoder}) async {
    final rgb = await ImagePixelDecoder.decodeInput(
      OcrImageInput.encoded(bytes: bytes, sourceName: 'lan_qr_scan'),
      encodedDecoder: imageDecoder,
    );
    return decodeFromRgbImage(rgb);
  }

  static Uint8List _ihdrData(int width, int height) {
    final bd = ByteData(13)
      ..setUint32(0, width, Endian.big)
      ..setUint32(4, height, Endian.big)
      ..setUint8(8, 8) // bit depth
      ..setUint8(9, 0) // grayscale
      ..setUint8(10, 0) // deflate
      ..setUint8(11, 0) // adaptive filter
      ..setUint8(12, 0); // non-interlaced
    return bd.buffer.asUint8List();
  }

  static Uint8List _pngChunk(String type, List<int> data) {
    final typeBytes = type.codeUnits;
    final header = ByteData(4)..setUint32(0, data.length, Endian.big);
    final crcInput = Uint8List(4 + data.length)
      ..setRange(0, 4, typeBytes)
      ..setRange(4, 4 + data.length, data);
    final crc = ByteData(4)..setUint32(0, _crc32(crcInput), Endian.big);
    return (BytesBuilder(copy: false)
          ..add(header.buffer.asUint8List())
          ..add(typeBytes)
          ..add(data)
          ..add(crc.buffer.asUint8List()))
        .toBytes();
  }

  static int _crc32(Uint8List bytes) {
    var crc = 0xFFFFFFFF;
    for (final byte in bytes) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
      }
    }
    return (~crc) & 0xFFFFFFFF;
  }
}
