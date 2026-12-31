import 'dart:math' as math;

import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Centers page content and caps its width on wide windows. Phone layouts are
/// unaffected (the cap exceeds phone widths). Wrap a `Scaffold.body` — app
/// bars stay full width.
class CenteredPageBody extends StatelessWidget {
  const CenteredPageBody({super.key, required this.child, this.maxWidth = AppLayout.pageContentMaxWidth});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// Full-width scrollable list whose content column is centered and width-capped
/// at [maxWidth] while keeping scroll hit targets full-width.
///
/// Because the [ListView] itself spans 100% of the viewport width, desktop
/// users can wheel- or trackpad-scroll from the blank side margins and the
/// scrollbar rests cleanly at the window edge.
class CenteredListView extends StatelessWidget {
  const CenteredListView({
    super.key,
    required this.children,
    this.maxWidth = AppLayout.pageContentMaxWidth,
    this.padding = EdgeInsetsDirectional.zero,
    this.controller,
    this.physics,
    this.listKey,
  });

  final List<Widget> children;
  final double maxWidth;
  final EdgeInsetsGeometry padding;
  final ScrollController? controller;
  final ScrollPhysics? physics;
  final Key? listKey;

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final resolved = padding.resolve(direction);

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = math.min(constraints.maxWidth, maxWidth);
        final extraSide = math.max(0.0, (constraints.maxWidth - contentWidth) / 2);
        return ListView(
          key: listKey,
          controller: controller,
          physics: physics,
          padding: EdgeInsetsDirectional.fromSTEB(resolved.left + extraSide, resolved.top, resolved.right + extraSide, resolved.bottom),
          children: children,
        );
      },
    );
  }
}
