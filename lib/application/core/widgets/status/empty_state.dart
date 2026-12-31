import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Centered empty-state placeholder:
/// 88dp rounded emblem in `secondary` with a 40dp glyph in `mutedForeground`,
/// `titleMedium` title, optional `bodyMedium` subtitle and optional tonal action.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action});

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final insideScrollable = Scrollable.maybeOf(context) != null;
    final content = Padding(
      padding: const EdgeInsetsDirectional.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(color: colorScheme.secondary, borderRadius: BorderRadius.circular(AppRadii.xxl)),
            child: Icon(icon, size: AppIconSize.emblem, color: colorScheme.mutedForeground),
          ),
          const SizedBox(height: 20),
          Text(title, textAlign: TextAlign.center, style: textTheme.titleMedium),
          if (subtitle != null) ...[
            const SizedBox(height: 8),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium!.copyWith(color: colorScheme.mutedForeground),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 20), action!],
        ],
      ),
    );

    if (insideScrollable) {
      return Center(child: content);
    }
    return Center(child: SingleChildScrollView(child: content));
  }
}
