import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Global intent: focus the Search screen query input (`Ctrl/Cmd+K`).
class FocusSearchIntent extends Intent {
  const FocusSearchIntent();
}

/// Global intent: open the Global Command Palette (`Ctrl/Cmd+Shift+P`).
class OpenCommandPaletteIntent extends Intent {
  const OpenCommandPaletteIntent();
}

/// Global intent: open AI Assistant and start a fresh chat (`Ctrl/Cmd+N`).
class NewChatIntent extends Intent {
  const NewChatIntent();
}

/// Global intent: navigate directly to shell branch [branchIndex] (`Ctrl/Cmd+1..4`).
class NavigateBranchIntent extends Intent {
  const NavigateBranchIntent(this.branchIndex);

  final int branchIndex;
}

/// Global intent: collapse or expand the desktop navigation sidebar (`Ctrl/Cmd+B`).
class ToggleSidebarIntent extends Intent {
  const ToggleSidebarIntent();
}

/// Screen-scoped intent: open or focus in-document / in-screen find (`Ctrl/Cmd+F`).
class FindInDocumentIntent extends Intent {
  const FindInDocumentIntent();
}

/// Screen-scoped intent: cancel active operation, exit selection, or close overlay (`Esc`).
class DismissOrCancelIntent extends Intent {
  const DismissOrCancelIntent();
}

/// Canonical desktop keyboard shortcut activators shared across Windows & Linux.
class AppShortcutBindings {
  AppShortcutBindings._();

  static Map<ShortcutActivator, Intent> globalShellShortcuts() => <ShortcutActivator, Intent>{
    const SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true): const OpenCommandPaletteIntent(),
    const SingleActivator(LogicalKeyboardKey.keyP, meta: true, shift: true): const OpenCommandPaletteIntent(),
    const SingleActivator(LogicalKeyboardKey.keyK, control: true): const FocusSearchIntent(),
    const SingleActivator(LogicalKeyboardKey.keyK, meta: true): const FocusSearchIntent(),
    const SingleActivator(LogicalKeyboardKey.keyN, control: true): const NewChatIntent(),
    const SingleActivator(LogicalKeyboardKey.keyN, meta: true): const NewChatIntent(),
    const SingleActivator(LogicalKeyboardKey.keyB, control: true): const ToggleSidebarIntent(),
    const SingleActivator(LogicalKeyboardKey.keyB, meta: true): const ToggleSidebarIntent(),
    const SingleActivator(LogicalKeyboardKey.digit1, control: true): const NavigateBranchIntent(0),
    const SingleActivator(LogicalKeyboardKey.digit2, control: true): const NavigateBranchIntent(1),
    const SingleActivator(LogicalKeyboardKey.digit3, control: true): const NavigateBranchIntent(2),
    const SingleActivator(LogicalKeyboardKey.digit4, control: true): const NavigateBranchIntent(3),
    const SingleActivator(LogicalKeyboardKey.digit1, meta: true): const NavigateBranchIntent(0),
    const SingleActivator(LogicalKeyboardKey.digit2, meta: true): const NavigateBranchIntent(1),
    const SingleActivator(LogicalKeyboardKey.digit3, meta: true): const NavigateBranchIntent(2),
    const SingleActivator(LogicalKeyboardKey.digit4, meta: true): const NavigateBranchIntent(3),
  };

  static const Map<ShortcutActivator, Intent> findAndEscapeShortcuts = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.keyF, control: true): FindInDocumentIntent(),
    SingleActivator(LogicalKeyboardKey.keyF, meta: true): FindInDocumentIntent(),
    SingleActivator(LogicalKeyboardKey.escape): DismissOrCancelIntent(),
  };
}

/// Wraps a document viewer or screen to handle `Ctrl/Cmd+F` (in-document find)
/// and `Esc` (close find bar / exit multi-select / cancel).
///
/// Registers both Flutter `Shortcuts`/`Actions` AND a route- & tab-aware
/// [HardwareKeyboard] listener so `Ctrl/Cmd+F` and `Esc` work reliably on
/// desktop even when no text field inside the screen currently holds focus.
class DocumentFindShortcutScope extends StatefulWidget {
  const DocumentFindShortcutScope({super.key, required this.child, this.onFind, this.onEscape});

