/// Only coalesce final GET transport warnings, never arbitrary SDK messages.
/// A fixed allowlist bounds the map and excludes URLs, query strings and IDs.
class SdkWarningBudget {
  SdkWarningBudget(this._now);

  static const window = Duration(minutes: 10);
  // Localized Winsock messages can reach the SDK as numeric labels instead
  // of networkUnreachable, connectionReset, socketTimeout or hostUnreachable.
  static const _socket =
      r'dnsLookup|connectionReset|connectionRefused|networkUnreachable|'
      r'hostUnreachable|socketTimeout|socket(?:\(os=(?:10051|10054|10060|10065)\))?';
  static final _eligible = RegExp(
    r'^\[HttpService\] API request failed: GET /api/v1/'
    r'(?:user/getSubscribe|guest/app/version|user/notice/fetch) '
    r'\((?:unknown|unknown\(noCause\)|receiveTimeout|sendTimeout|connectionTimeout|'
    'transportTimeout|connectionError|(?:connectionError/)?(?:$_socket)'
    r')\)$',
  );
  final Duration Function() _now;
  final _entries = <String, ({Duration until, int skipped})>{};

  /// Null means skip this event; otherwise attach the previous window's count.
  int? admit(String message) {
    if (!_eligible.hasMatch(message)) return 0;
    final now = _now();
    final previous = _entries[message];
    if (previous != null && now < previous.until) {
      _entries[message] = (
        until: previous.until,
        skipped: previous.skipped + 1,
      );
      return null;
    }
    _entries[message] = (until: now + window, skipped: 0);
    return previous?.skipped ?? 0;
  }

  void clear() => _entries.clear();
}
