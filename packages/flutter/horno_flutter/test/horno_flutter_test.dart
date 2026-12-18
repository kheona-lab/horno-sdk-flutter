import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horno_flutter/horno_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Requests the stand-in for Horno received, as (path, headers, body).
final sent = <(String, Map<String, String>, Map<String, Object?>)>[];

final client = MockClient((r) async {
  final body = jsonDecode(r.body) as Map<String, Object?>;
  sent.add((r.url.path, r.headers, body));
  final events = body['events'];
  return http.Response(
    jsonEncode(
      events is List ? {'accepted': events.length} : {'recordId': 'r1'},
    ),
    200,
  );
});

Future<Horno> start() => HornoFlutter.start(
  key: 'collect-key',
  url: 'https://h.test',
  flushInterval: Duration.zero,
  httpClient: client,
);

List<Map<String, Object?>> events() => [
  for (final s in sent)
    if (s.$1 == '/api/v1/events')
      for (final e in s.$3['events']! as List) e as Map<String, Object?>,
];

void main() {
  setUp(() {
    sent.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('keeps the device id and what waits in the app preferences', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final h = await start();
      h.track('Opened');
      await h.shutdown();
      final stored = await SharedPreferencesAsync().getKeys();
      expect(stored, hasLength(3));
      final again = await start();
      expect(again.deviceId, h.deviceId);
      expect(events().single['deviceId'], h.deviceId);
      expect(
        sent.single.$2['user-agent'],
        'horno-sdk-flutter/$hornoSdkVersion (flutter; android)',
      );
    });
  });

  testWidgets('sends what waits when the app goes to the background', (
    tester,
  ) async {
    late Horno h;
    await tester.runAsync(() async {
      h = await start();
      h.track('Before leaving');
    });
    expect(sent, isEmpty);
    await tester.runAsync(() async {
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    expect(events().single['name'], 'Before leaving');
    await tester.runAsync(() async {
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await h.shutdown();
    });
  });

  testWidgets('records a screen each time a named page comes to the front', (
    tester,
  ) async {
    late Horno h;
    await tester.runAsync(() async => h = await start());
    final key = GlobalKey<NavigatorState>();
    Route<void> page(RouteSettings s) => PageRouteBuilder<void>(
      settings: s,
      pageBuilder: (_, _, _) => const SizedBox(),
    );
    await tester.pumpWidget(
      WidgetsApp(
        navigatorKey: key,
        color: const Color(0xFF000000),
        onGenerateRoute: page,
        navigatorObservers: [HornoNavigatorObserver(h)],
      ),
    );
    unawaited(key.currentState!.pushNamed('/settings'));
    await tester.pumpAndSettle();
    unawaited(
      key.currentState!.push(
        PageRouteBuilder<void>(pageBuilder: (_, _, _) => const SizedBox()),
      ),
    ); // no name: left out
    await tester.pumpAndSettle();
    key.currentState!.pop();
    await tester.pumpAndSettle();
    key.currentState!.pop();
    await tester.pumpAndSettle();
    unawaited(key.currentState!.pushReplacementNamed('/home'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async => h.flush());
    expect(
      [for (final e in events()) (e['properties']! as Map)['screen']],
      ['/', '/settings', '/settings', '/', '/home'],
    );
  });

  testWidgets('nameOf names routes, or leaves them out', (tester) async {
    late Horno h;
    await tester.runAsync(() async => h = await start());
    final o = HornoNavigatorObserver(
      h,
      nameOf: (r) => r.settings.name == '/secret' ? null : 'Named',
    );
    Route<void> r(String n) => PageRouteBuilder<void>(
      settings: RouteSettings(name: n),
      pageBuilder: (_, _, _) => const SizedBox(),
    );
    o.didPush(r('/a'), null);
    o.didPush(r('/secret'), null);
    o.didPush(
      RawDialogRoute<void>(pageBuilder: (_, _, _) => const SizedBox()),
      null,
    );
    await tester.runAsync(() async => h.flush());
    expect(events().map((e) => (e['properties']! as Map)['screen']), ['Named']);
  });
}
