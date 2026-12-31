import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('debug /design-system route renders Design System Showcase and switches tabs', (tester) async {
    final router = createAppRouter(initialLocation: '/design-system');
    addTearDown(router.dispose);

    await tester.pumpWidget(ProviderScope(child: App(routerConfig: router)));
    await tester.pumpAndSettle();

    expect(find.text('Ink Design System'), findsOneWidget);
    expect(find.text('Color roles'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Buttons'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.widgets_rounded));
    // Patterns tab mounts pulsing AppSkeleton rows, so pump a bounded duration
    // rather than pumpAndSettle().
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Feedback & Overlays'), findsOneWidget);
  });
}