  final Widget child;
  final VoidCallback? onFind;

  /// Return `true` when `Esc` was consumed by this screen; return `false` to
  /// let outer scopes (such as modal dialogs or routes) handle it.
  final bool Function()? onEscape;

  @override
  State<DocumentFindShortcutScope> createState() => _DocumentFindShortcutScopeState();
}

class _DocumentFindShortcutScopeState extends State<DocumentFindShortcutScope> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  bool _isScreenActive() {
    if (!mounted) return false;
    if (!TickerMode.valuesOf(context).enabled) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    return true;
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!_isScreenActive()) return false;

    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final hasControlOrMeta =
        pressed.contains(LogicalKeyboardKey.controlLeft) ||
        pressed.contains(LogicalKeyboardKey.controlRight) ||
        pressed.contains(LogicalKeyboardKey.metaLeft) ||
        pressed.contains(LogicalKeyboardKey.metaRight);

    if (widget.onFind != null && hasControlOrMeta && event.logicalKey == LogicalKeyboardKey.keyF) {
      widget.onFind!();
      return true;
    }

    if (widget.onEscape != null && !hasControlOrMeta && event.logicalKey == LogicalKeyboardKey.escape) {
      return widget.onEscape!();
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: AppShortcutBindings.findAndEscapeShortcuts,
      child: Actions(
        actions: <Type, Action<Intent>>{
          if (widget.onFind != null)
            FindInDocumentIntent: CallbackAction<FindInDocumentIntent>(
              onInvoke: (_) {
                widget.onFind!();
                return null;
              },
            ),
          if (widget.onEscape != null) DismissOrCancelIntent: _ConditionalEscapeAction(widget.onEscape!),
        },
        child: Focus(autofocus: false, canRequestFocus: false, child: widget.child),
      ),
    );
  }
}

class _ConditionalEscapeAction extends Action<DismissOrCancelIntent> {
  _ConditionalEscapeAction(this.handler);

  final bool Function() handler;

  @override
  bool isEnabled(DismissOrCancelIntent intent) => true;

  @override
  bool consumesKey(DismissOrCancelIntent intent) => false;

  @override
  Object? invoke(DismissOrCancelIntent intent) {
    handler();
    return null;
  }
}

/// Ink reference dialog displaying FolioAgent's desktop keyboard shortcuts.
Future<void> showKeyboardShortcutsDialog(BuildContext context) {
  const shortcuts = <(String keys, String description)>[
    ('Ctrl + Shift + P', 'Open Global Command Palette'),
    ('Ctrl + K', 'Focus Search from anywhere'),
    ('Ctrl + N', 'Start a new AI Assistant chat'),
    ('Ctrl + 1..4', 'Switch between Search, Library, Assistant & Settings'),
    ('Ctrl + B', 'Collapse or expand the navigation sidebar'),
    ('Ctrl + F', 'Find in active document, viewer, or chat'),
    ('Ctrl + W', 'Close active document viewer tab'),
    ('Ctrl + Shift + T', 'Reopen most recently closed viewer tab'),
    (r'Ctrl + \', 'Toggle side-by-side split document viewer'),
    ('Esc', 'Close overlay, find bar, preview pane, or cancel selection'),
    ('Tab / Shift+Tab', 'Move keyboard focus with ring outline'),
    ('Arrow Left / Right', 'Resize focused split-pane divider'),
  ];

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final colors = ShadTheme.of(dialogContext).colorScheme;
      final textTheme = Theme.of(dialogContext).textTheme;
      return AppDialog(
        key: const Key('keyboard_shortcuts_dialog'),
        title: 'Keyboard shortcuts',
        maxWidth: 460,
        actions: [ShadButton.ghost(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Close'))],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < shortcuts.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
                    child: Text(
                      shortcuts[i].$1,
                      style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(shortcuts[i].$2, style: textTheme.bodyMedium!.copyWith(color: colors.foreground)),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    },
  );
}
