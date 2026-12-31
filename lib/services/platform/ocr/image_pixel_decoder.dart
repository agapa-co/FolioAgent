import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_rust/folio_rust.dart';

/// Callback that decodes encoded image bytes (`PNG`, `JPEG`, `WEBP`, `BMP`, `TIFF`)
/// into an interleaved 8-bit RGB [RgbImage].
typedef EncodedImageDecoder = Future<RgbImage> Function(Uint8List bytes);

/// Interleaved 8-bit image (`channels == 1` grayscale or `channels == 3` RGB)
/// providing the image operations required by `OCRia-nano` (`det`, `router`, `rec`).
class RgbImage {
  final int width;
  final int height;
  final int channels;
  final Uint8List data;

  const RgbImage({required this.width, required this.height, required this.channels, required this.data});

  /// Converts a top-down BGRA8888 buffer (such as PDFium `renderPage`) to RGB,
  /// alpha-compositing over white.
  factory RgbImage.fromBgra(Uint8List bgra, {required int width, required int height}) {
    final native = FolioRustEngine.tryLoad();
    if (native != null && width > 0 && height > 0 && bgra.length >= width * height * 4) {
      try {
        final rgb = FolioRustVision(native).bgraToRgb(bgra, width: width, height: height);
        return RgbImage(width: width, height: height, channels: 3, data: rgb);
      } catch (_) {}
    }
    final out = Uint8List(width * height * 3);
    final count = width * height;
    for (var i = 0; i < count; i++) {
      final s = i * 4;
      final d = i * 3;
      final b = bgra[s];
      final g = bgra[s + 1];
      final r = bgra[s + 2];
      final a = bgra[s + 3];
      if (a == 255) {
        out[d] = r;
        out[d + 1] = g;
        out[d + 2] = b;
      } else if (a == 0) {
        out[d] = 255;
        out[d + 1] = 255;
        out[d + 2] = 255;
      } else {
        final inv = 255 - a;
        out[d] = (r * a + 255 * inv) ~/ 255;
        out[d + 1] = (g * a + 255 * inv) ~/ 255;
        out[d + 2] = (b * a + 255 * inv) ~/ 255;
      }
    }
    return RgbImage(width: width, height: height, channels: 3, data: out);
  }

  /// Converts a top-down RGBA8888 buffer (such as `dart:ui` `rawRgba`) to RGB,
  /// alpha-compositing over white.
  factory RgbImage.fromRgba(Uint8List rgba, {required int width, required int height}) {
    final out = Uint8List(width * height * 3);
    final count = width * height;
    for (var i = 0; i < count; i++) {
      final s = i * 4;
      final d = i * 3;
      final r = rgba[s];
      final g = rgba[s + 1];
      final b = rgba[s + 2];
      final a = rgba[s + 3];
      if (a == 255) {
        out[d] = r;
        out[d + 1] = g;
        out[d + 2] = b;
      } else if (a == 0) {
        out[d] = 255;
        out[d + 1] = 255;
        out[d + 2] = 255;
      } else {
        final inv = 255 - a;
        out[d] = (r * a + 255 * inv) ~/ 255;
        out[d + 1] = (g * a + 255 * inv) ~/ 255;
        out[d + 2] = (b * a + 255 * inv) ~/ 255;
      }
    }
    return RgbImage(width: width, height: height, channels: 3, data: out);
  }

  /// BT.601 fixed-point grayscale conversion matching OpenCV `COLOR_RGB2GRAY`.
  RgbImage toGray() {
    if (channels == 1) return this;
    final native = FolioRustEngine.tryLoad();
    if (native != null && width > 0 && height > 0 && data.length >= width * height * 3) {
      try {
        final gray = FolioRustVision(native).rgbToGray(data, width: width, height: height);
        return RgbImage(width: width, height: height, channels: 1, data: gray);
      } catch (_) {}
    }
    final count = width * height;
    final out = Uint8List(count);
    for (var i = 0; i < count; i++) {
      final s = i * 3;
      final v = data[s] * 4899 + data[s + 1] * 9617 + data[s + 2] * 1868 + 8192;
      out[i] = (v >> 14).clamp(0, 255);
    }
    return RgbImage(width: width, height: height, channels: 1, data: out);
  }

  /// Crops columns `[x0, x1)` and rows `[y0, y1)`.
  RgbImage cropRect(int x0, int y0, int x1, int y1) {
    final cx0 = x0.clamp(0, math.max(0, width - 1)).toInt();
    final cy0 = y0.clamp(0, math.max(0, height - 1)).toInt();
    final cx1 = x1.clamp(cx0 + 1, width).toInt();
    final cy1 = y1.clamp(cy0 + 1, height).toInt();
    final cw = cx1 - cx0;
    final ch = cy1 - cy0;
    final out = Uint8List(cw * ch * channels);
    final rowBytes = cw * channels;
    for (var y = 0; y < ch; y++) {
      final srcOffset = ((cy0 + y) * width + cx0) * channels;
      out.setRange(y * rowBytes, (y + 1) * rowBytes, data, srcOffset);
    }
    return RgbImage(width: cw, height: ch, channels: channels, data: out);
  }

