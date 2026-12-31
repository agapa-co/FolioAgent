import 'dart:math' as math;

import 'package:folio_agent/ui/ink_theme.dart';
import 'package:material_ui/material_ui.dart';

class ShadSwitch extends StatefulWidget {
  const ShadSwitch({super.key, required this.value, required this.onChanged, this.enabled = true, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;
  final String? semanticLabel;

  @override
  State<ShadSwitch> createState() => _ShadSwitchState();
}

class _ShadSwitchState extends State<ShadSwitch> {
  bool _focused = false;

  void _toggle() {
    if (widget.enabled && widget.onChanged != null) {
      widget.onChanged!(!widget.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final sw = theme.switchTheme;
    final cs = theme.colorScheme;
    final active = widget.enabled && widget.onChanged != null;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations ? Duration.zero : const Duration(milliseconds: 160);

    final trackColor = widget.value ? (sw.checkedTrackColor ?? cs.primary) : (sw.uncheckedTrackColor ?? cs.border);
    final thumbColor = sw.thumbColor ?? cs.primaryForeground;

    Widget pill = AnimatedContainer(
      duration: duration,
      width: 44,
      height: 24,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(999),
        border: _focused ? Border.all(color: cs.ring, width: 2) : null,
      ),
      child: AnimatedAlign(
        duration: duration,
        curve: Curves.easeOut,
        alignment: widget.value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(color: thumbColor, shape: BoxShape.circle),
        ),
      ),
    );

    if (!widget.enabled) {
      pill = Opacity(opacity: theme.disabledOpacity, child: pill);
    }

    return Semantics(
      toggled: widget.value,
      enabled: active,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: active,
        actions: active
            ? <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    _toggle();
                    return null;
                  },
                ),
                ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                  onInvoke: (_) {
                    _toggle();
                    return null;
                  },
                ),
              }
            : const <Type, Action<Intent>>{},
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        mouseCursor: active ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: active ? _toggle : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Center(widthFactor: 1.0, heightFactor: 1.0, child: pill),
          ),
        ),
      ),
    );
  }
}

class ShadCheckbox extends StatefulWidget {
  const ShadCheckbox({super.key, required this.value, required this.onChanged, this.enabled = true, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;
  final String? semanticLabel;

  @override
  State<ShadCheckbox> createState() => _ShadCheckboxState();
}

class _ShadCheckboxState extends State<ShadCheckbox> {
  bool _focused = false;

  void _toggle() {
    if (widget.enabled && widget.onChanged != null) {
      widget.onChanged!(!widget.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final cb = theme.checkboxTheme;
    final cs = theme.colorScheme;
    final active = widget.enabled && widget.onChanged != null;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations ? Duration.zero : const Duration(milliseconds: 140);
    final checkedFill = cb.color ?? cs.primary;
    final uncheckedFill = cb.uncheckedColor ?? Colors.transparent;
    final radius = cb.decoration?.border?.radius ?? BorderRadius.circular(6);
    final borderColor = _focused ? cs.ring : (widget.value ? checkedFill : (cb.decoration?.border?.color ?? cs.border));
    final borderWidth = cb.decoration?.border?.width ?? 2;

    Widget box = AnimatedContainer(
      duration: duration,
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: widget.value ? checkedFill : uncheckedFill,
        borderRadius: radius,
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: widget.value ? Icon(Icons.check_rounded, size: 14, color: cs.primaryForeground) : null,
    );

    if (_focused) {
      box = Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cs.ring, width: 2),
        ),
        child: box,
      );
    }

    if (!widget.enabled) {
      box = Opacity(opacity: theme.disabledOpacity, child: box);
    }

    return Semantics(
      checked: widget.value,
      enabled: active,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: active,
        actions: active
            ? <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    _toggle();
                    return null;
                  },
                ),
                ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                  onInvoke: (_) {
                    _toggle();
                    return null;
                  },
                ),
              }
            : const <Type, Action<Intent>>{},
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        mouseCursor: active ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: active ? _toggle : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Center(widthFactor: 1.0, heightFactor: 1.0, child: box),
          ),
        ),
      ),
    );
  }
}

class ShadRadio<T> extends StatefulWidget {
  const ShadRadio({super.key, required this.value, this.label});

  final T value;
  final Widget? label;

  @override
  State<ShadRadio<T>> createState() => _ShadRadioState<T>();
}

