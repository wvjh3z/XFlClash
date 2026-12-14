import '../../../navigation/plan_navigation.dart';

/// Use exact byte ratios for thresholds; never round up into a notice.
int? trafficNoticeLevel(int used, int total) {
  if (!meetsTrafficResetThreshold(used, total)) return null;
  if (used >= total) return 100;
  if (used >= trafficThresholdBytes(total, 95)) return 95;
  return trafficResetEntryPercent;
}
