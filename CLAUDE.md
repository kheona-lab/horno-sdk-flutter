# horno-sdk-flutter

Horno's SDK for Flutter and Dart: two packages, `packages/flutter/horno_dart_client` (pure Dart) and
`packages/flutter/horno_flutter` (Flutter, built on it). The JavaScript one is
[kheona-lab/horno-sdk-js](https://github.com/kheona-lab/horno-sdk-js); both follow [docs/contract.md](docs/contract.md),
which changes in both repositories together. How to use it: [README.md](README.md).

## Decisions

- **One repository per platform** (Guillaume, 2026-12-18): `<product>-sdk-<platform>`, like `uma-sdk-flutter`. Dart and
  Flutter packages share this one, as uma-sdk-flutter does.
- **MIT** (proposed, as horno-sdk-js): it is built into customers' apps.
- Not on pub.dev: consumers use a git dependency at a tag (`horno_flutter-vX.Y.Z`).
- Pure Dart package: only `http`. Flutter package: adds `shared_preferences` (`SharedPreferencesAsync`) and `AppLifecycleListener`.
- No `material` import: `package:flutter/widgets.dart` only, so it fits apps on `material_ui`.

## Layout

| Path | What |
|---|---|
| `horno_dart_client/lib/src/horno.dart` | `Horno`: queue, consent, retries, device id; `HornoLists`, `HornoMessages`, `HornoForms` |
| `horno_dart_client/lib/src/transport.dart` | One request; `User-Agent` (`X-Client` on the web) |
| `horno_dart_client/lib/src/check.dart` | Answers checked field by field (kheona K3.11) |
| `horno_dart_client/lib/src/version.dart` | Version, kept by release-please (`extra-files`) |
| `horno_flutter/lib/src/horno_flutter.dart` | `HornoFlutter.start`, `PreferencesStore`, flush on hide, pause, detach |
| `horno_flutter/lib/src/navigator_observer.dart` | `HornoNavigatorObserver`: "Viewed a screen" for named page routes |

## State (2026-12-18)

- First release 0.1.0 (Guillaume's choice for horno-sdk-js, applied here), forced with `Release-As: 0.1.0`:
  `bump-minor-pre-major` does not apply to a first release, which went out as 1.0.0 and was taken back the same day
  (2026-12-18, nothing used it). Until 1.0, a feature moves the minor number.
- `horno_dart_client`: 22 tests, 98.6 % of lines; CI enforces `failUnder` 98. `horno_flutter`: 4 widget tests
  (preferences, background flush, navigator); its coverage is not gated (kheona: Flutter).
- Tested locally with Flutter 3.50.0; CI runs the pinned 3.50.1.
- Live check `horno_dart_client/tool/smoke.dart` (README, Developing): passed against the local Horno on 2026-12-18,
  9 of 9 (device events then sign-in, the collect-only key refused on lists, lists, message, server event; one customer).
- **UNVERIFIED:** `horno_flutter` on a real phone or simulator (device storage, sending on background); on the web
  (`X-Client`, `shared_preferences` on the web).

## Open

- The `/api/v1` description (OpenAPI) in Horno, which both SDKs would be tested against.
- Widget tests hold the Flutter clock: a test that awaits `shutdown()` inside `tester.runAsync` after events were
  stored in the fake clock hangs (its store writes run in the fake zone). Tests call `flush()` there.
