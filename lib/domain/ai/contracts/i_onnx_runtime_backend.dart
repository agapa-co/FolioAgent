import 'dart:typed_data';

/// Named Int64 tensor input passed into an ONNX Runtime session (`input_ids`, `attention_mask`, `token_type_ids`).
class OnnxInt64Tensor {
  final Int64List data;
  final List<int> shape;

  const OnnxInt64Tensor({required this.data, required this.shape});
}

/// Named Float32 tensor passed into or returned from an ONNX Runtime session.
class OnnxFloat32Tensor {
  final Float32List data;
  final List<int> shape;

  const OnnxFloat32Tensor({required this.data, required this.shape});
}

/// Typed output tensor returned by [IOnnxSession.runFloat32Inputs], preserving
/// exact integer values for Int64 outputs (such as CTC token IDs) alongside
/// Float32 probability/logit outputs.
class OnnxTensorOutput {
  final Float32List? floatData;
  final Int64List? int64Data;
  final List<int> shape;

  const OnnxTensorOutput.float32({required Float32List data, required this.shape}) : floatData = data, int64Data = null;

  const OnnxTensorOutput.int64({required Int64List data, required this.shape}) : int64Data = data, floatData = null;

  Float32List get asFloat32 {
    if (floatData != null) return floatData!;
    final ints = int64Data!;
    final out = Float32List(ints.length);
    for (var i = 0; i < ints.length; i++) {
      out[i] = ints[i].toDouble();
    }
    return out;
  }

  Int64List get asInt64 {
    if (int64Data != null) return int64Data!;
    final floats = floatData!;
    final out = Int64List(floats.length);
    for (var i = 0; i < floats.length; i++) {
      out[i] = floats[i].round();
    }
    return out;
  }
}

/// Structural metadata inspected from an `.onnx` model file before or during loading.
class OnnxModelInspection {
  final List<String> inputNames;
  final List<String> outputNames;
  final int? inferredOutputDimensions;
  final String? producerName;

  const OnnxModelInspection({required this.inputNames, required this.outputNames, this.inferredOutputDimensions, this.producerName});
}

/// Open ONNX Runtime inference session hidden behind a pure-Dart interface.
abstract interface class IOnnxSession {
  List<String> get inputNames;

  List<String> get outputNames;

  Future<Map<String, OnnxFloat32Tensor>> runInt64Inputs(Map<String, OnnxInt64Tensor> inputs);

  Future<Map<String, OnnxTensorOutput>> runFloat32Inputs(Map<String, OnnxFloat32Tensor> inputs);

  Future<void> close();
}

/// Platform-agnostic ONNX Runtime backend seam.
///
/// Keeps `lib/services/search/` 100% pure Dart while delegating native execution
/// to `FlutterOnnxRuntimeBackend` in `lib/services/platform/runtimes/`.
abstract interface class IOnnxRuntimeBackend {
  Future<IOnnxSession> openSession(String modelPath, {int? intraOpThreads, int? interOpThreads});

  Future<List<String>> getAvailableExecutionProviders();

  Future<OnnxModelInspection> inspectModel(String modelPath);
}
