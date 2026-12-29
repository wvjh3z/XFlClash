import 'package:collection/collection.dart' show QueueList;
import 'package:fl_clash/common/constant.dart' show maxDnsQueriesLength;
import 'package:fl_clash/common/fixed.dart' show FixedList;
import 'package:fl_clash/models/common.dart' show DnsQuery;
import 'package:fl_clash/providers/app.dart' show DnsQueries;

/// Keep the upstream append/revision and snapshot semantics. Only the backing
/// store changes: a full DNS list evicts one entry on every append.
class XbMacDnsQueries extends DnsQueries {
  @override
  FixedList<DnsQuery> build() => _empty(maxDnsQueriesLength);

  @override
  set value(FixedList<DnsQuery> next) {
    // fullSetup replaces the entire list, bypassing build(). Never rebuild a
    // populated or already advanced generation from a snapshot.
    super.value = next.revision == 0 && next.length == 0
        ? _empty(next.maxLength)
        : next;
  }

  static FixedList<DnsQuery> _empty(int capacity) =>
      FixedList(capacity, list: _DnsQueue());
}

class _DnsQueue extends QueueList<DnsQuery> {
  @override
  void removeRange(int start, int end) {
    // QueueList inherits ListMixin.removeRange, which shifts the entire tail.
    if (start == 0 && end == 1 && length > 0) {
      removeFirst();
      return;
    }
    super.removeRange(start, end);
  }
}
