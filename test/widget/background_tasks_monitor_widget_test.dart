import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/core/widgets/status/active_tasks_banner.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_background_job_runner.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

void main() {
  testWidgets('ActiveBackgroundTasksBanner displays monitored tasks, supports cancel, and passes RTL/2.0x/a11y checks', (tester) async {
    final runner = DesktopBackgroundJobRunner();
    addTearDown(runner.dispose);

    final cancelledIds = <String>[];
    final sub = runner.cancelledTaskIds.listen(cancelledIds.add);
    addTearDown(sub.cancel);

    await runner.startForegroundTask(
      const BackgroundTaskDescriptor(
        taskId: 'folio_library_embedding',
        kind: BackgroundTaskKind.embedding,
        title: 'Computing embeddings',
        detail: '45/100 passages · E5 Small',
        progress: 45,
        maxProgress: 100,
      ),
    );
    await runner.startForegroundTask(
      const BackgroundTaskDescriptor(
        taskId: 'folio_ai_generation',
        kind: BackgroundTaskKind.aiGeneration,
        title: 'Generating AI response',
        detail: 'Drafting grounded answer...',
        indeterminate: true,
      ),
    );

    final semanticsHandle = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [backgroundJobRunnerProvider.overrideWithValue(runner)],
        child: ShadTheme(
          data: AppTheme.lightTheme,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Builder(
              builder: (context) => MaterialApp(
                theme: AppTheme.material(context, ThemeData.light()),
                home: const Scaffold(
                  body: SingleChildScrollView(child: ActiveBackgroundTasksBanner(padding: EdgeInsetsDirectional.all(16))),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('active_background_tasks_banner')), findsOneWidget);
    expect(find.text('Computing embeddings'), findsOneWidget);
    expect(find.text('Generating AI response'), findsOneWidget);
    expect(find.text('45%'), findsOneWidget);

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    await tester.tap(find.byKey(const Key('background_task_cancel_folio_ai_generation')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));

    expect(cancelledIds, ['folio_ai_generation']);
    expect(find.text('Generating AI response'), findsNothing);
    expect(find.text('Computing embeddings'), findsOneWidget);

    await runner.finishForegroundTask('folio_library_embedding');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));

    expect(find.byKey(const Key('active_background_tasks_banner')), findsNothing);
    expect(tester.takeException(), isNull);
    semanticsHandle.dispose();
  });

  testWidgets('ActiveBackgroundTasksBanner floors near-complete percentages so 2497/2500 shows 99%', (tester) async {
    final runner = DesktopBackgroundJobRunner();
    addTearDown(runner.dispose);

    await runner.startForegroundTask(
      const BackgroundTaskDescriptor(
        taskId: 'folio_library_indexing',
        kind: BackgroundTaskKind.indexing,
        title: 'Indexing local documents',
        detail: '2497/2500 · report.pdf',
        progress: 2497,
        maxProgress: 2500,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [backgroundJobRunnerProvider.overrideWithValue(runner)],
        child: ShadTheme(
          data: AppTheme.lightTheme,
          child: Builder(
            builder: (context) => MaterialApp(
              theme: AppTheme.material(context, ThemeData.light()),
              home: const Scaffold(body: ActiveBackgroundTasksBanner()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('99%'), findsOneWidget);
    expect(find.text('100%'), findsNothing);

    await runner.updateForegroundTask(
      const BackgroundTaskDescriptor(
        taskId: 'folio_library_indexing',
        kind: BackgroundTaskKind.indexing,
        title: 'Indexing local documents',
        detail: '2500/2500',
        progress: 2500,
        maxProgress: 2500,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('100%'), findsOneWidget);
  });
}
