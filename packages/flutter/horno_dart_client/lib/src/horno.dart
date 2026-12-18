import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'check.dart';
import 'ids.dart';
import 'transport.dart';
import 'types.dart';

/// Events per request: Horno takes up to 1000, a smaller batch fails less.
const _batch = 100;

/// The longest pause between two tries while Horno cannot be reached.
const _longestWait = Duration(minutes: 1);

/// The longest event name Horno keeps readable.
const _longestName = 200;

/// Sends a product's activity to Horno: who its customers are, what they do,
/// which lists they are on.
///
/// The same class runs in an app and on a server. In an app (see package
/// `horno_flutter`) it gives the device an anonymous id and keeps events
/// across launches and while offline. On a server, name the customer in each
/// call and `await shutdown()` before the process ends.
class Horno {
  Horno._(
    this._line,
    this._store,
    this._prefix,
    this._consent,
    this._flushAt,
    this._maxQueue,
    this._now,
    this._onError,
    this._device,
  );

  /// Starts a client, reading back what waited from [store].
  ///
  /// [key] is made in Horno's workspace settings, Connections: in an app, a
  /// "Collect only" key, which reads nothing. [url] is where Horno is, such
  /// as `https://horno.example.com`. [device]: give this device an anonymous
  /// id, kept in [store] (an app does; a server does not). [flushInterval]
  /// of zero turns the timer off.
  static Future<Horno> start({
    required String key,
    required String url,
    HornoConsent consent = HornoConsent.granted,
    int flushAt = 20,
    Duration flushInterval = const Duration(seconds: 5),
    int maxQueue = 1000,
    HornoStore? store,
    bool device = false,
    http.Client? httpClient,
    void Function(HornoException error)? onError,
    DateTime Function()? now,
    String? clientDetail,
  }) async {
    if (key.trim().isEmpty) {
      throw const HornoException(
        'Give the key made in Horno, workspace settings, Connections',
      );
    }
    if (!RegExp(r'^https?://[^/\s]+', caseSensitive: false).hasMatch(url)) {
      throw const HornoException(
        'Give where Horno is, such as https://horno.example.com',
      );
    }
    final base = url.replaceFirst(RegExp(r'/+$'), '');
    final h = Horno._(
      Line(base, key.trim(), httpClient ?? http.Client(), clientDetail),
      store,
      'horno:${fingerprint(base + key.trim())}:',
      consent,
      max(1, flushAt),
      max(1, maxQueue),
      now ?? DateTime.now,
      // ignore: avoid_print
      onError ?? (e) => print('horno_dart_client: ${e.message}'),
      device,
    );
    if (consent == HornoConsent.granted) await h._load();
    if (device) h._deviceId ??= uuid();
    h._save();
    if (flushInterval > Duration.zero) {
      h._timer = Timer.periodic(flushInterval, (_) => h.flush());
    }
    return h;
  }

  final Line _line;
  final HornoStore? _store;
  final String _prefix;
  final int _flushAt;
  final int _maxQueue;
  final DateTime Function() _now;
  final void Function(HornoException) _onError;
  final bool _device;
  HornoConsent _consent;
  List<Map<String, Object?>> _queue = [];
  Map<String, String> _who = {};
  String? _deviceId;
  Timer? _timer;
  Future<FlushResult>? _sending;
  Future<void> _writing = Future.value();
  DateTime? _retryAt;
  int _failures = 0;

  /// Events and identifications waiting to be sent.
  int get queued => _queue.length;

  /// This device's anonymous id, in an app; null on a server.
  String? get deviceId => _deviceId;

  /// Lists of customers: newsletters, betas, anything people join.
  late final lists = HornoLists._(this);

  /// Messages sent to or received from customers.
  late final messages = HornoMessages._(this);

  /// Links to Horno's public forms.
  late final forms = HornoForms._(this);

  /// Says who is using the product: call it when someone signs in or signs
  /// up. In an app it is remembered, and the device's earlier activity joins
  /// theirs in Horno. On a server, it applies to this call only.
  void identify({String? userId, String? email, String? phone, String? name}) {
    if (_consent == HornoConsent.denied) return;
    final known = _named(userId, email, phone);
    if (known.isEmpty) {
      return _onError(
        const HornoException('identify needs a userId, email or phone'),
      );
    }
    if (_device) _who = {..._who, ...known};
    _push({
      'kind': 'identify',
      'body': {...known, 'name': ?name, 'deviceId': ?_deviceId},
    });
  }

