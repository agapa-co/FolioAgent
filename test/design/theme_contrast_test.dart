import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/theme.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  final themes = [
    (name: 'light', scheme: AppTheme.lightTheme.colorScheme, brightness: Brightness.light),
    (name: 'dark', scheme: AppTheme.darkTheme.colorScheme, brightness: Brightness.dark),
  ];

  group('accent presets reach WCAG AA', () {
    for (final preset in AppAccentColor.values) {
      test('${preset.id} passes 4.5:1 contrast across light and dark surfaces', () {
        final failures = <String>[];
        void check(String what, Color fg, Color bg) {
          final ratio = _contrast(fg, bg);
          if (ratio < 4.5) failures.add('$what: ${ratio.toStringAsFixed(2)} < 4.5');
        }

        for (final (label, theme) in [('light', AppTheme.lightThemeFor(preset)), ('dark', AppTheme.darkThemeFor(preset))]) {
          final c = theme.colorScheme;
          expect(c.ring, c.primary);
          expect(c.selection, c.primary.withValues(alpha: 0.2));
          check('${preset.id} ($label) primaryForeground on primary', c.primaryForeground, c.primary);
          final surfaces = {'ground': c.ground, 'background': c.background, 'card': c.card, 'popover': c.popover, 'secondary': c.secondary};
          for (final MapEntry(key: name, value: bg) in surfaces.entries) {
            check('${preset.id} ($label) primary on $name', c.primary, bg);
          }
        }
        expect(failures, isEmpty, reason: failures.join('\n'));
      });
    }
  });

  for (final t in themes) {
    group('${t.name} palette invariants', () {
      test('aliases: muted = secondary, ring = primary, selection = primary at 20%', () {
        final c = t.scheme;
        expect(c.muted, c.secondary);
        expect(c.ring, c.primary);
        expect(c.selection, c.primary.withValues(alpha: 0.2));
      });
    });

    test('${t.name} pairs reach WCAG targets', () {
      final c = t.scheme;
      final failures = <String>[];
      void pair(String what, Color fg, Color bg, double min) {
        final ratio = _contrast(fg, bg);
        if (ratio < min) failures.add('$what: ${ratio.toStringAsFixed(2)} < $min');
      }

      final ladder = {'ground': c.ground, 'background': c.background, 'card': c.card, 'popover': c.popover};
      for (final MapEntry(key: surface, value: bg) in {...ladder, 'secondary': c.secondary}.entries) {
        pair('foreground on $surface', c.foreground, bg, 4.5);
        pair('mutedForeground on $surface', c.mutedForeground, bg, 4.5);
      }
      for (final MapEntry(key: surface, value: bg) in ladder.entries) {
        pair('destructive on $surface', c.destructive, bg, 4.5);
        pair('success on $surface', c.success, bg, 4.5);
        pair('warning on $surface', c.warning, bg, 4.5);
        pair('outline on $surface', c.outline, bg, 3.0);
      }
      pair('primaryForeground on primary', c.primaryForeground, c.primary, 4.5);
      pair('destructiveForeground on destructive', c.destructiveForeground, c.destructive, 4.5);
      pair('onSemantic on success', c.onSemantic, c.success, 4.5);
      pair('onSemantic on warning', c.onSemantic, c.warning, 4.5);
      for (final (i, tone) in AppColors.avatarTones.indexed) {
        final (bg, fg) = t.brightness == Brightness.light ? (tone.lightBg, tone.lightFg) : (tone.darkBg, tone.darkFg);
        pair('avatar tone $i fg on its bg', fg, bg, 4.5);
      }

      expect(failures, isEmpty, reason: failures.join('\n'));
    });
  }
}
