import 'dart:async';

import 'package:flutter/services.dart';

/// Bridges native OS drag-and-drop events from Linux GTK3 (`drag-data-received`)
/// and Windows Win32 (`WM_DROPFILES`) into Flutter screens.
class DesktopDropService {
  static const String channelName = 'dev.folioagent.app/desktop_drop';

  final MethodChannel _channel;
  final StreamController<bool> _dragActiveController = StreamController<bool>.broadcast();
  final StreamController<List<String>> _droppedPathsController = StreamController<List<String>>.broadcast();

  bool _isDragActive = false;
  bool _disposed = false;

  DesktopDropService({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  bool get isDragActive => _isDragActive;

  Stream<bool> get dragActiveStream => _dragActiveController.stream;

  Stream<List<String>> get droppedPathsStream => _droppedPathsController.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'onDragEntered':
        setDragActive(true);
        return true;
      case 'onDragExited':
        setDragActive(false);
        return true;
      case 'onPathsDropped':
        setDragActive(false);
        final args = call.arguments as Map?;
        final rawPaths = args?['paths'] as List?;
        if (rawPaths != null) {
          final paths = [
            for (final item in rawPaths)
              if (item != null && item.toString().trim().isNotEmpty) item.toString().trim(),
          ];
          if (paths.isNotEmpty) {
            dispatchDroppedPaths(paths);
          }
        }
        return true;
      default:
        return null;
    }
  }

  /// Programmatically toggles the visual drop overlay (usable by native events & tests).
  void setDragActive(bool active) {
    if (_disposed || _isDragActive == active) return;
    _isDragActive = active;
    if (!_dragActiveController.isClosed) {
      _dragActiveController.add(active);
    }
  }

  /// Programmatically dispatches dropped OS paths (usable by native events & tests).
  void dispatchDroppedPaths(List<String> paths) {
    if (_disposed || paths.isEmpty) return;
    setDragActive(false);
    if (!_droppedPathsController.isClosed) {
      _droppedPathsController.add(List.unmodifiable(paths));
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    await _dragActiveController.close();
    await _droppedPathsController.close();
  }
}