  /// Rotates counter-clockwise by `k` quarter turns (`k = 2` flips 180°).
  RgbImage rot90(int k) {
    switch (k % 4) {
      case 0:
        return this;
      case 1:
        final out = Uint8List(width * height * channels);
        final outW = height;
        final outH = width;
        for (var i = 0; i < outH; i++) {
          for (var j = 0; j < outW; j++) {
            final sx = width - 1 - i;
            final sy = j;
            final s = (sy * width + sx) * channels;
            final d = (i * outW + j) * channels;
            for (var c = 0; c < channels; c++) {
              out[d + c] = data[s + c];
            }
          }
        }
        return RgbImage(width: outW, height: outH, channels: channels, data: out);
      case 2:
        final out = Uint8List(width * height * channels);
        for (var y = 0; y < height; y++) {
          for (var x = 0; x < width; x++) {
            final s = ((height - 1 - y) * width + (width - 1 - x)) * channels;
            final d = (y * width + x) * channels;
            for (var c = 0; c < channels; c++) {
              out[d + c] = data[s + c];
            }
          }
        }
        return RgbImage(width: width, height: height, channels: channels, data: out);
      default:
        return rot90(1).rot90(2);
    }
  }

  /// Resizes using box-area averaging when downscaling or bilinear interpolation when upscaling.
  RgbImage resize(int dstW, int dstH) {
    final tw = math.max(1, dstW);
    final th = math.max(1, dstH);
    if (tw == width && th == height) return this;
    final native = FolioRustEngine.tryLoad();
    if (native != null && (channels == 1 || channels == 3)) {
      try {
        final out = FolioRustVision(native).resizeImage(data, srcW: width, srcH: height, channels: channels, dstW: tw, dstH: th);
        return RgbImage(width: tw, height: th, channels: channels, data: out);
      } catch (_) {}
    }
    if (tw < width && th < height) {
      return _resizeArea(tw, th);
    }
    return _resizeBilinear(tw, th);
  }

  RgbImage _resizeArea(int dstW, int dstH) {
    final out = Uint8List(dstW * dstH * channels);
    final scaleX = width / dstW;
    final scaleY = height / dstH;

    for (var dy = 0; dy < dstH; dy++) {
      final sy0 = dy * scaleY;
      final sy1 = (dy + 1) * scaleY;
      final iy0 = sy0.floor().clamp(0, height - 1);
      final iy1 = math.min(height, sy1.ceil());
      for (var dx = 0; dx < dstW; dx++) {
        final sx0 = dx * scaleX;
        final sx1 = (dx + 1) * scaleX;
        final ix0 = sx0.floor().clamp(0, width - 1);
        final ix1 = math.min(width, sx1.ceil());

        final dstBase = (dy * dstW + dx) * channels;
        for (var c = 0; c < channels; c++) {
          var acc = 0.0;
          var weightSum = 0.0;
          for (var sy = iy0; sy < iy1; sy++) {
            final wy = (math.min(sy1, sy + 1.0) - math.max(sy0, sy.toDouble())).clamp(0.0, 1.0);
            if (wy <= 0) continue;
            final rowOff = sy * width;
            for (var sx = ix0; sx < ix1; sx++) {
              final wx = (math.min(sx1, sx + 1.0) - math.max(sx0, sx.toDouble())).clamp(0.0, 1.0);
              if (wx <= 0) continue;
              final w = wx * wy;
              acc += data[(rowOff + sx) * channels + c] * w;
              weightSum += w;
            }
          }
          out[dstBase + c] = weightSum > 0 ? (acc / weightSum).round().clamp(0, 255) : 255;
        }
      }
    }
    return RgbImage(width: dstW, height: dstH, channels: channels, data: out);
  }

  RgbImage _resizeBilinear(int dstW, int dstH) {
    final out = Uint8List(dstW * dstH * channels);
    final scaleX = width / dstW;
    final scaleY = height / dstH;

    for (var dy = 0; dy < dstH; dy++) {
      final fy = ((dy + 0.5) * scaleY - 0.5).clamp(0.0, math.max(0.0, height - 1.0));
      final y0 = fy.floor();
      final y1 = math.min(height - 1, y0 + 1);
      final wy = fy - y0;
      final invWy = 1.0 - wy;

      for (var dx = 0; dx < dstW; dx++) {
        final fx = ((dx + 0.5) * scaleX - 0.5).clamp(0.0, math.max(0.0, width - 1.0));
        final x0 = fx.floor();
        final x1 = math.min(width - 1, x0 + 1);
        final wx = fx - x0;
        final invWx = 1.0 - wx;

        final p00 = (y0 * width + x0) * channels;
        final p10 = (y0 * width + x1) * channels;
        final p01 = (y1 * width + x0) * channels;
        final p11 = (y1 * width + x1) * channels;
        final dstBase = (dy * dstW + dx) * channels;

        for (var c = 0; c < channels; c++) {
          final top = data[p00 + c] * invWx + data[p10 + c] * wx;
          final bot = data[p01 + c] * invWx + data[p11 + c] * wx;
          out[dstBase + c] = (top * invWy + bot * wy).round().clamp(0, 255);
        }
      }
    }
    return RgbImage(width: dstW, height: dstH, channels: channels, data: out);
  }
}

