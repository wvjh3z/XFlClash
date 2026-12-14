import '../models/xb_invite.dart';

const withdrawMinimumCents = 20000;
const withdrawMinimumPaidRecords = 10;
const maxCommissionInteger = 9007199254740991;

/// The ledger and withdrawal check must reject the same invalid payment,
/// even if a duplicate reports a different amount.
class CommissionPageTally {
  final _ids = <int>{};
  int _cents = 0;
  int get cents => _cents;

  bool add(int id, int amountCents) {
    if (id <= 0 || id > maxCommissionInteger ||
        amountCents <= 0 || amountCents > maxCommissionInteger - _cents ||
        !_ids.add(id)) {
      return false;
    }
    _cents += amountCents;
    return true;
  }
}

int? commissionPageCents(List<XbCommissionRecord> records) {
  final tally = CommissionPageTally();
  for (final record in records) {
    if (!tally.add(record.id, record.amountCents)) return null;
  }
  return tally.cents;
}

/// The invitation card only shows a count for a non-empty, verified page.
int? withdrawPaidRecordCount(List<XbCommissionRecord> records) {
  if (records.isEmpty || commissionPageCents(records) == null) return null;
  return records.length;
}
