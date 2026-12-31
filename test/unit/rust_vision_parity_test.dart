import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';
import 'package:folio_agent/services/parsers/pdf/pdf_visual_region_detector.dart';
import 'package:folio_agent/services/platform/ocr/image_pixel_decoder.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';

void main() {
  group('folio_vision headless codec, pixel ops, PDF regions & OCRia CV', () {
    late RustEngineService rustService;

    setUp(() {
      FolioRustEngine.resetForTesting();
      rustService = RustEngineService(config: const RustEngineConfig(useRustVision: true));
      expect(rustService.useRustVision, isTrue);
    });

    test('BGRA->BMP, headless decode, RGB->Gray, and resize match exact expectations', () async {
      final vision = rustService.vision!;
      const w = 64;
      const h = 48;
      final bgra = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final p = (y * w + x) * 4;
          bgra[p] = (x * 4) & 0xFF; // B
          bgra[p + 1] = (y * 5) & 0xFF; // G
          bgra[p + 2] = 180; // R
          bgra[p + 3] = (x < 8) ? 128 : 255; // Semi-transparent left strip
        }
      }

      final bmp = ImageCodecUtils.encodeBgraToBmp(bgra, width: w, height: h);
      final header = ImageCodecUtils.inspectHeader(bmp);
      expect(header?.format, 'bmp');
      expect(header?.width, w);
      expect(header?.height, h);

      // Headless Rust decode of BMP without dart:ui
      final decoded = vision.decodeImageToRgb(bmp);
      expect(decoded.width, w);
      expect(decoded.height, h);
      expect(decoded.rgb.length, w * h * 3);

      // RgbImage native ops
      final img = RgbImage.fromBgra(bgra, width: w, height: h);
      expect(img.data, equals(decoded.rgb));

      final gray = img.toGray();
      expect(gray.channels, 1);
      expect(gray.data.length, w * h);

      final down = img.resize(32, 24);
      expect(down.width, 32);
      expect(down.height, 24);
      expect(down.data.length, 32 * 24 * 3);

      final up = down.resize(64, 48);
      expect(up.width, 64);
      expect(up.height, 48);
    });

    test('PdfVisualRegionDetector native Rust path detects non-text diagrams and masks native text', () {
      const w = 240;
      const h = 240;
      final bgra = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);

      // Native text ink at top (covered by nativeTextRects -> ignored)
      for (var y = 12; y < 36; y++) {
        for (var x = 24; x < 200; x++) {
          final p = (y * w + x) * 4;
          bgra[p] = 15;
          bgra[p + 1] = 15;
          bgra[p + 2] = 15;
        }
      }
      // Embedded chart/diagram in lower half (not covered -> detected!)
      for (var y = 130; y < 200; y++) {
        for (var x = 40; x < 200; x++) {
          final p = (y * w + x) * 4;
          bgra[p] = 30;
          bgra[p + 1] = 60;
          bgra[p + 2] = 190;
        }
      }

      final bitmap = RenderedPageBitmap(pageNumber: 1, width: w, height: h, bgraPixels: bgra);
      const nativeRects = [RenderedTextRect(left: 0.08, top: 0.04, right: 0.85, bottom: 0.16)];

      final regions = PdfVisualRegionDetector.detectNonTextRegions(bitmap, nativeTextRects: nativeRects);
      expect(regions.length, 1);
      expect(regions.single.y, greaterThan(0.45));

      final cropped = PdfVisualRegionDetector.maskNativeTextAndCrop(bitmap, nativeTextRects: nativeRects, region: regions.single);
      expect(cropped.cropBitmap.width, greaterThan(100));
      expect(cropped.cropBitmap.height, greaterThan(50));
    });

    test('OCRia-nano NCHW tensor writer & det.onnx line-box extractor run cleanly in Rust', () {
      final vision = rustService.vision!;
      final rgb = Uint8List.fromList([0, 128, 255, 255, 0, 128]); // 2x1 RGB
      final nchw = vision.rgbToDetNchw(rgb, width: 2, height: 1);
      expect(nchw.length, 6);
      expect(nchw[0], closeTo(-1.0, 1e-4)); // R[0] = 0 -> -1.0
      expect(nchw[1], closeTo(1.0, 1e-4)); // R[1] = 255 -> +1.0
      expect(nchw[4], closeTo(1.0, 1e-4)); // B[0] = 255 -> +1.0

      final probMap = Float32List(64 * 64);
      for (var y = 20; y < 28; y++) {
        for (var x = 10; x < 50; x++) {
          probMap[y * 64 + x] = 0.9;
        }
      }
      final boxes = vision.extractDetLineBoxes(probMap: probMap, mapW: 64, mapH: 64, origW: 640, origH: 640);
      expect(boxes.length, 1);
      expect(boxes.single.score, closeTo(0.9, 1e-3));
      expect(boxes.single.x1 - boxes.single.x0, greaterThan(350));
    });
  });
}
