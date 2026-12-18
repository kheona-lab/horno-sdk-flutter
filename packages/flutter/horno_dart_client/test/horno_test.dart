import 'dart:convert';

import 'package:horno_dart_client/horno_dart_client.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'fake.dart';

void main() {
  late FakeHorno fake;
  late Clock clock;
  late List<String> errors;

  setUp(() {
    fake = FakeHorno();
    clock = Clock();
    errors = [];
  });

  Future<Horno> server({int flushAt = 20, int maxQueue = 1000}) => Horno.start(
    key: ' key-1 ',
    url: 'https://h.test//',
    flushInterval: Duration.zero,
    flushAt: flushAt,
    maxQueue: maxQueue,
    httpClient: fake.client,
    onError: (e) => errors.add(e.message),
    now: clock.call,
  );

  Future<Horno> app(
    HornoStore store, {
    HornoConsent consent = HornoConsent.granted,
  }) => Horno.start(
    key: 'key-1',
    url: 'https://h.test',
    flushInterval: Duration.zero,
    store: store,
    device: true,
    consent: consent,
    httpClient: fake.client,
    onError: (e) => errors.add(e.message),
    now: clock.call,
    clientDetail: 'flutter; ios',
  );

  group('starting', () {
    test('refuses a missing key or address', () async {
      await expectLater(
        Horno.start(key: ' ', url: 'https://h.test'),
        throwsA(
          isA<HornoException>().having(
            (e) => e.message,
            'message',
            contains('key'),
          ),
        ),
      );
      await expectLater(
        Horno.start(key: 'k', url: 'h.test'),
        throwsA(isA<HornoException>()),
      );
    });

    test('a server has no device id; an app keeps one', () async {
      expect((await server()).deviceId, isNull);
      final store = MemoryStore();
      final a = await app(store);
      await a.shutdown();
      expect(a.deviceId, isNotNull);
      expect((await app(store)).deviceId, a.deviceId);
    });
  });

  group('on a server', () {
    test('sends events in a batch, with the key and its name', () async {
      final h = await server();
      h.track('Signed up', userId: 'u1', properties: {'plan': 'pro'});
      h.track('Paid', email: ' a@b.c ', at: DateTime.utc(2026, 12, 1));
      final r = await h.flush();
      expect((r.sent, r.failed), (2, 0));
      final s = fake.to('/api/v1/events').single;
      expect(s.headers['authorization'], 'Bearer key-1');
      expect(
        s.headers['user-agent'],
        matches(RegExp(r'^horno-sdk-flutter/\S+ \(dart \S+; \w+\)$')),
      );
      final events = (s.body as Map)['events'] as List;
      expect(events[0], containsPair('userId', 'u1'));
      expect(events[0], containsPair('properties', {'plan': 'pro'}));
      expect((events[0] as Map)['occurredAt'], '2026-12-18T09:00:00.000Z');
      expect(events[1], containsPair('email', 'a@b.c'));
      expect((events[1] as Map)['occurredAt'], '2026-12-01T00:00:00.000Z');
      expect(events[0], isNot(contains('deviceId')));
      expect(h.queued, 0);
    });

    test(
      'an event without a customer, a name or readable properties is refused',
      () async {
        final h = await server();
        h.track('Lost');
        h.track('  ', userId: 'u');
        h.track('x' * 201, userId: 'u');
        h.track('Odd', userId: 'u', properties: {'when': DateTime(2026)});
        expect(h.queued, 0);
        expect(errors, hasLength(4));
        expect(errors.first, contains('name the customer'));
      },
    );

    test('identify is sent in its place among events', () async {
      final h = await server();
      h.track('A', userId: 'u');
      h.identify(userId: 'u', email: 'a@b.c', name: 'Ada');
      h.track('B', userId: 'u');
      expect((await h.flush()).sent, 3);
      expect(fake.sent.map((s) => s.path).toList(), [
        '/api/v1/events',
        '/api/v1/identify',
        '/api/v1/events',
      ]);
      expect(fake.sent[1].body, {
        'userId': 'u',
        'email': 'a@b.c',
        'name': 'Ada',
      });
      h.identify();
      expect(errors.single, contains('identify needs'));
    });

    test('sends by itself once flushAt events wait', () async {
      final h = await server(flushAt: 2);
      h.track('A', userId: 'u');
      expect(fake.sent, isEmpty);
      h.track('B', userId: 'u');
      await h.shutdown();
      expect(fake.to('/api/v1/events').length, 1);
    });

    test('batches of at most 100', () async {
      final h = await server(flushAt: 1000);
      for (var i = 0; i < 230; i++) {
        h.track('E$i', userId: 'u');
      }
      expect((await h.flush()).sent, 230);
      expect(
        [
          for (final s in fake.to('/api/v1/events'))
            ((s.body as Map)['events'] as List).length,
        ],
        [100, 100, 30],
      );
    });

    test('two flushes at once send each event once', () async {
      final h = await server();
      h.track('A', userId: 'u');
      final both = await Future.wait([h.flush(), h.flush()]);
      expect(
        both.first.sent,
        1,
        reason: 'the second waits, then reports the first',
      );
      expect(fake.to('/api/v1/events').length, 1);
    });
  });

  group('when Horno fails', () {
    test(
      'keeps events while unreachable, waits longer each time, then sends',
      () async {
        final h = await server();
        h.track('A', userId: 'u');
        fake.down = true;
        expect((await h.flush()).sent, 0);
        expect(h.queued, 1);
        fake.down = false;
        expect((await h.flush()).sent, 0, reason: 'waits a second');
        clock.t = clock.t.add(const Duration(seconds: 1));
        fake.down = true;
        await h.flush();
        fake.down = false;
        clock.t = clock.t.add(const Duration(seconds: 1));
        expect((await h.flush()).sent, 0, reason: 'now waits two');
        expect((await h.flush(now: true)).sent, 1);
        expect(errors, isEmpty);
      },
    );

    test(
      'a busy Horno (429, 5xx) is tried again; a refusal drops the batch',
      () async {
        final h = await server();
        h.track('A', userId: 'u');
        fake.answer = (_) => FakeHorno.json({'error': 'Busy'}, 503);
        expect((await h.flush()).sent, 0);
        expect(h.queued, 1);
        fake.answer = (_) => FakeHorno.json({'error': 'Bad event'}, 400);
        final r = await h.flush(now: true);
        expect((r.sent, r.failed, h.queued), (0, 1, 0));
        expect(errors.single, '1 item was refused and dropped: Bad event');
      },
    );

    test('an answer it does not know drops the batch and says so', () async {
      final h = await server();
      h.track('A', userId: 'u');
      fake.answer = (_) => http.Response('<html>', 200);
      expect((await h.flush()).failed, 1);
      expect(errors.single, contains('does not know'));
    });

    test('drops the oldest past maxQueue', () async {
      final h = await server(maxQueue: 2);
      for (final n in ['A', 'B', 'C']) {
        h.track(n, userId: 'u');
      }
      expect(h.queued, 2);
      expect(errors.single, contains('the 1 oldest item was dropped'));
    });
  });

  group('in an app', () {
    test('events carry the device, then the person identified', () async {
      final store = MemoryStore();
      final h = await app(store);
      h.track('Opened');
      h.identify(userId: 'u1');
      h.screen('Settings', properties: {'from': 'menu'});
      await h.flush();
      final first = fake.to('/api/v1/events').first;
      expect(
        first.headers['user-agent'],
        'horno-sdk-flutter/$hornoSdkVersion (flutter; ios)',
      );
      final events = [
        for (final s in fake.to('/api/v1/events'))
          ...((s.body as Map)['events'] as List),
      ];
      expect(events[0], containsPair('deviceId', h.deviceId));
      expect(events[0], isNot(contains('userId')));
      expect(events[1], containsPair('userId', 'u1'));
      expect((events[1] as Map)['name'], 'Viewed a screen');
      expect((events[1] as Map)['properties'], {
        'screen': 'Settings',
        'from': 'menu',
      });
      expect(fake.to('/api/v1/identify').single.body, {
        'userId': 'u1',
        'deviceId': h.deviceId,
      });
    });

    test('what waits is stored and read back at the next start', () async {
      final store = MemoryStore();
      final h = await app(store);
      h.identify(email: 'a@b.c');
      h.track('Offline');
      await h.shutdown(); // Horno answers, so nothing waits
      fake.down = true;
      final again = await app(store);
      again.track('Still offline');
      await again.shutdown();
      expect(again.queued, 1);
      fake.down = false;
      final third = await app(store);
      expect(third.queued, 1);
      await third.flush();
      final e = (fake.to('/api/v1/events').last.body as Map)['events'] as List;
      expect(e.single, containsPair('email', 'a@b.c'));
    });

    test('a store changed by something else is read safely', () async {
      final store = MemoryStore();
      final h = await app(store);
      await h.shutdown();
      final prefix = store.values.keys.first.split(':').take(2).join(':');
      store.values['$prefix:queue'] = jsonEncode([
        {
          'kind': 'event',
          'body': {'id': 'x', 'name': 'Kept'},
        },
        {'kind': 'event', 'body': 'odd'},
        {'kind': 'nothing', 'body': <String, Object?>{}},
        'odd',
      ]);
      store.values['$prefix:who'] = jsonEncode({'userId': 7, 'email': 'a@b.c'});
      expect((await app(store)).queued, 1);
      store.values['$prefix:queue'] = '{not json';
      expect((await app(store)).queued, 0);
    });

    test('reset forgets the person and gives a new device id', () async {
      final h = await app(MemoryStore());
      final before = h.deviceId;
      h.identify(userId: 'u1');
      h.reset();
      h.track('After');
      await h.flush();
      final e = (fake.to('/api/v1/events').last.body as Map)['events'] as List;
      expect(e.single, isNot(contains('userId')));
      expect(h.deviceId, isNot(before));
    });
  });

  group('consent', () {
    test('pending keeps in memory, writes and sends nothing', () async {
      final store = MemoryStore();
      final h = await app(store, consent: HornoConsent.pending);
      h.track('Waiting');
      expect((await h.flush()).sent, 0);
      expect(store.values, isEmpty);
      h.consent(HornoConsent.granted);
      await h.shutdown();
      expect(fake.to('/api/v1/events'), hasLength(1));
      expect(store.values, isNotEmpty);
    });

    test(
      'denied drops what waited, forgets the device, and records nothing',
      () async {
        final store = MemoryStore();
        final h = await app(store);
        fake.down = true;
        h.track('Before');
        final before = h.deviceId;
        h.consent(HornoConsent.denied);
        h.track('After');
        h.identify(userId: 'u');
        await h.shutdown();
        expect(h.queued, 0);
        expect(store.values, isEmpty);
        expect(h.deviceId, isNot(before));
      },
    );
  });

  group('server calls', () {
    test('lists: subscribe, unsubscribe, of, all', () async {
      final h = await server();
      final j = await h.lists.subscribe(['News'], email: 'a@b.c', name: 'Ada');
      expect(
        [j.recordId, j.lists, j.joined],
        [
          'r1',
          ['News'],
          ['News'],
        ],
      );
      expect(fake.sent.last.body, {
        'email': 'a@b.c',
        'lists': ['News'],
        'name': 'Ada',
      });
      final l = await h.lists.unsubscribe(['News'], userId: 'u');
      expect(
        [l.recordId, l.left],
        [
          'r1',
          ['News'],
        ],
      );
      final o = await h.lists.of(phone: '+33 6');
      expect([o.recordId, o.lists], [null, isEmpty]);
      final all = await h.lists.all();
      expect((all.single.name, all.single.customers), ('News', 3));
      expect(fake.sent.last.method, 'GET');
    });

    test('a refusal reaches the caller with its status', () async {
      final h = await server();
      fake.answer = (_) =>
          FakeHorno.json({'error': 'This key only collects'}, 401);
      await expectLater(
        h.lists.subscribe(['News'], email: 'a@b.c'),
        throwsA(
          isA<HornoException>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.retryable, 'retryable', false)
              .having((e) => e.toString(), 'text', contains('only collects')),
        ),
      );
      fake.answer = (_) => http.Response('nope', 502);
      await expectLater(
        h.lists.all(),
        throwsA(
          isA<HornoException>()
              .having((e) => e.message, 'message', 'Horno answered 502')
              .having((e) => e.retryable, 'retryable', true),
        ),
      );
      fake.answer = (_) => FakeHorno.json({'lists': 'odd'});
      await expectLater(h.lists.all(), throwsA(isA<HornoException>()));
      fake.answer = (_) => FakeHorno.json(['odd']);
      await expectLater(
        h.lists.of(email: 'a@b.c'),
        throwsA(isA<HornoException>()),
      );
    });

    test('messages and form links', () async {
      final h = await server();
      final id = await h.messages.record(
        direction: MessageDirection.outgoing,
        channel: 'email',
        subject: 'Welcome',
        body: 'Hello',
        email: 'a@b.c',
        occurredAt: DateTime.utc(2026, 12, 2),
        conversationId: 'c1',
      );
      final sent = fake.sent.last.body as Map;
      expect(sent['id'], id);
      expect(sent['direction'], 'out');
      expect(sent['occurredAt'], '2026-12-02T00:00:00.000Z');
      await h.messages.record(
        direction: MessageDirection.incoming,
        channel: 'chat',
        body: 'Hi',
        userId: 'u',
        id: 'm1',
      );
      expect((fake.sent.last.body as Map)['direction'], 'in');
      expect(
        await h.forms.link('Feedback', userId: 'u'),
        'https://h.test/p/f?c=1',
      );
    });
  });

  test('the timer sends what waits', () async {
    final h = await Horno.start(
      key: 'k',
      url: 'https://h.test',
      flushInterval: const Duration(milliseconds: 10),
      httpClient: fake.client,
    );
    h.track('A', userId: 'u');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(fake.to('/api/v1/events'), hasLength(1));
    await h.shutdown();
  });
}
