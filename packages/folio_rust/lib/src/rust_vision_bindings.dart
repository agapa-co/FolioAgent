import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:folio_rust/src/folio_rust_bindings.dart';

/// Decoded interleaved 8-bit RGB image returned by `folio_rust_vision_decode_rgb`.
class RustDecodedRgb {
  final int width;
  final int height;
  final Uint8List rgb;

  const RustDecodedRgb({required this.width, required this.height, required this.rgb});
}

/// Normalized `[0..1]` visual bounding box returned by `folio_rust_vision_detect_regions_json`.
class RustNormalizedBox {
  final double x;
  final double y;
  final double width;
  final double height;

  const RustNormalizedBox({required this.x, required this.y, required this.width, required this.height});

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'width': width, 'height': height};

  factory RustNormalizedBox.fromJson(Map<String, dynamic> json) {
    return RustNormalizedBox(
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      width: (json['width'] as num?)?.toDouble() ?? 0.0,
      height: (json['height'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Native text rectangle `[0..1]` passed into `folio_vision::region_detector`.
class RustTextRect {
  final double left;
  final double top;
  final double right;
  final double bottom;

  const RustTextRect({required this.left, required this.top, required this.right, required this.bottom});

  Map<String, dynamic> toJson() => {'left': left, 'top': top, 'right': right, 'bottom': bottom};
}

/// Cropped & native-text-masked BGRA region returned by `maskNativeTextAndCrop`.
class RustMaskedCrop {
  final Uint8List cropBgra;
  final int width;
  final int height;
  final RustNormalizedBox effectiveRegion;

  const RustMaskedCrop({required this.cropBgra, required this.width, required this.height, required this.effectiveRegion});
}

/// Detected line bounding box returned by `extractDetLineBoxes`.
class RustDetLineBox {
  final double x0;
  final double y0;
  final double x1;
  final double y1;
  final double score;

  const RustDetLineBox({required this.x0, required this.y0, required this.x1, required this.y1, required this.score});

  factory RustDetLineBox.fromJson(Map<String, dynamic> json) {
    return RustDetLineBox(
      x0: (json['x0'] as num?)?.toDouble() ?? 0.0,
      y0: (json['y0'] as num?)?.toDouble() ?? 0.0,
      x1: (json['x1'] as num?)?.toDouble() ?? 0.0,
      y1: (json['y1'] as num?)?.toDouble() ?? 0.0,
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

typedef _DecodeRgbNative =
    Int32 Function(Pointer<Uint8> bytesPtr, Size bytesLen, Pointer<Uint32> outW, Pointer<Uint32> outH, Pointer<FolioBuf> outRgb);
typedef _DecodeRgbDart =
    int Function(Pointer<Uint8> bytesPtr, int bytesLen, Pointer<Uint32> outW, Pointer<Uint32> outH, Pointer<FolioBuf> outRgb);

typedef _BgraToBmpNative = Int32 Function(Pointer<Uint8> bgraPtr, Size bgraLen, Uint32 w, Uint32 h, Pointer<FolioBuf> outBmp);
typedef _BgraToBmpDart = int Function(Pointer<Uint8> bgraPtr, int bgraLen, int w, int h, Pointer<FolioBuf> outBmp);

typedef _BgraToRgbNative = Int32 Function(Pointer<Uint8> bgraPtr, Size bgraLen, Uint32 w, Uint32 h, Pointer<FolioBuf> outRgb);
typedef _BgraToRgbDart = int Function(Pointer<Uint8> bgraPtr, int bgraLen, int w, int h, Pointer<FolioBuf> outRgb);

typedef _RgbToGrayNative = Int32 Function(Pointer<Uint8> rgbPtr, Size rgbLen, Uint32 w, Uint32 h, Pointer<FolioBuf> outGray);
typedef _RgbToGrayDart = int Function(Pointer<Uint8> rgbPtr, int rgbLen, int w, int h, Pointer<FolioBuf> outGray);

typedef _ResizeNative =
    Int32 Function(
      Pointer<Uint8> srcPtr,
      Size srcLen,
      Uint32 srcW,
      Uint32 srcH,
      Uint32 channels,
      Uint32 dstW,
      Uint32 dstH,
      Pointer<FolioBuf> outBuf,
    );
typedef _ResizeDart =
    int Function(Pointer<Uint8> srcPtr, int srcLen, int srcW, int srcH, int channels, int dstW, int dstH, Pointer<FolioBuf> outBuf);

typedef _DetectRegionsNative =
    Int32 Function(
      Pointer<Uint8> bgraPtr,
      Size bgraLen,
      Uint32 w,
      Uint32 h,
      Pointer<Uint8> rectsPtr,
      Size rectsLen,
      Pointer<FolioBuf> outBuf,
    );
typedef _DetectRegionsDart =
    int Function(Pointer<Uint8> bgraPtr, int bgraLen, int w, int h, Pointer<Uint8> rectsPtr, int rectsLen, Pointer<FolioBuf> outBuf);

typedef _MaskCropNative =
    Int32 Function(
      Pointer<Uint8> bgraPtr,
      Size bgraLen,
      Uint32 w,
      Uint32 h,
      Pointer<Uint8> reqPtr,
      Size reqLen,
      Pointer<Uint32> outW,
      Pointer<Uint32> outH,
      Pointer<FolioBuf> outRegJson,
      Pointer<FolioBuf> outCropBgra,
    );
typedef _MaskCropDart =
    int Function(
      Pointer<Uint8> bgraPtr,
      int bgraLen,
      int w,
      int h,
      Pointer<Uint8> reqPtr,
      int reqLen,
      Pointer<Uint32> outW,
      Pointer<Uint32> outH,
      Pointer<FolioBuf> outRegJson,
      Pointer<FolioBuf> outCropBgra,
    );

typedef _RgbToNchwNative = Int32 Function(Pointer<Uint8> rgbPtr, Size rgbLen, Uint32 w, Uint32 h, Pointer<Float> outPtr, Size outLen);
typedef _RgbToNchwDart = int Function(Pointer<Uint8> rgbPtr, int rgbLen, int w, int h, Pointer<Float> outPtr, int outLen);

typedef _DetExtractBoxesNative =
    Int32 Function(
      Pointer<Float> probPtr,
      Size probLen,
      Uint32 mapW,
      Uint32 mapH,
      Uint32 origW,
      Uint32 origH,
      Float thresh,
      Double shrink,
      Double minScore,
      Double mergeGap,
      Pointer<FolioBuf> outBuf,
    );
typedef _DetExtractBoxesDart =
    int Function(
      Pointer<Float> probPtr,
      int probLen,
      int mapW,
      int mapH,
      int origW,
      int origH,
      double thresh,
      double shrink,
      double minScore,
      double mergeGap,
      Pointer<FolioBuf> outBuf,
    );

/// Native headless image codec, pixel ops, PDF visual region detector & OCRia-nano CV facade.
class FolioRustVision {
  final FolioRustEngine _engine;

  late final _DecodeRgbDart _decodeRgb;
  late final _BgraToBmpDart _bgraToBmp;
  late final _BgraToRgbDart _bgraToRgb;
  late final _RgbToGrayDart _rgbToGray;
  late final _ResizeDart _resize;
  late final _DetectRegionsDart _detectRegions;
  late final _MaskCropDart _maskCrop;
  late final _RgbToNchwDart _rgbToNchw;
  late final _DetExtractBoxesDart _detExtractBoxes;

  FolioRustVision(this._engine) {
    final lib = _engine.library;
    _decodeRgb = lib.lookupFunction<_DecodeRgbNative, _DecodeRgbDart>('folio_rust_vision_decode_rgb');
    _bgraToBmp = lib.lookupFunction<_BgraToBmpNative, _BgraToBmpDart>('folio_rust_vision_bgra_to_bmp');
    _bgraToRgb = lib.lookupFunction<_BgraToRgbNative, _BgraToRgbDart>('folio_rust_vision_bgra_to_rgb');
    _rgbToGray = lib.lookupFunction<_RgbToGrayNative, _RgbToGrayDart>('folio_rust_vision_rgb_to_gray');
    _resize = lib.lookupFunction<_ResizeNative, _ResizeDart>('folio_rust_vision_resize');
    _detectRegions = lib.lookupFunction<_DetectRegionsNative, _DetectRegionsDart>('folio_rust_vision_detect_regions_json');
    _maskCrop = lib.lookupFunction<_MaskCropNative, _MaskCropDart>('folio_rust_vision_mask_and_crop');
    _rgbToNchw = lib.lookupFunction<_RgbToNchwNative, _RgbToNchwDart>('folio_rust_vision_rgb_to_det_nchw');
    _detExtractBoxes = lib.lookupFunction<_DetExtractBoxesNative, _DetExtractBoxesDart>('folio_rust_vision_det_extract_boxes_json');
  }

  /// Headless image decoder (`PNG`, `JPEG`, `WEBP`, `BMP`, `TIFF`) -> interleaved RGB.
  RustDecodedRgb decodeImageToRgb(Uint8List bytes) {
    final ptr = malloc<Uint8>(bytes.length);
    final outW = malloc<Uint32>();
    final outH = malloc<Uint32>();
    try {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
      final rgb = _engine.consumeByteBuffer((outBuf) => _decodeRgb(ptr, bytes.length, outW, outH, outBuf));
      return RustDecodedRgb(width: outW.value, height: outH.value, rgb: rgb);
    } finally {
      malloc.free(ptr);
      malloc.free(outW);
      malloc.free(outH);
    }
  }

  /// Lossless BGRA8888 -> 24-bit bottom-up Windows BMP encoder.
  Uint8List encodeBgraToBmp(Uint8List bgra, {required int width, required int height}) {
    final ptr = malloc<Uint8>(bgra.length);
    try {
      ptr.asTypedList(bgra.length).setAll(0, bgra);
      return _engine.consumeByteBuffer((outBuf) => _bgraToBmp(ptr, bgra.length, width, height, outBuf));
    } finally {
      malloc.free(ptr);
    }
  }

  /// Fast BGRA8888 -> interleaved RGB conversion.
  Uint8List bgraToRgb(Uint8List bgra, {required int width, required int height}) {
    final ptr = malloc<Uint8>(bgra.length);
    try {
      ptr.asTypedList(bgra.length).setAll(0, bgra);
      return _engine.consumeByteBuffer((outBuf) => _bgraToRgb(ptr, bgra.length, width, height, outBuf));
    } finally {
      malloc.free(ptr);
    }
  }

  /// BT.601 fixed-point RGB -> grayscale.
  Uint8List rgbToGray(Uint8List rgb, {required int width, required int height}) {
    final ptr = malloc<Uint8>(rgb.length);
    try {
      ptr.asTypedList(rgb.length).setAll(0, rgb);
      return _engine.consumeByteBuffer((outBuf) => _rgbToGray(ptr, rgb.length, width, height, outBuf));
    } finally {
      malloc.free(ptr);
    }
  }

  /// Box-area downscale / bilinear upscale image resize.
  Uint8List resizeImage(
    Uint8List src, {
    required int srcW,
    required int srcH,
    required int channels,
    required int dstW,
    required int dstH,
  }) {
    final ptr = malloc<Uint8>(src.length);
    try {
      ptr.asTypedList(src.length).setAll(0, src);
      return _engine.consumeByteBuffer((outBuf) => _resize(ptr, src.length, srcW, srcH, channels, dstW, dstH, outBuf));
    } finally {
      malloc.free(ptr);
    }
  }

  /// Detects non-text visual regions on a PDF page BGRA bitmap.
  List<RustNormalizedBox> detectNonTextRegions(
    Uint8List bgra, {
    required int width,
    required int height,
    List<RustTextRect> nativeTextRects = const [],
  }) {
    final bgraPtr = malloc<Uint8>(bgra.length);
    final rectsBytes = utf8.encode(jsonEncode([for (final r in nativeTextRects) r.toJson()]));
    final rectsPtr = malloc<Uint8>(rectsBytes.length);
    try {
      bgraPtr.asTypedList(bgra.length).setAll(0, bgra);
      rectsPtr.asTypedList(rectsBytes.length).setAll(0, rectsBytes);
      final jsonStr = _engine.consumeJsonBuffer(
        (outBuf) => _detectRegions(bgraPtr, bgra.length, width, height, rectsPtr, rectsBytes.length, outBuf),
      );
      final raw = jsonDecode(jsonStr) as List<dynamic>;
      return [
        for (final item in raw)
          if (item is Map<String, dynamic>) RustNormalizedBox.fromJson(item),
      ];
    } finally {
      malloc.free(bgraPtr);
      malloc.free(rectsPtr);
    }
  }

  /// Masks native text rectangles and extracts a BGRA crop around `region`.
  RustMaskedCrop maskNativeTextAndCrop(
    Uint8List bgra, {
    required int width,
    required int height,
    required List<RustTextRect> nativeTextRects,
    required RustNormalizedBox region,
  }) {
    final bgraPtr = malloc<Uint8>(bgra.length);
    final reqBytes = utf8.encode(
      jsonEncode({
        'native_text_rects': [for (final r in nativeTextRects) r.toJson()],
        'region': region.toJson(),
      }),
    );
    final reqPtr = malloc<Uint8>(reqBytes.length);
    final outW = malloc<Uint32>();
    final outH = malloc<Uint32>();
    final outReg = malloc<FolioBuf>();
    final outCrop = malloc<FolioBuf>();
    outReg.ref.ptr = nullptr;
    outReg.ref.len = 0;
    outReg.ref.cap = 0;
    outCrop.ref.ptr = nullptr;
    outCrop.ref.len = 0;
    outCrop.ref.cap = 0;
    try {
      bgraPtr.asTypedList(bgra.length).setAll(0, bgra);
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final code = _maskCrop(bgraPtr, bgra.length, width, height, reqPtr, reqBytes.length, outW, outH, outReg, outCrop);
      _engine.throwIfError(code);

      late final RustNormalizedBox effRegion;
      try {
        final regJson = utf8.decode(outReg.ref.ptr.asTypedList(outReg.ref.len));
        effRegion = RustNormalizedBox.fromJson(jsonDecode(regJson) as Map<String, dynamic>);
      } finally {
        if (outReg.ref.ptr != nullptr && outReg.ref.cap > 0) {
          _engine.freeNativeBuffer(outReg.ref.ptr, outReg.ref.len, outReg.ref.cap);
        }
      }

      late final Uint8List cropBytes;
      try {
        cropBytes = Uint8List.fromList(outCrop.ref.ptr.asTypedList(outCrop.ref.len));
      } finally {
        if (outCrop.ref.ptr != nullptr && outCrop.ref.cap > 0) {
          _engine.freeNativeBuffer(outCrop.ref.ptr, outCrop.ref.len, outCrop.ref.cap);
        }
      }

      return RustMaskedCrop(cropBgra: cropBytes, width: outW.value, height: outH.value, effectiveRegion: effRegion);
    } finally {
      malloc.free(bgraPtr);
      malloc.free(reqPtr);
      malloc.free(outW);
      malloc.free(outH);
      malloc.free(outReg);
      malloc.free(outCrop);
    }
  }

  /// Writes `OCRia-nano` `det.onnx` RGB NCHW Float32 tensor `(px / 127.5) - 1.0`.
  Float32List rgbToDetNchw(Uint8List rgb, {required int width, required int height}) {
    final needed = width * height * 3;
    final rgbPtr = malloc<Uint8>(rgb.length);
    final outPtr = malloc<Float>(needed);
    try {
      rgbPtr.asTypedList(rgb.length).setAll(0, rgb);
      final code = _rgbToNchw(rgbPtr, rgb.length, width, height, outPtr, needed);
      _engine.throwIfError(code);
      return Float32List.fromList(outPtr.asTypedList(needed));
    } finally {
      malloc.free(rgbPtr);
      malloc.free(outPtr);
    }
  }

  /// Extracts `OCRia-nano` text line boxes from a `det.onnx` probability map.
  List<RustDetLineBox> extractDetLineBoxes({
    required Float32List probMap,
    required int mapW,
    required int mapH,
    required int origW,
    required int origH,
    double thresh = 0.55,
    double shrinkRatio = 0.3,
    double minScore = 0.6,
    double mergeGapRatio = 0.6,
  }) {
    final probPtr = malloc<Float>(probMap.length);
    try {
      probPtr.asTypedList(probMap.length).setAll(0, probMap);
      final jsonStr = _engine.consumeJsonBuffer(
        (outBuf) =>
            _detExtractBoxes(probPtr, probMap.length, mapW, mapH, origW, origH, thresh, shrinkRatio, minScore, mergeGapRatio, outBuf),
      );
      final raw = jsonDecode(jsonStr) as List<dynamic>;
      return [
        for (final item in raw)
          if (item is Map<String, dynamic>) RustDetLineBox.fromJson(item),
      ];
    } finally {
      malloc.free(probPtr);
    }
  }
}
