import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:folio_agent/domain/ai/contracts/i_onnx_runtime_backend.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Native ONNX Runtime backend powered by `flutter_onnxruntime ^1.10.0`.
///
/// Executes model inference on native background worker threads (Linux C++ `std::thread`,
/// Windows native worker, Android background dispatcher) with automatic CPU fallback
/// and strict `OrtValue` disposal to prevent native memory leaks.
class FlutterOnnxRuntimeBackend implements IOnnxRuntimeBackend {
  /// Priority order for ONNX hardware Execution Providers before CPU fallback.
  static const List<OrtProvider> hardwareProviderPriority = <OrtProvider>[
    OrtProvider.QNN,
    OrtProvider.CUDA,
    OrtProvider.DIRECT_ML,
    OrtProvider.ROCM,
    OrtProvider.OPEN_VINO,
    OrtProvider.CORE_ML,
    OrtProvider.NNAPI,
    OrtProvider.XNNPACK,
  ];

  final OnnxRuntime _runtime;
  final INativeFileDescriptorAdapter? _fdAdapter;
  List<OrtProvider>? _cachedProviders;

  FlutterOnnxRuntimeBackend({OnnxRuntime? runtime, INativeFileDescriptorAdapter? fdAdapter})
    : _runtime = runtime ?? OnnxRuntime(),
      _fdAdapter = fdAdapter;

  /// Orders [available] providers according to the platform's safe acceleration
  /// policy, always ending with [OrtProvider.CPU] as the final fallback.
  ///
  /// On Android, INT8-quantized transformer models can trigger native
  /// `SIGSEGV` (`SEGV_ACCERR`) in XNNPACK / NNAPI / QNN execution providers,
  /// so Android sessions are pinned to [OrtProvider.CPU].
  static List<OrtProvider> prioritizeProviders(List<OrtProvider> available, {bool isAndroid = false}) {
    if (isAndroid) {
      return const <OrtProvider>[OrtProvider.CPU];
    }
    final availableSet = available.toSet();
    final ordered = <OrtProvider>[];
    for (final provider in hardwareProviderPriority) {
      if (availableSet.contains(provider)) {
        ordered.add(provider);
      }
    }
    ordered.add(OrtProvider.CPU);
    return List<OrtProvider>.unmodifiable(ordered);
  }

  /// Disables Arm KleidiAI micro-kernels on Android (`onnxruntime-android` 1.28.0),
  /// which can otherwise cause `SIGSEGV` / `SEGV_ACCERR` on mobile ARM64 CPUs.
  static Map<String, String>? _platformSessionConfigs() => isAndroid ? const <String, String>{'mlas.disable_kleidiai': '1'} : null;

  Future<List<OrtProvider>> _resolvePrioritizedProviders() async {
    final cached = _cachedProviders;
    if (cached != null) return cached;
    try {
      final available = await _runtime.getAvailableProviders();
      final prioritized = prioritizeProviders(available, isAndroid: isAndroid);
      _cachedProviders = prioritized;
      return prioritized;
    } catch (e) {
      Log.w('Could not enumerate native ONNX execution providers, falling back to CPU: $e');
      return const <OrtProvider>[OrtProvider.CPU];
    }
  }

  @override
  Future<List<String>> getAvailableExecutionProviders() async {
    final providers = await _resolvePrioritizedProviders();
    return [for (final p in providers) p.name];
  }

  Future<T> _withResolvedModelPath<T>(String modelPath, Future<T> Function(String nativePath) action) async {
    if (modelPath.startsWith('content://')) {
      final fdAdapter = _fdAdapter;
      if (fdAdapter == null) {
        throw ModelCompatibilityException('Zero-copy Android SAF descriptor adapter is unavailable for "$modelPath".');
      }
      final handle = await fdAdapter.openFileDescriptor(DocumentLocator.androidSafDocument(modelPath));
      if (handle == null) {
        throw ModelCompatibilityException('Could not open linked ONNX model file from Android storage: $modelPath');
      }
      try {
        return await action('/proc/self/fd/${handle.fd}');
      } finally {
        await fdAdapter.closeFileDescriptor(handle.handleId);
      }
    }

    final file = File(modelPath);
    if (!await file.exists()) {
      throw ModelCompatibilityException('ONNX model file does not exist on disk: $modelPath');
    }
    return action(modelPath);
  }

  @override
  Future<IOnnxSession> openSession(String modelPath, {int? intraOpThreads, int? interOpThreads}) async {
    final prioritized = await _resolvePrioritizedProviders();
    final hasAccelerator = prioritized.any((p) => p != OrtProvider.CPU);

    return _withResolvedModelPath(modelPath, (effectivePath) async {
      if (hasAccelerator) {
        try {
          final acceleratedOptions = OrtSessionOptions(
            intraOpNumThreads: intraOpThreads ?? 2,
            interOpNumThreads: interOpThreads ?? 1,
            providers: prioritized,
            useArena: true,
            sessionConfigs: _platformSessionConfigs(),
          );
          final session = await _runtime.createSession(effectivePath, options: acceleratedOptions);
          Log.d('ONNX Runtime session opened for "$modelPath" with providers: ${prioritized.map((p) => p.name).join(', ')}');
          return _FlutterOnnxSession(session);
        } catch (e) {
          Log.w(
            'Accelerated ONNX Runtime session failed for "$modelPath" (${prioritized.map((p) => p.name).join(', ')}), retrying on CPU: $e',
          );
        }
      }

      try {
        final cpuOptions = OrtSessionOptions(
          intraOpNumThreads: intraOpThreads ?? 2,
          interOpNumThreads: interOpThreads ?? 1,
          providers: const [OrtProvider.CPU],
          useArena: true,
          sessionConfigs: _platformSessionConfigs(),
        );
        final session = await _runtime.createSession(effectivePath, options: cpuOptions);
        return _FlutterOnnxSession(session);
      } catch (e) {
        throw ModelCompatibilityException('Failed to initialize ONNX Runtime session for "$modelPath": $e');
      }
    });
  }

