/// Whether this person agreed to be counted.
///
/// [pending]: events wait in memory only, nothing is written to the device
/// and nothing is sent. [granted]: they are kept and sent. [denied]: nothing
/// is kept or sent, and what waited is dropped.
enum HornoConsent { granted, pending, denied }

/// Where waiting events are kept between launches. `shared_preferences` in
/// a Flutter app (package `horno_flutter`); nothing on a server.
abstract interface class HornoStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// A store that forgets everything when the process ends.
class MemoryStore implements HornoStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// A failure talking to Horno.
///
/// [status] is Horno's HTTP status, or null when it could not be reached or
/// answered something this library does not know. [retryable]: trying again
/// later may work (Horno unreachable, busy, or failing).
class HornoException implements Exception {
  const HornoException(this.message, {this.status, this.retryable = false});

  final String message;
  final int? status;
  final bool retryable;

  @override
  String toString() => 'HornoException: $message';
}

/// What one [Horno.flush] did.
class FlushResult {
  const FlushResult({required this.sent, required this.failed});

  /// Events and identifications Horno accepted.
  final int sent;

  /// Refused by Horno and dropped: see `onError`. Items kept for a later try
  /// are in neither.
  final int failed;
}

/// A customer put on lists.
class ListChange {
  const ListChange(this.recordId, this.lists, this.joined);

  /// The customer's row in Horno's People table.
  final String recordId;

  /// Every list the customer is on now.
  final List<String> lists;

  /// The lists this call added.
  final List<String> joined;
}

/// A customer taken off lists.
class ListLeave {
  const ListLeave(this.recordId, this.lists, this.left);

  /// Null when Horno does not know this customer.
  final String? recordId;
  final List<String> lists;
  final List<String> left;
}

/// The lists one customer is on.
class ListsOf {
  const ListsOf(this.recordId, this.lists);

  final String? recordId;
  final List<String> lists;
}

/// One list, and how many customers are on it.
class ListCount {
  const ListCount(this.name, this.customers);

  final String name;
  final int customers;
}

/// A message sent to or received from a customer.
enum MessageDirection { incoming, outgoing }
