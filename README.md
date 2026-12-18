# horno-sdk-flutter

Send a product's activity to [Horno](https://github.com/kheona-lab/horno) from Flutter or Dart: who its customers
are, what they do, which lists they are on. The same behaviour as the JavaScript SDK,
[horno-sdk-js](https://github.com/kheona-lab/horno-sdk-js): [docs/contract.md](docs/contract.md).

| Package | For |
|---|---|
| [`horno_flutter`](packages/flutter/horno_flutter) | A Flutter app: device id, offline queue kept on the device, sent when the app goes to the background, screen views |
| [`horno_dart_client`](packages/flutter/horno_dart_client) | Pure Dart: a server, a command-line tool, tests. `horno_flutter` is built on it |

Not on pub.dev: a git dependency, at a release tag.

```yaml
dependencies:
  horno_flutter:
    git:
      url: git@github.com:kheona-lab/horno-sdk-flutter.git
      path: packages/flutter/horno_flutter
      ref: horno_flutter-v0.1.0
```

## Keys

Made in Horno, workspace settings, Connections. An app ships its key to every phone, so it uses a **Collect only**
key: it sends events and identities and reads nothing. Lists, messages and form links need a key that can read or
write, so they belong on a server.

## In a Flutter app

```dart
final horno = await HornoFlutter.start(
  key: 'collect-only key',
  url: 'https://horno.example.com',
  consent: HornoConsent.pending, // if the app asks first
);

MaterialApp(navigatorObservers: [HornoNavigatorObserver(horno)]); // "Viewed a screen", named routes only

horno.consent(HornoConsent.granted);
horno.identify(userId: user.id, email: user.email, name: user.name); // on sign-in
horno.track('Started a trial', properties: {'plan': 'pro'});
horno.reset(); // on sign-out
```

## On a server

```dart
final horno = await Horno.start(key: serverKey, url: 'https://horno.example.com');

horno.track('Paid', email: 'ada@example.com', properties: {'amount': 49});
await horno.lists.subscribe(['Newsletter'], email: 'ada@example.com', name: 'Ada');
await horno.lists.unsubscribe(['Beta'], email: 'ada@example.com');
final lists = await horno.lists.of(email: 'ada@example.com');
await horno.messages.record(direction: MessageDirection.outgoing, channel: 'email',
    subject: 'Welcome', body: 'Hello Ada', email: 'ada@example.com');
final url = await horno.forms.link('Feedback', email: 'ada@example.com');

await horno.shutdown(); // before the process ends: sends what waits
```

`onError` is told of what the SDK handles itself (a batch refused, events dropped); server calls throw a
`HornoException` with Horno's `status` and whether it is `retryable`.

## Developing

Flutter is pinned in `.fvmrc`. In each package: `dart pub get` (or `flutter pub get`), `dart analyze --fatal-infos`
(`flutter analyze`), `dart run coverage:test_with_coverage` (`flutter test`). Tests never reach a network.

Live check against a running Horno (never in CI), in `packages/flutter/horno_dart_client`, with two keys of a test
workspace that has a People table:

```bash
HORNO_URL=http://127.0.0.1:4310 HORNO_COLLECT_KEY=… HORNO_SERVER_KEY=… dart run tool/smoke.dart
```
