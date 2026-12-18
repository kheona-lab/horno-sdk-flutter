import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:horno_dart_client/horno_dart_client.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps what waits in the app's preferences (`shared_preferences`).
class PreferencesStore implements HornoStore {
  PreferencesStore([SharedPreferencesAsync? preferences])
    : _p = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _p;

  @override
  Future<String?> read(String key) => _p.getString(key);

  @override
  Future<void> write(String key, String value) => _p.setString(key, value);

  @override
  Future<void> delete(String key) => _p.remove(key);
}

/// Starts Horno in a Flutter app.
abstract final class HornoFlutter {
  /// Starts a client for this app: an anonymous id for the device, what waits
  /// kept in the app's preferences and sent when the app is hidden or paused.
  ///
  /// [key] must be a "Collect only" key (Horno, workspace settings,
  /// Connections): it ships inside the app, and reads nothing. Ask for
  /// consent first by starting with [HornoConsent.pending].
  static Future<Horno> start({
    required String key,
    required String url,
    HornoConsent consent = HornoConsent.granted,
    int flushAt = 20,
    Duration flushInterval = const Duration(seconds: 30),
    int maxQueue = 1000,
    HornoStore? store,
    http.Client? httpClient,
    void Function(HornoException error)? onError,
    DateTime Function()? now,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    final horno = await Horno.start(
      key: key,
      url: url,
      consent: consent,
      flushAt: flushAt,
      flushInterval: flushInterval,
      maxQueue: maxQueue,
      store: store ?? PreferencesStore(),
      device: true,
      httpClient: httpClient,
      onError: onError,
      now: now,
      clientDetail: 'flutter; ${_platform()}',
    );
    // The app may be closed from the background without warning: send first.
    _listeners.add(
      AppLifecycleListener(
        onHide: horno.flush,
        onPause: horno.flush,
        onDetach: horno.flush,
      ),
    );
    return horno;
  }

  /// Lives as long as the app; one per client started.
  static final _listeners = <AppLifecycleListener>[];

  static String _platform() =>
      kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase();
}
