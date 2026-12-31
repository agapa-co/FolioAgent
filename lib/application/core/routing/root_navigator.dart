import 'package:flutter/widgets.dart';

/// The router's own `Navigator`.
///
/// Not an escape hatch for the widgets built *above* it. `CallOverlay` and
/// `AppLockWrapper` live inside `ShadApp.router`'s `builder`, whose `child` is
/// the router — so they paint over this `Navigator`, and anything they push onto
/// it (`showDialog`, `showModalBottomSheet`) renders *underneath* them, invisible
/// until the call or the lock screen goes away. Those layers draw their own
/// modals as plain widgets in their own `Stack` instead.
final rootNavigatorKey = GlobalKey<NavigatorState>();
