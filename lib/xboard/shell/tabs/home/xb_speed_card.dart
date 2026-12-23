/// 形态 A 速度卡（spec `xboard-form-a-ui-revamp` / W3.2 / R2.6·R2.7·R8.4）。
///
/// 三指标：下载 / 上传 / 延迟。移动紧凑横排，桌面同一栏加标签。
/// 靠图标区分（下载品牌色 / 上传绿色 / 延迟中性），去独立标签行降高度。
/// - 速率单位**动态**（R2.6 比特/秒口径，×8）：<1Mbps 显 **Kbps**，≥1Mbps 显 **Mbps**，
///   单位标签随数值切换（下载/上传各自判定）。
/// - 上传数字**不标绿**（R2.7）：数值与下载同色（onSurface），仅图标用绿区分方向。
/// - 等宽数字 `tabular-nums`（R8.4）：跳变不抖动。
///
/// **适配层铁律**：读 `XbTrafficAdapter`（W2.2），不直接碰 FlClash provider。
/// 延迟来自外部传入（当前线路延迟，HomeTab 接线；未连接 `--`）。
///
/// **注**：速率数字**不做滚动/平滑动画**——真实网速逐秒抖动大，做 count-up/EMA 反而显得
/// 数字乱跳，直接显示当前帧最直观（用户验证后定稿）。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/util/format.dart' show xbLatencyDisplay;
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import '../../adapters/xb_traffic_adapter.dart';
import '../../adapters/xb_layout_adapter.dart' show xbWindowVisibleProvider;

/// 速度卡。
class XbSpeedCard extends StatelessWidget {
  const XbSpeedCard({super.key, this.latencyMs, this.desktop = false});

  final bool desktop;

  /// 当前线路原始延迟（ms）；null = 未连接 / 未知（显示 `--`）。
  final int? latencyMs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasLatency = latencyMs != null;
    final t = XbTokens.of(context);
    final separator = SizedBox(
      height: desktop ? 54 : 18,
      width: 1,
      child: ColoredBox(color: t.line),
    );
    return Container(
      padding: EdgeInsets.symmetric(vertical: desktop ? 19 : 10),
      decoration: BoxDecoration(
        color: desktop ? t.sf : t.card,
        borderRadius: BorderRadius.circular(XbTokens.rCard),
        border: Border.all(color: t.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SpeedMetric(
              label: desktop ? '下载' : null,
              icon: Icons.south,
              iconColor: scheme.primary,
              download: true,
            ),
          ),
          separator,
          Expanded(
            child: _SpeedMetric(
              label: desktop ? '上传' : null,
              icon: Icons.north,
              iconColor: XbTokens.ok,
              download: false,
            ),
          ),
          separator,
          Expanded(
            child: _Metric(
              label: desktop ? '延迟' : null,
              icon: Icons.network_ping,
              iconColor: scheme.onSurfaceVariant,
              value: hasLatency ? xbLatencyDisplay(latencyMs!) : '--',
              unit: hasLatency ? 'ms' : '',
            ),
          ),
        ],
      ),
    );
  }

}

class _SpeedMetric extends ConsumerWidget {
  const _SpeedMetric({
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.download,
  });

  final String? label;
  final IconData icon;
  final Color iconColor;
  final bool download;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = TickerMode.valuesOf(context).enabled && ref.watch(xbWindowVisibleProvider);
    final speed = ref.watch(xbTrafficAdapterProvider).selectTraffic(
      ref,
      (t) => _fmtSpeed(download ? t.down : t.up),
      listen: active,
    );
    return _Metric(
      label: label,
      icon: icon,
      iconColor: iconColor,
      value: speed.value,
      unit: speed.unit,
    );
  }

  /// 字节/秒 → 速率串 + 单位：<1Mbps 显 **Kbps**，≥1Mbps 显 **Mbps**（R2.6 仍是比特/秒口径,
  /// ×8）。低网速用 Kbps 更直观，达到 1Mbps 才切 Mbps。
  static ({String value, String unit}) _fmtSpeed(num bytesPerSec) {
    final kbps = bytesPerSec * 8 / 1000;
    if (kbps <= 0) return (value: '0', unit: 'Kbps');
    if (kbps < 1000) return (value: kbps.round().toString(), unit: 'Kbps');
    final mbps = kbps / 1000;
    return (
      value: mbps >= 100 ? mbps.round().toString() : mbps.toStringAsFixed(1),
      unit: 'Mbps',
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.value,
    required this.unit,
  });

  final String? label;
  final IconData icon;
  final Color iconColor;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final android = Theme.of(context).platform == TargetPlatform.android;
    final glyph = Icon(icon, size: label == null ? 15 : 17, color: iconColor);
    final number = FittedBox(
      fit: BoxFit.scaleDown,
      child: RichText(
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
        softWrap: false,
        text: TextSpan(
          text: value,
          style: DefaultTextStyle.of(context).style.copyWith(
            fontSize: label == null ? 15 : 21,
            fontWeight: FontWeight.w600,
            // 上传不标绿（R2.7）：数值统一 onSurface。
            color: scheme.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          children: unit.isEmpty
              ? null
              : [
                  // Preserve the spoken space but size it to the 2dp
                  // inline margin instead of the font's space glyph.
                  if (android)
                    const TextSpan(
                      text: ' ',
                      style: TextStyle(fontSize: 0, letterSpacing: 2),
                    ),
                  TextSpan(
                    text: android ? unit : ' $unit',
                    style: TextStyle(
                      fontSize: label == null ? 10 : 12,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: label == null
          ? Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                glyph,
                const SizedBox(width: 6),
                Flexible(child: number),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    glyph,
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label!,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: XbTokens.s2),
                number,
              ],
            ),
    );
  }
}