  @override
  Future<OnnxModelInspection> inspectModel(String modelPath) async {
    if (!modelPath.startsWith('content://')) {
      final file = File(modelPath);
      if (!await file.exists()) {
        throw ModelCompatibilityException('ONNX model file not found: $modelPath');
      }
      final size = await file.length();
      if (size < 16) {
        throw const ModelCompatibilityException('File is too small to be a valid ONNX protobuf model.');
      }
    }

    return _withResolvedModelPath(modelPath, (effectivePath) async {
      final session = await _runtime.createSession(
        effectivePath,
        options: OrtSessionOptions(
          intraOpNumThreads: 1,
          interOpNumThreads: 1,
          providers: const [OrtProvider.CPU],
          sessionConfigs: _platformSessionConfigs(),
        ),
      );
      try {
        final outputInfo = await session.getOutputInfo();
        int? inferredDims;
        for (final info in outputInfo) {
          final shape = info['shape'];
          if (shape is List && shape.isNotEmpty) {
            final last = shape.last;
            if (last is int && last > 0) {
              inferredDims = last;
              break;
            }
          }
        }
        String? producerName;
        try {
          final meta = await session.getMetadata();
          producerName = meta.producerName;
        } catch (_) {
          producerName = null;
        }
        return OnnxModelInspection(
          inputNames: List<String>.unmodifiable(session.inputNames),
          outputNames: List<String>.unmodifiable(session.outputNames),
          inferredOutputDimensions: inferredDims,
          producerName: producerName,
        );
      } finally {
        await session.close();
      }
    });
  }
}

class _FlutterOnnxSession implements IOnnxSession {
  final OrtSession _session;
  bool _closed = false;
  Future<void> _inferenceChain = Future<void>.value();

  _FlutterOnnxSession(this._session);

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _inferenceChain = _inferenceChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  List<String> get inputNames => _session.inputNames;

  @override
  List<String> get outputNames => _session.outputNames;

  @override
  Future<Map<String, OnnxFloat32Tensor>> runInt64Inputs(Map<String, OnnxInt64Tensor> inputs) {
    return _serialized(() async {
      if (_closed) {
        throw StateError('Cannot run inference on a closed ONNX session.');
      }

      final ortInputs = <String, OrtValue>{};
      Map<String, OrtValue>? ortOutputs;
      try {
        for (final entry in inputs.entries) {
          ortInputs[entry.key] = await OrtValue.fromList(entry.value.data, entry.value.shape);
        }

        ortOutputs = await _session.run(ortInputs);
        final result = <String, OnnxFloat32Tensor>{};
        for (final entry in ortOutputs.entries) {
          final flat = await entry.value.asFlattenedList();
          final floatData = Float32List(flat.length);
          for (var i = 0; i < flat.length; i++) {
            final v = flat[i];
            floatData[i] = v is num ? v.toDouble() : 0.0;
          }
          result[entry.key] = OnnxFloat32Tensor(data: floatData, shape: List<int>.unmodifiable(entry.value.shape));
        }
        return result;
      } finally {
        for (final value in ortInputs.values) {
          try {
            await value.dispose();
          } catch (_) {}
        }
        if (ortOutputs != null) {
          for (final value in ortOutputs.values) {
            try {
              await value.dispose();
            } catch (_) {}
          }
        }
      }
    });
  }

  @override
  Future<Map<String, OnnxTensorOutput>> runFloat32Inputs(Map<String, OnnxFloat32Tensor> inputs) {
    return _serialized(() async {
      if (_closed) {
        throw StateError('Cannot run inference on a closed ONNX session.');
      }

      final ortInputs = <String, OrtValue>{};
      Map<String, OrtValue>? ortOutputs;
      try {
        for (final entry in inputs.entries) {
          ortInputs[entry.key] = await OrtValue.fromList(entry.value.data, entry.value.shape);
        }

        ortOutputs = await _session.run(ortInputs);
        final result = <String, OnnxTensorOutput>{};
        for (final entry in ortOutputs.entries) {
          final flat = await entry.value.asFlattenedList();
          final shape = List<int>.unmodifiable(entry.value.shape);
          final isIntegerTensor = flat.isNotEmpty && flat.first is int;
          if (isIntegerTensor) {
            final intData = Int64List(flat.length);
            for (var i = 0; i < flat.length; i++) {
              final v = flat[i];
              intData[i] = v is int ? v : (v is num ? v.toInt() : 0);
            }
            result[entry.key] = OnnxTensorOutput.int64(data: intData, shape: shape);
          } else {
            final floatData = Float32List(flat.length);
            for (var i = 0; i < flat.length; i++) {
              final v = flat[i];
              floatData[i] = v is num ? v.toDouble() : 0.0;
            }
            result[entry.key] = OnnxTensorOutput.float32(data: floatData, shape: shape);
          }
        }
        return result;
      } finally {
        for (final value in ortInputs.values) {
          try {
            await value.dispose();
          } catch (_) {}
        }
        if (ortOutputs != null) {
          for (final value in ortOutputs.values) {
            try {
              await value.dispose();
            } catch (_) {}
          }
        }
      }
    });
  }

  @override
  Future<void> close() {
    return _serialized(() async {
      if (_closed) return;
      _closed = true;
      await _session.close();
    });
  }
}
