import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';

class NotFoundScreen extends StatelessWidget {
  const NotFoundScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: colors.ground,
      appBar: AppBar(title: const Text('Page not found')),
      body: EmptyState(
        icon: Icons.explore_off_rounded,
        title: 'Page not found',
        subtitle: 'The requested route does not exist.',
        action: ShadButton.secondary(onPressed: () => context.go('/'), child: const Text('Go home')),
      ),
    );
  }
}
