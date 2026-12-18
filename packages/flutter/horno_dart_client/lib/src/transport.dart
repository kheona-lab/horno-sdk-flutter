import 'dart:convert';

import 'package:http/http.dart' as http;

import 'platform_stub.dart' if (dart.library.io) 'platform_io.dart';
import 'types.dart';
import 'version.dart';

/// True when compiled for a browser, which keeps `User-Agent` for itself.
const bool onWeb = bool.fromEnvironment('dart.library.js_interop');

/// How this library names itself (kheona K5.7): never a user id, an email or a
/// key. [detail] is what runs it, such as `flutter; ios`.
String clientName([String? detail]) =>
    'horno-sdk-flutter/$hornoSdkVersion (${detail ?? platformDetail()})';

/// One connection to Horno's API.
class Line {
  Line(this.url, this.key, this.client, this.detail);

  final String url;
  final String key;
  final http.Client client;
  final String? detail;

  /// One request. Completes with Horno's JSON answer; throws a
  /// [HornoException].
  Future<Object?> call(String path, [Object? body]) async {
    final headers = {
      'authorization': 'Bearer $key',
      (onWeb ? 'x-client' : 'user-agent'): clientName(detail),
      if (body != null) 'content-type': 'application/json',
    };
    final uri = Uri.parse('$url$path');
    final http.Response res;
    try {
      res = body == null
          ? await client.get(uri, headers: headers)
          : await client.post(uri, headers: headers, body: jsonEncode(body));
    } catch (_) {
      throw const HornoException('Horno could not be reached', retryable: true);
    }
    Object? data;
    try {
      data = jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      data = null;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final said = data is Map && data['error'] is String
          ? data['error']
                as String // why: checked just above
          : 'Horno answered ${res.statusCode}';
      throw HornoException(
        said,
        status: res.statusCode,
        retryable: res.statusCode == 429 || res.statusCode >= 500,
      );
    }
    return data;
  }
}