  /// Records that something happened.
  ///
  /// On a server, say who it was about; in an app it is the person
  /// identified, or this device until then. [at] dates it in the past; [id]
  /// makes sending it twice keep one.
  void track(
    String name, {
    Map<String, Object?> properties = const {},
    String? userId,
    String? email,
    String? phone,
    DateTime? at,
    String? id,
  }) {
    if (_consent == HornoConsent.denied) return;
    final n = name.trim();
    if (n.isEmpty || name.length > _longestName) {
      return _onError(
        const HornoException(
          'An event needs a name of 1 to $_longestName characters',
        ),
      );
    }
    final given = _named(userId, email, phone);
    final who = given.isNotEmpty ? given : _who;
    if (who.isEmpty && _deviceId == null) {
      return _onError(
        HornoException(
          '"$n" was not sent: on a server, name the customer (userId, email or phone)',
        ),
      );
    }
    try {
      jsonEncode(properties);
    } on JsonUnsupportedObjectError {
      return _onError(
        HornoException(
          '"$n" was not sent: its properties are not all text, numbers, booleans, lists or maps',
        ),
      );
    }
    _push({
      'kind': 'event',
      'body': {
        'id': id ?? uuid(),
        'name': n,
        'properties': properties,
        'occurredAt': (at ?? _now()).toUtc().toIso8601String(),
        ...who,
        'deviceId': ?_deviceId,
      },
    });
  }

  /// Records that a screen was shown.
  void screen(String name, {Map<String, Object?> properties = const {}}) =>
      track('Viewed a screen', properties: {'screen': name, ...properties});

  /// Records the person's answer to a consent question. See [HornoConsent].
  void consent(HornoConsent state) {
    _consent = state;
    if (state == HornoConsent.denied) {
      _queue = [];
      _who = {};
      // A new one, never written down, so nothing links before and after.
      _deviceId = _device ? uuid() : null;
      final s = _store;
      if (s != null) {
        _writing = _writing.then(
          (_) => Future.wait([
            for (final k in const ['queue', 'who', 'device'])
              s.delete(_prefix + k),
          ]),
        );
      }
    } else if (state == HornoConsent.granted) {
      _save();
      unawaited(flush());
    }
  }

  /// Forgets who is signed in, and gives this device a new anonymous id:
  /// call it when someone signs out.
  void reset() {
    _who = {};
    if (_device) _deviceId = uuid();
    _save();
  }

  /// Sends what waits. Completes when Horno has answered; never throws.
  ///
  /// What Horno could not take for a reason that may pass (unreachable,
  /// busy) stays for a later try, after a pause that grows to a minute.
  Future<FlushResult> flush({bool now = false}) async {
    while (_sending != null) {
      // Another flush is under way: one at a time, or events would leave twice.
      final first = await _sending!;
      if (_queue.isEmpty) return first;
    }
    final sending = _sending = _send(now);
    try {
      return await sending;
    } finally {
      _sending = null;
    }
  }

  /// Stops the timer, sends what waits and finishes writing to the store.
  /// Call it before a server process ends.
  Future<FlushResult> shutdown() async {
    _timer?.cancel();
    _timer = null;
    _retryAt = null;
    final done = await flush();
    await _writing;
    return done;
  }

  Future<FlushResult> _send(bool now) async {
    var sent = 0, failed = 0;
    final wait = _retryAt;
    if (_consent != HornoConsent.granted ||
        (!now && wait != null && _now().isBefore(wait))) {
      return const FlushResult(sent: 0, failed: 0);
    }
    while (_queue.isNotEmpty) {
      final head = _queue.first;
      final identify = head['kind'] == 'identify';
      final stop = _queue.indexWhere((x) => x['kind'] != 'event');
      final take = identify
          ? [head]
          : _queue.sublist(0, min(_batch, stop == -1 ? _queue.length : stop));
      try {
        if (identify) {
          Answer(
            await _line.call('/api/v1/identify', head['body']),
            'an identification',
          ).text('recordId');
        } else {
          Answer(
            await _line.call('/api/v1/events', {
              'events': [for (final x in take) x['body']],
            }),
            'the events',
          ).number('accepted');
        }
        sent += take.length;
        _failures = 0;
        _retryAt = null;
      } on HornoException catch (e) {
        if (e.retryable) {
          _failures++;
          final pause = Duration(seconds: 1 << min(_failures - 1, 6));
          _retryAt = _now().add(pause < _longestWait ? pause : _longestWait);
          return FlushResult(sent: sent, failed: failed);
        }
        failed += take.length;
        _onError(
          HornoException(
            '${take.length} ${take.length > 1 ? 'items were' : 'item was'} refused and dropped: ${e.message}',
            status: e.status,
          ),
        );
      }
      _queue = _queue.sublist(take.length);
      _save();
    }
    return FlushResult(sent: sent, failed: failed);
  }

  void _push(Map<String, Object?> item) {
    _queue.add(item);
    if (_queue.length > _maxQueue) {
      final over = _queue.length - _maxQueue;
      _queue = _queue.sublist(over);
      _onError(
        HornoException(
          'Horno could not be reached for a while: the $over oldest ${over > 1 ? 'items were' : 'item was'} dropped',
        ),
      );
    }
    _save();
    if (_queue.length >= _flushAt) unawaited(flush());
  }

  Future<Object?> _call(String path, [Object? body]) => _line.call(path, body);

  /// Only the identifiers given, trimmed; never an empty one.
  static Map<String, String> _named(
    String? userId,
    String? email,
    String? phone,
  ) {
    String? one(String? x) =>
        x != null && x.trim().isNotEmpty ? x.trim() : null;
    return {'userId': ?one(userId), 'email': ?one(email), 'phone': ?one(phone)};
  }

