import 'dart:async';

import 'package:folio_agent/application/core/feedback/toast_duration.dart';
import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/ui/ink_kit.dart';

enum ToastificationType { info, success, warning, error }

final _toastHostKey = GlobalKey<_AppToastHostState>();

/// Hosts a single floating Ink toast above [child] inside the app's
/// `ShadTheme` + `MediaQuery` scope (replacing `toastification`).
class AppToastHost extends StatefulWidget {
  AppToastHost({required this.child}) : super(key: _toastHostKey);

  final Widget child;

  @override
  State<AppToastHost> createState() => _AppToastHostState();
}

class _AppToastHostState extends State<AppToastHost> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: AppMotion.fast, reverseDuration: AppMotion.fast);

  int _idCounter = 0;
  int? _activeId;
  String? _message;
  ToastificationType _type = ToastificationType.info;
  bool _selectable = false;
  String? _actionLabel;
  VoidCallback? _onAction;
  Timer? _autoCloseTimer;

  @override
  void dispose() {
    _autoCloseTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _show({
    required String message,
    required ToastificationType type,
    Duration? duration,
    required bool persistent,
    required bool selectable,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    _autoCloseTimer?.cancel();
    final id = ++_idCounter;
    setState(() {
      _activeId = id;
      _message = message;
      _type = type;
      _selectable = selectable;
      _actionLabel = actionLabel;
      _onAction = onAction;
    });

    if (context.animationsEnabled) {
      _controller.forward(from: 0);
    } else {
      _controller.value = 1;
    }

    if (!persistent) {
      final effective = duration ?? ToastDuration.calculateToastDuration(message);
      _autoCloseTimer = Timer(effective, () => _dismiss(id, animate: true));
    }
  }

  Future<void> _dismiss(int id, {required bool animate}) async {
    if (_activeId != id || !mounted) return;
    _autoCloseTimer?.cancel();
    if (animate && context.animationsEnabled) {
      await _controller.reverse();
    }
    if (!mounted || _activeId != id) return;
    setState(() {
      _activeId = null;
      _message = null;
      _actionLabel = null;
      _onAction = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final msg = _message;
    final id = _activeId;
    final curved = CurvedAnimation(parent: _controller, curve: AppMotion.decelerate, reverseCurve: AppMotion.accelerate);

    return Stack(
      children: [
        widget.child,
        if (msg != null && id != null)
          // Isolate MediaQuery inset subscriptions inside a leaf Builder under
          // Positioned.fill so system bar / keyboard inset ticks never rebuild
          // the entire app tree while keeping Stack ParentData valid.
          Positioned.fill(
            child: Builder(
              builder: (toastContext) {
                final bottomMargin = 96 + MediaQuery.paddingOf(toastContext).bottom + MediaQuery.viewInsetsOf(toastContext).bottom;
                return Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(16, 0, 16, bottomMargin),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: RepaintBoundary(
                        child: FadeTransition(
                          opacity: curved,
                          child: SlideTransition(
                            position: Tween<Offset>(begin: const Offset(0, 0.25), end: Offset.zero).animate(curved),
                            child: Dismissible(
                              key: ValueKey(id),
                              direction: DismissDirection.horizontal,
                              onDismissed: (_) => _dismiss(id, animate: false),
                              child: AppToastCard(
                                message: msg,
                                type: _type,
                                selectable: _selectable,
                                actionLabel: _actionLabel,
                                onAction: _onAction == null
                                    ? null
                                    : () {
                                        final cb = _onAction!;
                                        unawaited(_dismiss(id, animate: true));
                                        cb();
                                      },
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// Shows a single Ink toast: inverse monochrome ink
/// surface (`foreground` fill, `background` text/action pill), radius `lg`,
/// floating elevation, 20dp leading semantic glyph in the opposite theme's
/// palette (none for `info`), swipe to dismiss, and a 4s+ reading-time default
/// duration.
///
/// Set [persistent] to disable auto-close (for one-time secrets the user must
/// copy before dismissing) and [selectable] to render [SelectableText].
void showAppToast(
  String message, {
  ToastificationType type = ToastificationType.info,
  Duration? duration,
  bool persistent = false,
  bool selectable = false,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  _toastHostKey.currentState?._show(
    message: message,
    type: type,
    duration: duration,
    persistent: persistent,
    selectable: selectable,
    actionLabel: actionLabel,
    onAction: onAction,
  );
}

/// Visual surface of an Ink toast, also rendered directly by design
/// previews.
class AppToastCard extends StatelessWidget {
  const AppToastCard({
    super.key,
    required this.message,
    this.type = ToastificationType.info,
    this.selectable = false,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final ToastificationType type;
  final bool selectable;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final shad = ShadTheme.of(context);
    final colorScheme = shad.colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // Semantic glyph uses the opposite theme's colour so it stays legible on
    // the inverse monochrome ink (`foreground`) fill regardless of chosen accent.
    final otherScheme = shad.brightness == Brightness.dark ? AppTheme.lightTheme.colorScheme : AppTheme.darkTheme.colorScheme;

    final ({IconData icon, Color color})? leading = switch (type) {
      ToastificationType.success => (icon: Icons.check_circle_rounded, color: otherScheme.success),
      ToastificationType.warning => (icon: Icons.warning_rounded, color: otherScheme.warning),
      ToastificationType.error => (icon: Icons.error_rounded, color: otherScheme.destructive),
      _ => null,
    };

    final style = textTheme.bodyMedium!.copyWith(color: colorScheme.background);

    return Semantics(
      container: true,
      liveRegion: true,
      excludeSemantics: !selectable && actionLabel == null,
      label: message,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsetsDirectional.all(16),
          decoration: AppShadows.floatingDecoration(
            context,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            color: colorScheme.foreground,
          ),
          child: Row(
            children: [
              if (leading != null) ...[Icon(leading.icon, size: AppIconSize.control, color: leading.color), const SizedBox(width: 12)],
              Expanded(
                child: selectable ? SelectableText(message, style: style) : Text(message, style: style),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(width: 12),
                Material(
                  color: colorScheme.background,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onAction,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                      child: Text(
                        actionLabel!,
                        style: textTheme.labelLarge!.copyWith(
                          color: colorScheme.foreground,
                          leadingDistribution: TextLeadingDistribution.even,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
