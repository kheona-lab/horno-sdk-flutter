import 'package:flutter/widgets.dart';
import 'package:horno_dart_client/horno_dart_client.dart';

/// Records a "Viewed a screen" event each time a named page comes to the
/// front. Add it to `MaterialApp.navigatorObservers` (or `WidgetsApp`'s).
///
/// A route is named by its `RouteSettings.name`; [nameOf] can name the others,
/// or return null to leave a route out. Dialogs and sheets are left out.
class HornoNavigatorObserver extends NavigatorObserver {
  HornoNavigatorObserver(this.horno, {this.nameOf});

  final Horno horno;
  final String? Function(Route<dynamic> route)? nameOf;

  void _shown(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    final name = nameOf != null ? nameOf!(route) : route.settings.name;
    if (name != null && name.trim().isNotEmpty) horno.screen(name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _shown(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _shown(newRoute);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _shown(previousRoute);
}
