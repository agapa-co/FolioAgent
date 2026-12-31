import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Ink Design System token discipline, enforced across every file in
// `lib/application/` and `lib/main.dart`. `// ink:allow <reason>` exempts one
// line; `// ink:allow-file <reason>` in the first 5 lines exempts a whole file.
//
// Note: line-based regex misses arguments split across lines; move to custom_lint if needed.

final _rules = <String, RegExp>{
  'material-colors': RegExp(r'\bColors\.(?!transparent\b)\w+'),
  'color-literal': RegExp(r'\bColor\((?:0x|from(?:ARGB|RGBO))'),
  'font-size': RegExp(r'fontSize:\s*\d'),
  'off-scale-weight': RegExp(r'FontWeight\.(?!(w400|w500|w600|normal)\b)\w+'),
  'radius-literal': RegExp(r'Radius(Directional)?\.circular\(\s*\d'),
  'duration-literal': RegExp(r'Duration\(milliseconds:'),
  'physical-insets': RegExp(r'EdgeInsets\.fromLTRB\(|EdgeInsets\.only\([^)]*\b(left|right):|Alignment\.(center|top|bottom)(Left|Right)\b'),
  'off-scale-spacing': RegExp(r'SizedBox\([^)]*\b(width|height):\s*(6|10|14)\b|EdgeInsets(Directional)?\.\w+\([^)]*\b(6|10|14)\b'),
  'icon-size-literal': RegExp(r'(\bIcon\(.*\bsize|iconSize):\s*\d'),
  'icon-family': RegExp(r'\bIcons\.(?!\w+_rounded\b)\w+'),
  'legacy-token': RegExp(
    r'AppColors\.(success|warning|error|info|lightBackground|darkBackground)\b|avatarGradients|gradientFor|ChatTileDivider',
  ),
  'raw-widget': RegExp(r'\b(AlertDialog|SnackBar|ListTile)\(|toastification\.show\('),
  'material-scheme': RegExp(r'\bTheme\.of\(\w+\)\.colorScheme'),
  // Prevent shadcn's built-in type scale (h1 is 36/w800), outside our 11 Ink typography slots.
  'shad-text': RegExp(r'\.textTheme\.(h1Large|h1|h2|h3|h4|p|blockquote|table|list|lead|large|small|muted)\b'),
};

final _allowDirective = RegExp(r'//\s*ink:allow(?:-file)?\b(.*)');

void main() {
  final files = [
    ...Directory('lib/application').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')),
    File('lib/main.dart'),
  ]..sort((a, b) => a.path.compareTo(b.path));

  final violations = <String>[];
  final bareAllows = <String>[];

  for (final file in files) {
    final path = file.path.replaceAll(r'\', '/');
    final lines = file.readAsLinesSync();
    var fileExempt = false;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final allowMatch = _allowDirective.firstMatch(line);
      if (allowMatch != null) {
        if (allowMatch[1]!.trim().isEmpty) {
          bareAllows.add('$path:${i + 1}');
        }
        if (i < 5 && line.contains('// ink:allow-file')) {
          fileExempt = true;
        }
      }
      if (fileExempt) continue;
      if (line.trimLeft().startsWith('//') || line.contains('// ink:allow')) continue;
      for (final rule in _rules.entries) {
        if (rule.value.hasMatch(line)) violations.add('$path:${i + 1} ${rule.key}');
      }
    }
  }

  test('no token violation in lib/application or lib/main.dart', () {
    expect(violations, isEmpty, reason: 'Ink token rule violations:\n${violations.join('\n')}');
  });

  test('every ink:allow annotation carries a reason', () {
    expect(bareAllows, isEmpty, reason: 'Add a reason after // ink:allow or // ink:allow-file:\n${bareAllows.join('\n')}');
  });
}
