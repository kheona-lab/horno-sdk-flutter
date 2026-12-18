import 'types.dart';

/// Reads Horno's answers, checked against what this library relies on
/// (kheona K3.11): never trusted as it comes.
class Answer {
  Answer(Object? data, this.what)
    : _map = data is Map<String, Object?> ? data : null;

  final Map<String, Object?>? _map;
  final String what;

  HornoException get _unknown => HornoException(
    'Horno answered $what in a form this version of horno_dart_client does not know',
  );

  Object? _field(String k) => (_map ?? (throw _unknown))[k];

  String text(String k) {
    final v = _field(k);
    return v is String ? v : throw _unknown;
  }

  String? textOrNull(String k) {
    final v = _field(k);
    return v == null || v is String ? v as String? : throw _unknown;
  }

  int number(String k) {
    final v = _field(k);
    return v is num && v.isFinite ? v.toInt() : throw _unknown;
  }

  List<String> texts(String k) {
    final v = _field(k);
    return v is List && v.every((x) => x is String)
        ? List<String>.unmodifiable(v.cast<String>())
        : throw _unknown;
  }

  List<Answer> list(String k) {
    final v = _field(k);
    return v is List ? [for (final x in v) Answer(x, what)] : throw _unknown;
  }
}
