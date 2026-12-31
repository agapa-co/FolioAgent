import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/widgets/components/horizontal_pill_strip.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Inline pill-chip picker for [AppAccentColor] inside a `SettingsSection`
/// using the Ink accent presets.
///
/// Pairs each live color swatch with its label and an explicit active checkmark
/// so selection never relies on hue alone.
class AccentColorSelector extends StatelessWidget {
  const AccentColorSelector({super.key, required this.selected, required this.onSelected});

  final AppAccentColor selected;
  final ValueChanged<AppAccentColor> onSelected;

  @override
  Widget build(BuildContext context) {
    final shad = ShadTheme.of(context);
    final colors = shad.colorScheme;
    final brightness = shad.brightness;
    final textTheme = Theme.of(context).textTheme;

    return HorizontalPillStrip(
      padding: EdgeInsetsDirectional.zero,
      spacing: 8,
      children: [
        for (final preset in AppAccentColor.values)
          _AccentChip(
            key: Key('accent_preset_${preset.id}'),
            preset: preset,
            selected: preset == selected,
            brightness: brightness,
            colors: colors,
            textTheme: textTheme,
            onTap: () {
              HapticFeedback.selectionClick();
              onSelected(preset);
            },
          ),
      ],
    );
  }
}

class _AccentChip extends StatelessWidget {
  const _AccentChip({
    super.key,
    required this.preset,
    required this.selected,
    required this.brightness,
    required this.colors,
    required this.textTheme,
    required this.onTap,
  });

  final AppAccentColor preset;
  final bool selected;
  final Brightness brightness;
  final ShadColorScheme colors;
  final TextTheme textTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final swatchBg = preset.primaryFor(brightness);
    final swatchFg = preset.foregroundFor(brightness);
    final bg = selected ? swatchBg : colors.secondary;
    final fg = selected ? swatchFg : colors.foreground;

    return Semantics(
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: '${preset.label} accent color${selected ? ', selected' : ''}',
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: AppIconSize.inline,
                    height: AppIconSize.inline,
                    decoration: BoxDecoration(
                      color: selected ? swatchFg : swatchBg,
                      shape: BoxShape.circle,
                      border: Border.all(color: selected ? swatchFg : colors.border),
                    ),
                    child: selected ? Icon(Icons.check_rounded, size: AppIconSize.inline - 2, color: swatchBg) : null,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    preset.label,
                    style: textTheme.labelLarge!.copyWith(color: fg, leadingDistribution: TextLeadingDistribution.even),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