/// Decodes any [OcrImageInput] (raw BGRA bitmap or encoded PNG/JPEG/WEBP/BMP/TIFF)
/// into an [RgbImage] suitable for ONNX neural OCR.
abstract final class ImagePixelDecoder {
  static Future<RgbImage> decodeInput(OcrImageInput input, {EncodedImageDecoder? encodedDecoder}) async {
    if (input.isRawBitmap) {
      final w = input.width ?? 0;
      final h = input.height ?? 0;
      if (w <= 0 || h <= 0 || input.bgraPixels == null || input.bgraPixels!.length < w * h * 4) {
        throw const OcrException('Cannot run OCR on a bitmap with invalid dimensions.');
      }
      return RgbImage.fromBgra(input.bgraPixels!, width: w, height: h);
    }

    final raw = input.encodedBytes;
    if (raw == null || raw.isEmpty) {
      throw const OcrException('OCR input image bytes are empty.');
    }

    if (encodedDecoder != null) {
      return encodedDecoder(raw);
    }

    // Fast pure-Dart decode for uncompressed 24/32-bit BMP (works in both app & headless unit tests).
    final bmp = tryDecodeUncompressedBmp(raw);
    if (bmp != null) return bmp;

    // Headless Rust decode for PNG/JPEG/WEBP/BMP/TIFF (eliminates dart:ui coupling on background workers).
    final native = FolioRustEngine.tryLoad();
    if (native != null) {
      try {
        final decoded = FolioRustVision(native).decodeImageToRgb(raw);
        return RgbImage(width: decoded.width, height: decoded.height, channels: 3, data: decoded.rgb);
      } catch (_) {
        // Fall through to dart:ui fallback if native codec cannot decode an exotic variant.
      }
    }

    return _decodeWithDartUi(raw);
  }

  /// Pure-Dart decoder for uncompressed 24-bit and 32-bit Windows BMP images.
  static RgbImage? tryDecodeUncompressedBmp(Uint8List bytes) {
    if (bytes.length < 54 || bytes[0] != 0x42 || bytes[1] != 0x4D) return null;
    final bd = ByteData.sublistView(bytes);
    final pixelOffset = bd.getUint32(10, Endian.little);
    final headerSize = bd.getUint32(14, Endian.little);
    if (headerSize < 40 || pixelOffset >= bytes.length) return null;
    final width = bd.getInt32(18, Endian.little);
    final signedHeight = bd.getInt32(22, Endian.little);
    final height = signedHeight.abs();
    final bpp = bd.getUint16(28, Endian.little);
    final compression = bd.getUint32(30, Endian.little);
    if (width <= 0 || height <= 0 || compression != 0 || (bpp != 24 && bpp != 32)) {
      return null;
    }

    final bytesPerPixel = bpp ~/ 8;
    final rowStride = ((width * bytesPerPixel) + 3) & ~3;
    if (pixelOffset + rowStride * height > bytes.length) return null;

    final topDown = signedHeight < 0;
    final out = Uint8List(width * height * 3);
    for (var y = 0; y < height; y++) {
      final srcY = topDown ? y : (height - 1 - y);
      final srcRow = pixelOffset + srcY * rowStride;
      final dstRow = y * width * 3;
      for (var x = 0; x < width; x++) {
        final s = srcRow + x * bytesPerPixel;
        final d = dstRow + x * 3;
        out[d] = bytes[s + 2]; // R
        out[d + 1] = bytes[s + 1]; // G
        out[d + 2] = bytes[s]; // B
      }
    }
    return RgbImage(width: width, height: height, channels: 3, data: out);
  }

  static Future<RgbImage> _decodeWithDartUi(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      image = frame.image;
      final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) {
        throw const OcrException('Unable to read decoded RGBA pixels from image.');
      }
      final rgba = byteData.buffer.asUint8List(byteData.offsetInBytes, byteData.lengthInBytes);
      return RgbImage.fromRgba(rgba, width: image.width, height: image.height);
    } on OcrException {
      rethrow;
    } catch (e) {
      throw OcrException('Unable to decode image for offline ONNX OCR: $e', cause: e);
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }
}
