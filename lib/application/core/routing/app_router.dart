import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/routing/app_route_transitions.dart';
import 'package:folio_agent/application/core/routing/root_navigator.dart';
import 'package:folio_agent/application/core/widgets/layout/app_shell.dart';
import 'package:folio_agent/application/pages/ai_assistant/ai_assistant_screen.dart';
import 'package:folio_agent/application/pages/design_system/design_system_screen.dart';
import 'package:folio_agent/application/pages/graph/knowledge_graph_screen.dart';
import 'package:folio_agent/application/pages/library/activity_timeline_screen.dart';
import 'package:folio_agent/application/pages/library/duplicates_screen.dart';
import 'package:folio_agent/application/pages/library/library_screen.dart';
import 'package:folio_agent/application/pages/not_found/not_found_screen.dart';
import 'package:folio_agent/application/pages/search/search_screen.dart';
import 'package:folio_agent/application/pages/settings/debug_logs_screen.dart';
import 'package:folio_agent/application/pages/settings/settings_screen.dart';
import 'package:folio_agent/application/pages/study/study_deck_screen.dart';
import 'package:folio_agent/application/pages/viewer/viewer_workspace_screen.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/library/documents_providers.dart';
import 'package:go_router/go_router.dart';

GoRoute _route(
  String path, {
  required Widget Function(BuildContext context, GoRouterState state) builder,
  AppRouteTransition transition = AppRouteTransition.drillIn,
  GoRouterRedirect? redirect,
  GlobalKey<NavigatorState>? parentNavigatorKey,
  List<RouteBase> routes = const [],
}) {
  return GoRoute(
    path: path,
    parentNavigatorKey: parentNavigatorKey,
    redirect: redirect,
    routes: routes,
    pageBuilder: (context, state) => buildTransitionPage(state: state, transition: transition, child: builder(context, state)),
  );
}

/// Returns whether `/debug-logs` may be accessed in the current build & settings state.
bool isDiagnosticLogsRouteAllowed(BuildContext context, {bool? isDebugModeOverride}) {
  if (isDebugModeOverride ?? kDebugMode) return true;
  try {
    return ProviderScope.containerOf(context, listen: false).read(diagnosticLogsEnabledProvider);
  } catch (_) {
    return false;
  }
}

/// Builds a [GoRouter] wired with FolioAgent's streamlined 4-branch adaptive shell
/// (`Search`, `Library`, `Assistant`, `Settings`) plus smooth redirects for legacy routes.
GoRouter createAppRouter({String initialLocation = '/search', GlobalKey<NavigatorState>? navigatorKey, bool? isDebugModeOverride}) {
  final rootKey = navigatorKey ?? GlobalKey<NavigatorState>();
  return GoRouter(
    navigatorKey: rootKey,
    initialLocation: initialLocation,
    errorBuilder: (context, state) => const NotFoundScreen(),
    routes: [
      GoRoute(path: '/', redirect: (_, _) => '/search'),
      // Legacy route redirects to keep deep links and older navigation callers working seamlessly.
      GoRoute(path: '/home', redirect: (_, _) => '/search'),
      GoRoute(path: '/documents', redirect: (_, _) => '/library?tab=files'),
      GoRoute(path: '/folders', redirect: (_, _) => '/library?tab=folders'),
      GoRoute(path: '/indexing', redirect: (_, _) => '/library?tab=files'),
      GoRoute(path: '/models', redirect: (_, _) => '/settings/models'),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) => AppShell(navigationShell: navigationShell, currentPath: state.uri.path),
        branches: [
          StatefulShellBranch(
            routes: [_route('/search', transition: AppRouteTransition.none, builder: (_, _) => const SearchScreen())],
          ),
          StatefulShellBranch(
            routes: [
              _route(
                '/library',
                transition: AppRouteTransition.none,
                builder: (_, state) {
                  final tabParam = state.uri.queryParameters['tab'];
                  final initialTab = switch (tabParam) {
                    'folders' => LibraryTab.folders,
                    'files' => LibraryTab.files,
                    _ => null,
                  };
                  return LibraryScreen(initialTab: initialTab);
                },
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [_route('/assistant', transition: AppRouteTransition.none, builder: (_, _) => const AiAssistantScreen())],
          ),
          StatefulShellBranch(
            routes: [
              _route(
                '/settings',
                transition: AppRouteTransition.none,
                builder: (_, _) => const SettingsScreen(),
                routes: [
                  for (final category in SettingsCategory.values)
                    _route(
                      category.slug,
                      transition: AppRouteTransition.drillIn,
                      builder: (_, _) => SettingsSectionScreen(category: category),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
      _route(
        '/library/duplicates',
        parentNavigatorKey: rootKey,
        transition: AppRouteTransition.drillIn,
        builder: (_, _) => const DuplicatesScreen(),
      ),
      _route(
        '/library/activity',
        parentNavigatorKey: rootKey,
        transition: AppRouteTransition.drillIn,
        builder: (_, _) => const ActivityTimelineScreen(),
      ),
      _route(
        '/graph',
        parentNavigatorKey: rootKey,
        transition: AppRouteTransition.drillIn,
        builder: (_, _) => const KnowledgeGraphScreen(),
      ),
      _route('/study', parentNavigatorKey: rootKey, transition: AppRouteTransition.drillIn, builder: (_, _) => const StudyDeckScreen()),
      _route(
        '/viewer/:documentId',
        parentNavigatorKey: rootKey,
        transition: AppRouteTransition.drillIn,
        builder: (_, state) {
          final documentId = Uri.decodeComponent(state.pathParameters['documentId'] ?? '');
          final extraTarget = state.extra is DocumentNavigationTarget ? state.extra! as DocumentNavigationTarget : null;
          final query = state.uri.queryParameters;
          final target =
              extraTarget ??
              (query.isNotEmpty
                  ? DocumentNavigationTarget(
                      documentId: documentId,
                      highlightQuery: query['q'],
                      pageNumber: int.tryParse(query['page'] ?? ''),
                      paragraphId: query['paragraph'],
                      startOffset: int.tryParse(query['offset'] ?? ''),
                      endOffset: int.tryParse(query['endOffset'] ?? ''),
                      lineNumber: int.tryParse(query['line'] ?? ''),
                      rowIndex: int.tryParse(query['row'] ?? ''),
                      columnIndex: int.tryParse(query['col'] ?? ''),
                      sheetIndex: int.tryParse(query['sheet'] ?? ''),
                      sheetName: query['sheetName'],
                      slideNumber: int.tryParse(query['slide'] ?? ''),
                      chapterIndex: int.tryParse(query['chapter'] ?? ''),
                      audioStartMs: int.tryParse(query['t'] ?? ''),
                    )
                  : null);
          return ViewerWorkspaceScreen(documentId: documentId, initialTarget: target);
        },
      ),
      _route(
        '/debug-logs',
        parentNavigatorKey: rootKey,
        transition: AppRouteTransition.fade,
        redirect: (context, _) => isDiagnosticLogsRouteAllowed(context, isDebugModeOverride: isDebugModeOverride) ? null : '/search',
        builder: (_, _) => const DebugLogsScreen(),
      ),
      if (kDebugMode) ...[
        _route(
          '/design-system',
          parentNavigatorKey: rootKey,
          transition: AppRouteTransition.fade,
          builder: (_, _) => const DesignSystemScreen(),
        ),
      ],
    ],
  );
}

final appRouter = createAppRouter(navigatorKey: rootNavigatorKey);