class _ShadRadioState<T> extends State<ShadRadio<T>> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scope = _ShadRadioScope.of<T>(context);
    final theme = ShadTheme.of(context);
    final cs = theme.colorScheme;
    final radioTheme = theme.radioTheme;
    final selected = scope?.groupValue == widget.value;
    final fill = radioTheme.color ?? cs.primary;
    final strokeColor = _focused ? cs.ring : (selected ? fill : (radioTheme.decoration?.border?.color ?? cs.border));
    final strokeWidth = radioTheme.decoration?.border?.width ?? 2;

    final circle = Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: strokeColor, width: strokeWidth),
      ),
      child: selected
          ? Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
            )
          : null,
    );

    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      checked: selected,
      child: FocusableActionDetector(
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              scope?.onSelected(widget.value);
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              scope?.onSelected(widget.value);
              return null;
            },
          ),
        },
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        mouseCursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => scope?.onSelected(widget.value),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 4),
            decoration: _focused
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cs.ring, width: 2),
                  )
                : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                circle,
                if (widget.label != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: DefaultTextStyle(
                      style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: cs.foreground),
                      child: widget.label!,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShadRadioScope<T> extends InheritedWidget {
  const _ShadRadioScope({required this.groupValue, required this.onSelected, required super.child});

  final T? groupValue;
  final ValueChanged<T> onSelected;

  static _ShadRadioScope<T>? of<T>(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShadRadioScope<T>>();

  @override
  bool updateShouldNotify(_ShadRadioScope<T> oldWidget) => groupValue != oldWidget.groupValue;
}

class ShadRadioGroup<T> extends StatefulWidget {
  const ShadRadioGroup({super.key, this.initialValue, required this.items, this.onChanged, this.spacing = 8, this.axis = Axis.vertical});

  final T? initialValue;
  final List<Widget> items;
  final ValueChanged<T?>? onChanged;
  final double spacing;
  final Axis axis;

  @override
  State<ShadRadioGroup<T>> createState() => _ShadRadioGroupState<T>();
}

class _ShadRadioGroupState<T> extends State<ShadRadioGroup<T>> {
  late T? _value = widget.initialValue;

  @override
  void didUpdateWidget(ShadRadioGroup<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue) _value = widget.initialValue;
  }

  void _select(T v) {
    setState(() => _value = v);
    widget.onChanged?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    return _ShadRadioScope<T>(
      groupValue: _value,
      onSelected: _select,
      child: widget.axis == Axis.horizontal
          ? Wrap(spacing: widget.spacing, runSpacing: widget.spacing, children: widget.items)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: widget.spacing,
              children: widget.items,
            ),
    );
  }
}

class ShadOption<T> extends StatelessWidget {
  const ShadOption({super.key, required this.value, required this.child});

  final T value;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class ShadSelect<T> extends StatefulWidget {
  const ShadSelect({
    super.key,
    this.initialValue,
    this.placeholder,
    required this.options,
    required this.selectedOptionBuilder,
    this.onChanged,
    this.minWidth,
    this.maxMenuWidth,
    this.padding,
    this.decoration,
    this.enabled = true,
    this.semanticLabel,
  });

  final T? initialValue;
  final Widget? placeholder;
  final List<ShadOption<T>> options;
  final Widget Function(BuildContext context, T value) selectedOptionBuilder;
  final ValueChanged<T?>? onChanged;
  final double? minWidth;
  final double? maxMenuWidth;
  final EdgeInsetsGeometry? padding;
  final ShadDecoration? decoration;
  final bool enabled;
  final String? semanticLabel;

  @override
  State<ShadSelect<T>> createState() => _ShadSelectState<T>();
}

class _ShadSelectState<T> extends State<ShadSelect<T>> {
  late T? _value = widget.initialValue;
  bool _menuOpen = false;
  bool _keyboardFocused = false;

  @override
  void didUpdateWidget(ShadSelect<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue) _value = widget.initialValue;
  }

