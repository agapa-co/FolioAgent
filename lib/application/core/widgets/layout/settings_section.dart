import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/ui/ink_kit.dart';

class _SettingsSegmentRadius extends InheritedWidget {
  const _SettingsSegmentRadius({required this.borderRadius, required super.child});

  final BorderRadius borderRadius;

  static BorderRadius? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SettingsSegmentRadius>()?.borderRadius;

  @override
  bool updateShouldNotify(_SettingsSegmentRadius oldWidget) => borderRadius != oldWidget.borderRadius;
}

/// Section header matching [SettingsSection]'s typography and spacing,
/// usable inside lazy sliver lists.
class SettingsSectionHeader extends StatelessWidget {
  const SettingsSectionHeader({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 32, end: 32, bottom: 8),
      child: Semantics(
        header: true,
        child: Text(text, style: textTheme.titleSmall!.copyWith(color: colorScheme.mutedForeground)),
      ),
    );
  }
}

/// Single lazily-built segment inside a virtualized [SettingsSection]-styled
/// list (`SliverList.builder` / `ListView.builder`).
///
/// Applies `AppRadii.xl` top/bottom outer corners, `AppRadii.xs` inner seams,
/// a 2dp gap below non-final items, and propagates the segment corner radius
/// to descendant [SettingsTile] focus rings.
class SettingsSegment extends StatelessWidget {
  const SettingsSegment({super.key, required this.index, required this.itemCount, required this.child});

  final int index;
  final int itemCount;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final radius = BorderRadius.vertical(
      top: Radius.circular(index == 0 ? AppRadii.xl : AppRadii.xs),
      bottom: Radius.circular(index == itemCount - 1 ? AppRadii.xl : AppRadii.xs),
    );
    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: index < itemCount - 1 ? 2 : 0),
      child: Material(
        color: colorScheme.card,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: _SettingsSegmentRadius(borderRadius: radius, child: child),
      ),
    );
  }
}

/// Android-16-style segmented group of `card` rows separated by 2dp gaps, with
/// an optional header above it.
///
/// The first segment gets `AppRadii.xl` top corners, the last gets `AppRadii.xl`
/// bottom corners, and inner seams use `AppRadii.xs`. A single-row group is
/// `AppRadii.xl` all round. No hairline dividers.
class SettingsSection extends StatelessWidget {
  const SettingsSection({super.key, this.header, required this.children});

  final String? header;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (header != null) SettingsSectionHeader(text: header!),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          child: Column(
            children: [for (var i = 0; i < children.length; i++) SettingsSegment(index: i, itemCount: children.length, child: children[i])],
          ),
        ),
      ],
    );
  }
}

/// A tappable row inside a [SettingsSection]: plain 24dp glyph, title,
/// optional subtitle and trailing widget. [destructive] tints the glyph and
/// title with `destructive` and suppresses the trailing chevron.
///
/// Supports keyboard focus traversal with a 2dp `colors.ring` outline matching
/// the parent segment's corner radii and automatic Material RTL mirroring on
/// [Icons.chevron_right_rounded].
class SettingsTile extends StatefulWidget {
  const SettingsTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.destructive = false,
    this.showChevron = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;
  final bool showChevron;

  @override
  State<SettingsTile> createState() => _SettingsTileState();
}

class _SettingsTileState extends State<SettingsTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final contentColor = widget.destructive ? colorScheme.destructive : colorScheme.foreground;
    final segmentRadius = _SettingsSegmentRadius.of(context) ?? BorderRadius.circular(AppRadii.md);

    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _focused
          ? BoxDecoration(
              borderRadius: segmentRadius,
              border: Border.all(color: colorScheme.ring, width: 2),
            )
          : const BoxDecoration(),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: segmentRadius,
        onFocusChange: (focused) {
          if (mounted) setState(() => _focused = focused);
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: widget.subtitle != null ? 72 : 56),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(widget.icon, color: contentColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: textTheme.bodyLarge!.copyWith(color: contentColor),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (widget.subtitle != null)
                        Text(
                          widget.subtitle!,
                          style: textTheme.bodyMedium!.copyWith(color: colorScheme.mutedForeground),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (widget.trailing != null) ...[
                  const SizedBox(width: 12),
                  Flexible(
                    flex: 0,
                    child: DefaultTextStyle.merge(
                      style: textTheme.bodyMedium!.copyWith(color: colorScheme.mutedForeground),
                      child: widget.trailing!,
                    ),
                  ),
                ] else if (widget.onTap != null && widget.showChevron && !widget.destructive) ...[
                  const SizedBox(width: 12),
                  // Material `chevron_right_rounded` already sets `matchTextDirection: true`,
                  // so Flutter mirrors it cleanly to `<` in RTL locales without double-flipping.
                  Icon(Icons.chevron_right_rounded, size: AppIconSize.control, color: colorScheme.mutedForeground),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
