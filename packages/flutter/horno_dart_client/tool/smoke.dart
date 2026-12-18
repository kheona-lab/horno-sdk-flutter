// A live check against a running Horno, never run by CI (no network in tests,
// kheona K4.6). Needs, in the environment: HORNO_URL, HORNO_COLLECT_KEY (a
// "Collect only" key) and HORNO_SERVER_KEY (a key that can write), of a
// workspace with a People table. Writes a test customer,
// smoke-<time>@example.com, with its events and lists.
//
//   HORNO_URL=http://127.0.0.1:4310 HORNO_COLLECT_KEY=… HORNO_SERVER_KEY=… dart run tool/smoke.dart
import 'dart:io';

import 'package:horno_dart_client/horno_dart_client.dart';

Future<void> main() async {
  final env = Platform.environment;
  final url = env['HORNO_URL'], collect = env['HORNO_COLLECT_KEY'];
  final server = env['HORNO_SERVER_KEY'];
  if (url == null || collect == null || server == null) {
    stderr.writeln(
      'Set HORNO_URL, HORNO_COLLECT_KEY and HORNO_SERVER_KEY '
      '(see the comment at the top of this file).',
    );
    exit(2);
  }
  final errors = <String>[];
  var failed = false;
  void ok(String what, bool cond) {
    stdout.writeln('${cond ? 'PASS' : 'FAIL'}  $what');
    if (!cond) failed = true;
  }

  final stamp = DateTime.now().millisecondsSinceEpoch;
  final email = 'smoke-$stamp@example.com';

  // As an app: an anonymous device first, then the person signs in.
  final app = await Horno.start(
    key: collect,
    url: url,
    store: MemoryStore(),
    device: true,
    flushInterval: Duration.zero,
    onError: (e) => errors.add(e.message),
    clientDetail: 'smoke',
  );
  app.screen('Welcome');
  app.track('Smoke test started', properties: {'step': 1});
  app.identify(email: email, userId: 'smoke-$stamp', name: 'Smoke Test');
  app.track('Smoke test signed in');
  ok(
    'device events and identification sent with the collect-only key',
    (await app.flush()).sent == 4,
  );
  try {
    await app.lists.subscribe(['Smoke'], email: email);
    ok('the collect-only key cannot change lists', false);
  } on HornoException catch (e) {
    ok('the collect-only key cannot change lists', e.status == 401);
  }

  // As a server.
  final api = await Horno.start(
    key: server,
    url: url,
    flushInterval: Duration.zero,
    onError: (e) => errors.add(e.message),
  );
  final joined = await api.lists.subscribe([
    'Smoke newsletter',
    'Smoke beta',
  ], email: email);
  ok('joined two lists', joined.joined.length == 2);
  ok(
    'the same customer as the app identified',
    (await api.lists.of(email: email)).recordId == joined.recordId,
  );
  ok(
    'left one',
    (await api.lists.unsubscribe(['Smoke beta'], email: email)).left.join() ==
        'Smoke beta',
  );
  ok(
    'counted',
    (await api.lists.all()).any(
      (l) => l.name == 'Smoke newsletter' && l.customers >= 1,
    ),
  );
  ok(
    'message recorded',
    (await api.messages.record(
      direction: MessageDirection.outgoing,
      channel: 'email',
      subject: 'Smoke',
      body: 'Sent by the smoke test',
      email: email,
    )).isNotEmpty,
  );
  api.track('Smoke test ended', email: email);
  ok('server event sent', (await api.shutdown()).sent == 1);
  await app.shutdown();
  ok('no error reported', errors.isEmpty);
  if (errors.isNotEmpty) stdout.writeln(errors.join('\n'));
  exit(failed ? 1 : 0);
}