  Future<void> _openMenu() async {
    if (!widget.enabled || widget.options.isEmpty) return;
    setState(() => _menuOpen = true);
    final box = context.findRenderObject() as RenderBox;
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final overlay = rootNavigator.overlay!.context.findRenderObject() as RenderBox;
    final topLeft = box.localToGlobal(Offset(0, box.size.height + 4), ancestor: overlay);
    final position = RelativeRect.fromLTRB(
      topLeft.dx,
      topLeft.dy,
      overlay.size.width - topLeft.dx - box.size.width,
      overlay.size.height - topLeft.dy,
    );

    final theme = ShadTheme.of(context);
    final cs = theme.colorScheme;
    final availableWidth = math.max(160.0, overlay.size.width - 32.0);
    final effectiveMinWidth = math.max(widget.minWidth ?? 0.0, box.size.width).clamp(0.0, availableWidth);
    final effectiveMaxWidth = math.max(effectiveMinWidth, math.min(availableWidth, widget.maxMenuWidth ?? 360.0));

    final chosen = await showMenu<T>(
      context: context,
      useRootNavigator: true,
      position: position,
      color: cs.popover,
      constraints: BoxConstraints(minWidth: effectiveMinWidth, maxWidth: effectiveMaxWidth),
      items: [
        for (final opt in widget.options)
          PopupMenuItem<T>(
            value: opt.value,
            child: Semantics(
              selected: opt.value == _value,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(width: 20, child: opt.value == _value ? Icon(Icons.check_rounded, size: 16, color: cs.primary) : null),
                  const SizedBox(width: 8),
                  Flexible(
                    child: DefaultTextStyle(
                      style:
                          (opt.value == _value ? theme.optionTheme.selectedTextStyle : theme.optionTheme.textStyle) ??
                          Theme.of(context).textTheme.bodyLarge!.copyWith(color: cs.popoverForeground),
                      child: opt.child,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );

    if (mounted) setState(() => _menuOpen = false);
    if (chosen != null) {
      setState(() => _value = chosen);
      widget.onChanged?.call(chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final cs = theme.colorScheme;
    final hasValue = _value != null && widget.options.any((o) => o.value == _value);
    final label = hasValue ? widget.selectedOptionBuilder(context, _value as T) : (widget.placeholder ?? const SizedBox.shrink());

    final trigger = InkDecoratedBox(
      decoration:
          widget.decoration ??
          ShadDecoration(
            color: cs.secondary,
            border: ShadBorder.all(width: 0, radius: theme.radius),
            secondaryFocusedBorder: ShadBorder.all(width: 2, color: cs.ring, radius: theme.radius),
          ),
      focused: _menuOpen || _keyboardFocused,
      defaultRadius: theme.radius,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: widget.minWidth ?? 48, minHeight: 48),
        child: Padding(
          padding: widget.padding ?? const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: label),
              const SizedBox(width: 8),
              Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: cs.mutedForeground),
            ],
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: widget.enabled,
        actions: widget.enabled
            ? <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    _openMenu();
                    return null;
                  },
                ),
                ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                  onInvoke: (_) {
                    _openMenu();
                    return null;
                  },
                ),
              }
            : const <Type, Action<Intent>>{},
        onShowFocusHighlight: (v) => setState(() => _keyboardFocused = v),
        mouseCursor: widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? _openMenu : null,
          child: widget.enabled ? trigger : Opacity(opacity: theme.disabledOpacity, child: trigger),
        ),
      ),
    );
  }
}

class ShadSelectFormField<T> extends FormField<T> {
  ShadSelectFormField({
    super.key,
    super.initialValue,
    Widget? label,
    Widget? placeholder,
    required List<ShadOption<T>> options,
    required Widget Function(BuildContext context, T value) selectedOptionBuilder,
    ValueChanged<T?>? onChanged,
    double? minWidth,
    EdgeInsetsGeometry? padding,
    ShadDecoration? decoration,
    super.validator,
  }) : super(
         builder: (state) {
           final cs = ShadTheme.of(state.context).colorScheme;
           final errorText = state.errorText;
           return Column(
             crossAxisAlignment: CrossAxisAlignment.stretch,
             mainAxisSize: MainAxisSize.min,
             children: [
               if (label != null) ...[label, const SizedBox(height: 8)],
               ShadSelect<T>(
                 initialValue: state.value,
                 placeholder: placeholder,
                 options: options,
                 selectedOptionBuilder: selectedOptionBuilder,
                 minWidth: minWidth,
                 padding: padding,
                 decoration: decoration,
                 onChanged: (v) {
                   state.didChange(v);
                   onChanged?.call(v);
                 },
               ),
               if (errorText != null && errorText.isNotEmpty) ...[
                 const SizedBox(height: 8),
                 Semantics(
                   container: true,
                   liveRegion: true,
                   child: Text(errorText, style: Theme.of(state.context).textTheme.bodySmall!.copyWith(color: cs.destructive)),
                 ),
               ],
             ],
           );
         },
       );
}

