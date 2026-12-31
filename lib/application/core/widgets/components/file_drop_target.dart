import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Desktop OS drag-and-drop wrapper.
///
/// Subscribes to [desktopDropServiceProvider] while this subtree's [TickerMode]
/// is active (so hidden branches of [StatefulShellRoute.indexedStack] never
/// steal file drops from the currently visible screen) and renders an opaque
/// Ink drop overlay while files/folders are dragged over the window.
class FileDropTarget extends ConsumerStatefulWidget {
  const FileDropTarget({
    super.key,
    required this.child,
    required this.onPathsDropped,
    required this.overlayTitle,
    required this.overlaySubtitle,
    this.overlayIcon = Icons.file_download_rounded,
    this.enabled = true,
  });

  final Widget child;
  final FutureOr<void> Function(List<String> paths) onPathsDropped;
  final String overlayTitle;
  final String overlaySubtitle;
  final IconData overlayIcon;
  final bool enabled;

  @override
  ConsumerState<FileDropTarget> createState() => _FileDropTargetState();
}

class _FileDropTargetState extends ConsumerState<FileDropTarget> {
  StreamSubscription<bool>? _dragSub;
  StreamSubscription<List<String>>? _dropSub;
  bool _isDraggingOver = false;

  @override
  void initState() {
    super.initState();
    final dropService = ref.read(desktopDropServiceProvider);
    _isDraggingOver = dropService.isDragActive;
    _dragSub = dropService.dragActiveStream.listen((active) {
      if (!mounted) return;
      if (!widget.enabled || !TickerMode.valuesOf(context).enabled) {
        if (_isDraggingOver) setState(() => _isDraggingOver = false);
        return;
      }
      setState(() => _isDraggingOver = active);
    });
    _dropSub = dropService.droppedPathsStream.listen((paths) {
      if (!mounted || !widget.enabled) return;
      if (!TickerMode.valuesOf(context).enabled) return;
      if (_isDraggingOver) setState(() => _isDraggingOver = false);
      unawaited(Future<void>.sync(() => widget.onPathsDropped(paths)));
    });
  }

  @override
  void dispose() {
    unawaited(_dragSub?.cancel());
    unawaited(_dropSub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showOverlay = widget.enabled && _isDraggingOver && TickerMode.valuesOf(context).enabled;
    if (!showOverlay) return widget.child;

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: ColoredBox(
              key: const Key('desktop_file_drop_overlay'),
              color: colors.scrim,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Container(
                    margin: const EdgeInsetsDirectional.all(24),
                    padding: const EdgeInsetsDirectional.all(24),
                    decoration: BoxDecoration(
                      color: colors.popover,
                      borderRadius: BorderRadius.circular(AppRadii.xxl),
                      border: Border.all(color: colors.ring, width: 2),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(widget.overlayIcon, size: AppIconSize.emblem, color: colors.foreground),
                        const SizedBox(height: 16),
                        Text(widget.overlayTitle, style: textTheme.titleLarge, textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        Text(
                          widget.overlaySubtitle,
                          style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
