import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// One request the fake Horno received.
class Sent {
  Sent(this.method, this.path, this.headers, this.body);
  final String method;
  final String path;
  final Map<String, String> headers;
  final Object? body;
}

/// A stand-in for Horno's API: records each request and answers from
/// [answer], or as Horno would by default.
class FakeHorno {
  final sent = <Sent>[];

  /// Overrides the answer to a path; null keeps the default one.
  http.Response? Function(Sent s)? answer;

  /// When set, every request fails as if Horno could not be reached.
  bool down = false;

  late final client = MockClient((r) async {
    if (down) throw http.ClientException('down');
    final s = Sent(
      r.method,
      r.url.path,
      r.headers,
      r.body.isEmpty ? null : jsonDecode(r.body),
    );
    sent.add(s);
    return answer?.call(s) ?? _default(s);
  });

  Iterable<Sent> to(String path) => sent.where((s) => s.path == path);

  static http.Response json(Object? body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  http.Response _default(Sent s) => switch (s.path) {
    '/api/v1/events' => json({
      'accepted': ((s.body as Map)['events'] as List).length,
    }),
    '/api/v1/identify' => json({'recordId': 'r1'}),
    '/api/v1/lists/subscribe' => json({
      'recordId': 'r1',
      'lists': ['News'],
      'joined': ['News'],
    }),
    '/api/v1/lists/unsubscribe' => json({
      'recordId': 'r1',
      'lists': <String>[],
      'left': ['News'],
    }),
    '/api/v1/lists/of' => json({'recordId': null, 'lists': <String>[]}),
    '/api/v1/lists' => json({
      'lists': [
        {'name': 'News', 'customers': 3},
      ],
    }),
    '/api/v1/messages' => json({'id': (s.body as Map)['id']}),
    '/api/v1/form-links' => json({'url': 'https://h.test/p/f?c=1'}),
    _ => json({'error': 'Not found'}, 404),
  };
}

/// A clock the tests move by hand.
class Clock {
  DateTime t = DateTime.utc(2026, 12, 18, 9);
  DateTime call() => t;
}
