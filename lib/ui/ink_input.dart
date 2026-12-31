import 'package:folio_agent/ui/ink_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

class ShadInput extends StatefulWidget {
  const ShadInput({
    super.key,
    this.controller,
    this.focusNode,
    this.initialValue,
    this.placeholder,
    this.leading,
    this.trailing,
    this.autofocus = false,
    this.enabled = true,
    this.obscureText = false,
    this.maxLength,
    this.keyboardType,
    this.textInputAction,
    this.padding,
    this.constraints,
    this.decoration,
    this.onChanged,
    this.onSubmitted,
    this.hasError = false,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? initialValue;
  final Widget? placeholder;
  final Widget? leading;
  final Widget? trailing;
  final bool autofocus;
  final bool enabled;
  final bool obscureText;
  final int? maxLength;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final ShadDecoration? decoration;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool hasError;

  @override
  State<ShadInput> createState() => _ShadInputState();
}

class _ShadInputState extends State<ShadInput> {
  late final TextEditingController _controller = widget.controller ?? TextEditingController(text: widget.initialValue);
  FocusNode? _internalFocusNode;
  FocusNode get _focusNode => widget.focusNode ?? (_internalFocusNode ??= FocusNode());
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
    _controller.addListener(_onTextChange);
  }

  @override
  void didUpdateWidget(ShadInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _internalFocusNode)?.removeListener(_onFocusChange);
      if (widget.focusNode != null) {
        _internalFocusNode?.dispose();
        _internalFocusNode = null;
      }
      _focusNode.addListener(_onFocusChange);
      _focused = _focusNode.hasFocus;
    }
    if (widget.controller == null && widget.initialValue != null && widget.initialValue != oldWidget.initialValue) {
      _controller.text = widget.initialValue!;
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _internalFocusNode?.dispose();
    _controller.removeListener(_onTextChange);
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (mounted) setState(() => _focused = _focusNode.hasFocus);
  }

  void _onTextChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final inputTheme = theme.inputTheme;
    final cs = theme.colorScheme;

    final decoration = (inputTheme.decoration ?? const ShadDecoration()).mergeWith(widget.decoration);
    final padding = (widget.padding ?? inputTheme.padding ?? const EdgeInsets.all(16)).resolve(Directionality.of(context));
    final constraints = widget.constraints ?? inputTheme.constraints ?? const BoxConstraints(minHeight: 56);
    final style = inputTheme.style ?? Theme.of(context).textTheme.bodyLarge!.copyWith(color: cs.foreground);
    final placeholderStyle = inputTheme.placeholderStyle ?? style.copyWith(color: cs.mutedForeground);

    final placeholderText = widget.placeholder is Text ? (widget.placeholder as Text).data : null;

    Widget field = Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [
        if (_controller.text.isEmpty && widget.placeholder != null)
          IgnorePointer(
            child: ExcludeSemantics(
              child: Padding(
                padding: EdgeInsets.only(top: padding.top, bottom: padding.bottom),
                child: DefaultTextStyle(style: placeholderStyle, maxLines: 1, overflow: TextOverflow.ellipsis, child: widget.placeholder!),
              ),
            ),
          ),
        TextSelectionTheme(
          data: TextSelectionThemeData(cursorColor: cs.primary, selectionColor: cs.selection, selectionHandleColor: cs.primary),
          child: Semantics(
            hint: placeholderText,
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              style: style,
              cursorColor: cs.primary,
              autofocus: widget.autofocus,
              enabled: widget.enabled,
              obscureText: widget.obscureText,
              keyboardType: widget.keyboardType,
              textInputAction: widget.textInputAction,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              maxLines: 1,
              inputFormatters: widget.maxLength != null ? [LengthLimitingTextInputFormatter(widget.maxLength)] : null,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
                contentPadding: EdgeInsets.only(top: padding.top, bottom: padding.bottom),
                filled: false,
              ),
            ),
          ),
        ),
      ],
    );

    Widget body = Container(
      constraints: constraints,
      padding: EdgeInsets.only(left: padding.left, right: padding.right),
      alignment: Alignment.center,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (widget.leading != null) widget.leading!,
          Expanded(child: field),
          if (widget.trailing != null) widget.trailing!,
        ],
      ),
    );

    Widget result = InkDecoratedBox(
      decoration: decoration,
      focused: _focused,
      hasError: widget.hasError,
      defaultRadius: theme.radius,
      child: body,
    );

    if (!widget.enabled) {
      result = Opacity(opacity: theme.disabledOpacity, child: result);
    }
    return result;
  }
}

class ShadInputFormField extends FormField<String> {
  ShadInputFormField({
    super.key,
    TextEditingController? controller,
    String? initialValue,
    Widget? label,
    Widget? placeholder,
    Widget? leading,
    Widget? trailing,
    bool autofocus = false,
    bool obscureText = false,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    EdgeInsetsGeometry? padding,
    String? Function(String)? validator,
    Widget Function(String error)? error,
    super.forceErrorText,
    ValueChanged<String>? onChanged,
    ValueChanged<String>? onSubmitted,
  }) : super(
         initialValue: controller != null ? controller.text : (initialValue ?? ''),
         validator: validator == null ? null : (v) => validator(v ?? ''),
         builder: (state) {
           final theme = ShadTheme.of(state.context);
           final cs = theme.colorScheme;
           final errorText = state.errorText;
           final hasError = errorText != null && errorText.isNotEmpty;
           final errorStyle = Theme.of(state.context).textTheme.bodySmall!.copyWith(color: cs.destructive);

           return Column(
             crossAxisAlignment: CrossAxisAlignment.stretch,
             mainAxisSize: MainAxisSize.min,
             children: [
               if (label != null) ...[
                 DefaultTextStyle(
                   style: Theme.of(state.context).textTheme.titleSmall!.copyWith(color: hasError ? cs.destructive : cs.foreground),
                   child: label,
                 ),
                 const SizedBox(height: 8),
               ],
               ShadInput(
                 controller: controller,
                 initialValue: controller == null ? (initialValue ?? '') : null,
                 placeholder: placeholder,
                 leading: leading,
                 trailing: trailing,
                 autofocus: autofocus,
                 obscureText: obscureText,
                 keyboardType: keyboardType,
                 textInputAction: textInputAction,
                 padding: padding,
                 hasError: hasError,
                 onChanged: (v) {
                   state.didChange(v);
                   onChanged?.call(v);
                 },
                 onSubmitted: onSubmitted,
               ),
               if (hasError) ...[
                 const SizedBox(height: 8),
                 Semantics(container: true, liveRegion: true, child: error?.call(errorText) ?? Text(errorText, style: errorStyle)),
               ],
             ],
           );
         },
       );
}
