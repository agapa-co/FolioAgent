import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/ui/ink_kit.dart';

// AppTheme.material overrides that the token preview cannot show: theme fields
// Material 3 ignores or that replace a framework default outright.
void main() {
  Future<void> pumpBody(WidgetTester tester, Widget body, {Size size = const Size(412, 915)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadApp(
        theme: AppTheme.lightTheme,
        materialThemeBuilder: AppTheme.material,
        home: Scaffold(body: body),
      ),
    );
  }

  testWidgets('popup menu items use bodyLarge (M3 reads labelTextStyle, not textStyle)', (tester) async {
    await pumpBody(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showMenu<int>(
            context: context,
            position: RelativeRect.fill,
            items: const [PopupMenuItem(value: 1, child: Text('Reply'))],
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final style = tester
        .widget<RichText>(find.descendant(of: find.byType(PopupMenuItem<int>), matching: find.byType(RichText)))
        .text
        .style!;
    expect(style.fontSize, AppTheme.textTheme.bodyLarge!.fontSize);
    expect(style.fontWeight, AppTheme.textTheme.bodyLarge!.fontWeight);
    expect(style.fontFamily, AppFonts.text);
  });

  Future<double> dialogWidth(WidgetTester tester, double childWidth, Size size) async {
    await pumpBody(
      tester,
      Dialog(child: SizedBox(width: childWidth, height: 40)),
      size: size,
    );
    return tester.getSize(find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first).width;
  }

  // DESIGN's 420 belongs to AppDialog/ConfirmDialog, which set it themselves; a
  // theme cap would also clip DetailPopup (460) and the SDK pickers.
  testWidgets('the dialog theme keeps Material\'s 280 minimum and caps nothing', (tester) async {
    expect(await dialogWidth(tester, 10, const Size(412, 915)), 280);
    expect(await dialogWidth(tester, AppLayout.popupWidth, const Size(1280, 800)), AppLayout.popupWidth);
  });

  testWidgets('a landscape date picker keeps its own 496 width', (tester) async {
    final now = DateTime(2026, 11, 17);
    await pumpBody(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDatePicker(context: context, initialDate: now, firstDate: now, lastDate: DateTime(2036)),
          child: const Text('open'),
        ),
      ),
      size: const Size(1280, 800),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first).width, 496);
  });
}