  /// Nothing is written to the device before consent is granted. Writes go
  /// one after the other, so the last state always wins.
  void _save() {
    final s = _store;
    if (_consent != HornoConsent.granted || s == null) return;
    final queue = jsonEncode(_queue), who = jsonEncode(_who), id = _deviceId;
    _writing = _writing
        .then((_) async {
          await s.write('${_prefix}queue', queue);
          await s.write('${_prefix}who', who);
          if (id != null) await s.write('${_prefix}device', id);
        })
        .catchError(
          (Object e) => _onError(
            HornoException('Waiting events could not be stored: $e'),
          ),
        );
  }

  Future<void> _load() async {
    final s = _store;
    if (s == null) return;
    Object? parse(String? x) {
      try {
        return x == null ? null : jsonDecode(x);
      } on FormatException {
        return null;
      }
    }

    final q = parse(await s.read('${_prefix}queue'));
    final w = parse(await s.read('${_prefix}who'));
    if (q is List) {
      _queue = [
        for (final x in q)
          if (_isItem(x)) x as Map<String, Object?>, // why: checked by _isItem
      ];
    }
    if (w is Map) {
      String? str(Object? x) => x is String ? x : null;
      _who = _named(str(w['userId']), str(w['email']), str(w['phone']));
    }
    _deviceId = await s.read('${_prefix}device');
  }

  /// A waiting item read back from the device, which anything on it could
  /// have changed.
  static bool _isItem(Object? x) {
    if (x is! Map<String, Object?>) return false;
    final body = x['body'];
    if (body is! Map<String, Object?>) return false;
    return x['kind'] == 'identify' ||
        (x['kind'] == 'event' &&
            body['id'] is String &&
            body['name'] is String);
  }
}

/// Lists of customers. Changing them needs a key that can write: from a
/// server.
class HornoLists {
  HornoLists._(this._h);
  final Horno _h;

  /// Puts a customer on [lists], creating the customer and the lists as
  /// needed.
  Future<ListChange> subscribe(
    List<String> lists, {
    String? userId,
    String? email,
    String? phone,
    String? name,
  }) async {
    final a = Answer(
      await _h._call('/api/v1/lists/subscribe', {
        ...Horno._named(userId, email, phone),
        'lists': lists,
        'name': ?name,
      }),
      'a subscription',
    );
    return ListChange(a.text('recordId'), a.texts('lists'), a.texts('joined'));
  }

  /// Takes a customer off [lists]. An unknown customer or list is not an
  /// error.
  Future<ListLeave> unsubscribe(
    List<String> lists, {
    String? userId,
    String? email,
    String? phone,
  }) async {
    final a = Answer(
      await _h._call('/api/v1/lists/unsubscribe', {
        ...Horno._named(userId, email, phone),
        'lists': lists,
      }),
      'an unsubscription',
    );
    return ListLeave(
      a.textOrNull('recordId'),
      a.texts('lists'),
      a.texts('left'),
    );
  }

  /// The lists one customer is on. Needs a key that can read.
  Future<ListsOf> of({String? userId, String? email, String? phone}) async {
    final a = Answer(
      await _h._call('/api/v1/lists/of', Horno._named(userId, email, phone)),
      "a customer's lists",
    );
    return ListsOf(a.textOrNull('recordId'), a.texts('lists'));
  }

  /// Every list, with how many customers are on it. Needs a key that can
  /// read.
  Future<List<ListCount>> all() async => [
    for (final l in Answer(
      await _h._call('/api/v1/lists'),
      'the lists',
    ).list('lists'))
      ListCount(l.text('name'), l.number('customers')),
  ];
}

/// Messages sent to or received from customers. Horno records them; it sends
/// nothing.
class HornoMessages {
  HornoMessages._(this._h);
  final Horno _h;

  /// Records an email, an SMS, a push, a support reply. [id] is your own:
  /// recording the same message twice keeps one. [conversationId] is the
  /// support conversation (a row of a conversations table) it belongs to.
  Future<String> record({
    required MessageDirection direction,
    required String channel,
    required String body,
    String? subject,
    String? userId,
    String? email,
    String? phone,
    DateTime? occurredAt,
    String? conversationId,
    String? id,
  }) async => Answer(
    await _h._call('/api/v1/messages', {
      ...Horno._named(userId, email, phone),
      'id': id ?? uuid(),
      'direction': direction == MessageDirection.incoming ? 'in' : 'out',
      'channel': channel,
      'body': body,
      'subject': ?subject,
      'occurredAt': ?occurredAt?.toUtc().toIso8601String(),
      'conversationId': ?conversationId,
    }),
    'a message',
  ).text('id');
}

/// Links to Horno's public forms.
class HornoForms {
  HornoForms._(this._h);
  final Horno _h;

  /// The link to one of Horno's public forms that answers as this customer.
  /// Needs a key that can write.
  Future<String> link(
    String form, {
    String? userId,
    String? email,
    String? phone,
  }) async => Answer(
    await _h._call('/api/v1/form-links', {
      ...Horno._named(userId, email, phone),
      'form': form,
    }),
    'a form link',
  ).text('url');
}
