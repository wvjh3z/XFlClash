/// 形态 A 通用格式化助手（金额 / 日期 / 流量 / 百分比 / 延迟）。
///
/// **设计意图**：金额 `¥x.toStringAsFixed(2)`、日期 `YYYY-MM-DD`、流量 GB、百分比等
/// 格式化散落在 9+ 处页面，各写一份易飘（精度/分隔/语义不一致）。集中到此，改一处全改。
/// 纯函数，无 UI / provider 依赖，可单测。
library;

import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';

/// 账号卡与侧栏共用：无套餐时忽略面板残留的套餐名。
String xbAccountPlanTitle(XbDomainSubscription sub) =>
    sub.hasNoPlan ? '未订阅套餐' : sub.planName ?? '套餐';

/// 人民币金额（元）：`¥40.00`（始终两位小数）。
String xbYuan(double yuan) => '¥${yuan.toStringAsFixed(2)}';

/// 仅套餐列表使用的简洁价格：按分精度，去掉小数末尾零。
String xbPlanListPrice(double yuan) {
  var value = yuan.toStringAsFixed(2);
  while (value.endsWith('0')) {
    value = value.substring(0, value.length - 1);
  }
  if (value.endsWith('.')) value = value.substring(0, value.length - 1);
  return '¥$value';
}

/// 带符号人民币（用于优惠/抵扣行）：负数前缀 `-`，如 `-¥5.00`。
/// [yuan] 传正数表示「减免金额」，输出带负号；传负数原样反映。
String xbYuanMinus(double yuan) => '-¥${yuan.abs().toStringAsFixed(2)}';

/// 字节 → GB（保留 1 位小数，不带单位）：`245.7`。
String xbGb(int bytes) => (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);

/// 先按原始字节向下截断，避免大容量乘法溢出或提前显示 100%。
String xbUsagePercent(int used, int total, {bool compact = false}) {
  final int tenths;
  if (total <= 0 || used <= 0) {
    tenths = 0;
  } else if (used >= total) {
    tenths = 1000;
  } else {
    tenths = (BigInt.from(used) * BigInt.from(1000) ~/ BigInt.from(total)).toInt();
  }
  if (compact && tenths % 10 == 0) return '${tenths ~/ 10}';
  return '${tenths ~/ 10}.${tenths % 10}';
}

/// 正数原始延迟 → 首页和节点列表的显示数字（原始 ms ÷ 4，不带单位）。
/// 除以 4 后向下取整；调用方先按原始值处理未知、测速中和超时状态。
/// 仅用于文字展示，不回写测速结果或参与选优、排序、颜色判断。
String xbLatencyDisplay(int rawMs) => (rawMs ~/ 4).toString();

/// 日期 `YYYY-MM-DD`。
String xbDate(DateTime d) =>
    '${d.year}-${_pad2(d.month)}-${_pad2(d.day)}';

/// 日期时间 `YYYY-MM-DD HH:mm:ss`。
String xbDateTime(DateTime d) =>
    '${xbDate(d)} ${_pad2(d.hour)}:${_pad2(d.minute)}:${_pad2(d.second)}';

/// 日期时间到分钟 `YYYY-MM-DD HH:mm`（到期 / 流量重置等展示用，秒无意义）。
String xbDateMinute(DateTime d) =>
    '${xbDate(d)} ${_pad2(d.hour)}:${_pad2(d.minute)}';

/// 百分比整数（四舍五入）：`62`（不带 % 号，调用方自行拼）。
int xbPercentInt(double ratio0to1) => (ratio0to1 * 100).round();

/// 剩余时间统一文案（到期 / 流量重置共用，框架化单一真源）：
/// - 剩余 >1 天 → `剩余N天`（向下取整）；
/// - 不足 1 天 → `剩余N小时`（向上取整，最少 1 小时）；
/// - 已过（diff<=0）→ 返回 [expiredText]（到期传「已过期」语义由调用方拼；流量重置每月循环、
///   target 恒在未来不会触发，默认 `剩余0小时` 仅兜底）。
String xbRemainLabel(DateTime target, {DateTime? now, String? expiredText}) {
  final base = now ?? DateTime.now();
  final ms = target.difference(base).inMilliseconds;
  if (ms <= 0) return expiredText ?? '剩余0小时';
  const dayMs = 86400000;
  if (ms >= dayMs) return '剩余${ms ~/ dayMs}天';
  final hours = (ms + 3600000 - 1) ~/ 3600000; // 向上取整
  return '剩余${hours < 1 ? 1 : hours}小时';
}

/// 流量重置行文案：`流量重置 每月N号HH:mm分（剩余N天/N小时）`。
///
/// [nextResetAt] = 后端 next_reset_at（下次重置时刻）。N号/时分取自它本身。剩余时间统一走
/// [xbRemainLabel]（与到期同口径，按真实时间差，不再「向上取整最少1天」）。每月循环故恒在未来。
String xbResetText(DateTime nextResetAt, {DateTime? now}) {
  final hm = '${_pad2(nextResetAt.hour)}:${_pad2(nextResetAt.minute)}';
  final remain = xbRemainLabel(nextResetAt, now: now);
  return '流量重置 每月${nextResetAt.day}号$hm分（$remain）';
}

/// 两位补零。
String _pad2(int n) => n.toString().padLeft(2, '0');
