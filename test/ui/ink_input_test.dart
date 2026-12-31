import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('tapping ShadInput opens keyboard and accepts text', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    String? lastChanged;

    await tester.pumpWidget(
      ShadTheme(
        data: AppTheme.lightTheme,
        child: MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [ShadInput(controller: controller, placeholder: const Text('Type here'), onChanged: (v) => lastChanged = v)],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(ShadInput));
    await tester.pumpAndSettle();

    expect(tester.testTextInput.hasAnyClients, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    tester.testTextInput.enterText('hello ink');
    await tester.pump();

    expect(controller.text, equals('hello ink'));
    expect(lastChanged, equals('hello ink'));
  });

  testWidgets('ShadInput uses Material TextField with interactive selection and context menu', (tester) async {
    await tester.pumpWidget(
      ShadTheme(
        data: AppTheme.lightTheme,
        child: const MaterialApp(
          home: Scaffold(body: ShadInput(initialValue: 'selectable text')),
        ),
      ),
    );

    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(textField.enableInteractiveSelection, isTrue);
    expect(textField.contextMenuBuilder, isNotNull);
  });
}