class ShadTabsController<T> extends ChangeNotifier {
  ShadTabsController({required T value}) : _value = value;

  T _value;
  T get value => _value;

  void select(T newValue) {
    if (_value == newValue) return;
    _value = newValue;
    notifyListeners();
  }
}

class ShadTab<T> {
  const ShadTab({
    required this.value,
    required this.child,
    this.content,
    this.height,
    this.padding,
    this.decoration,
    this.selectedDecoration,
  });

  final T value;
  final Widget child;
  final Widget? content;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final ShadDecoration? decoration;
  final ShadDecoration? selectedDecoration;
}

class ShadTabs<T> extends StatefulWidget {
  const ShadTabs({
    super.key,
    required this.controller,
    required this.tabs,
    this.padding,
    this.gap = 0,
    this.decoration,
    this.tabBarConstraints,
    this.contentConstraints,
    this.onChanged,
  });

  final ShadTabsController<T> controller;
  final List<ShadTab<T>> tabs;
  final EdgeInsetsGeometry? padding;
  final double gap;
  final ShadDecoration? decoration;
  final BoxConstraints? tabBarConstraints;
  final BoxConstraints? contentConstraints;
  final ValueChanged<T>? onChanged;

  @override
  State<ShadTabs<T>> createState() => _ShadTabsState<T>();
}

class _ShadTabsState<T> extends State<ShadTabs<T>> {
  T? _focusedTab;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(ShadTabs<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final cs = theme.colorScheme;
    final selectedValue = widget.controller.value;

    ShadTab<T>? activeTab;
    for (final tab in widget.tabs) {
      if (tab.value == selectedValue) {
        activeTab = tab;
        break;
      }
    }
    activeTab ??= widget.tabs.isNotEmpty ? widget.tabs.first : null;

    Widget bar = InkDecoratedBox(
      decoration: widget.decoration,
      defaultRadius: theme.radius,
      child: Padding(
        padding: widget.padding ?? EdgeInsets.zero,
        child: Row(
          children: [
            for (final tab in widget.tabs)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: tab.value == selectedValue,
                  child: FocusableActionDetector(
                    actions: <Type, Action<Intent>>{
                      ActivateIntent: CallbackAction<ActivateIntent>(
                        onInvoke: (_) {
                          widget.controller.select(tab.value);
                          widget.onChanged?.call(tab.value);
                          return null;
                        },
                      ),
                      ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                        onInvoke: (_) {
                          widget.controller.select(tab.value);
                          widget.onChanged?.call(tab.value);
                          return null;
                        },
                      ),
                    },
                    onShowFocusHighlight: (focused) {
                      setState(() {
                        if (focused) {
                          _focusedTab = tab.value;
                        } else if (_focusedTab == tab.value) {
                          _focusedTab = null;
                        }
                      });
                    },
                    mouseCursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        widget.controller.select(tab.value);
                        widget.onChanged?.call(tab.value);
                      },
                      child: InkDecoratedBox(
                        decoration:
                            (tab.value == selectedValue ? tab.selectedDecoration : tab.decoration)?.mergeWith(
                              ShadDecoration(
                                secondaryFocusedBorder: ShadBorder.all(width: 2, color: cs.ring, radius: theme.radius),
                              ),
                            ) ??
                            ShadDecoration(
                              secondaryFocusedBorder: ShadBorder.all(width: 2, color: cs.ring, radius: theme.radius),
                            ),
                        focused: _focusedTab == tab.value,
                        defaultRadius: theme.radius,
                        child: Container(
                          constraints: BoxConstraints(minHeight: math.max(48, tab.height ?? 48)),
                          padding: tab.padding ?? EdgeInsets.zero,
                          alignment: Alignment.center,
                          child: tab.child,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (widget.tabBarConstraints != null) {
      bar = ConstrainedBox(constraints: widget.tabBarConstraints!, child: bar);
    }

    Widget? content = activeTab?.content;
    if (content != null && widget.contentConstraints != null) {
      content = ConstrainedBox(constraints: widget.contentConstraints!, child: content);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        bar,
        if (content != null) ...[if (widget.gap > 0) SizedBox(height: widget.gap), content],
      ],
    );
  }
}
