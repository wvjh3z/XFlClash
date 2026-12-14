enum UpdateFailureKind { network, http, invalidResponse, mixed }

/// One terminal result per attempted update mirror, after any resume attempt.
/// Never retain a URL, query string or response body in this diagnostic.
class UpdateSourceFailures implements Exception {
  UpdateSourceFailures({
    required this.network,
    required this.invalidResponse,
    required Map<int, int> statuses,
  }) : statuses = Map.unmodifiable(statuses);

  final int network;
  final int invalidResponse;
  final Map<int, int> statuses;

  UpdateFailureKind get category =>
      switch ((network, invalidResponse, statuses.isEmpty)) {
        (0, 0, false) => UpdateFailureKind.http,
        (0, > 0, true) => UpdateFailureKind.invalidResponse,
        (> 0, 0, true) => UpdateFailureKind.network,
        _ => UpdateFailureKind.mixed,
      };

  Map<String, Object> get context => {
    'network_count': network,
    'invalid_response_count': invalidResponse,
    'http_count': statuses.values.fold<int>(0, (a, b) => a + b),
    'http_statuses': {for (final e in statuses.entries) '${e.key}': e.value},
  };

  @override
  String toString() => 'self-update download failed: ${category.name}';
}
