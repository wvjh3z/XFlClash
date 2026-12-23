/// 形态 A 速度适配器（spec `xboard-form-a-ui-revamp` / W2.2 / R2.6·R2.7）。
///
/// **职责（风险②b 收口）**：把 FlClash `trafficsProvider`（最新一帧实时速率）收口成形态 A
/// 速度卡需要的 `({num up, num down})`。Tab 不直接 watch FlClash provider。
///
/// **类型注意（第一轮检查）**：`Traffic.up` / `Traffic.down` 是 `num`（不是 `int`）。
library;

import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 形态 A 实时速率视图（字节/秒；UI 层换算成 Mbps 显示）。
typedef XbTraffic = ({num up, num down});

/// 速度适配器。
class XbTrafficAdapter {
  const XbTrafficAdapter();

  /// 当前实时速率（取 `trafficsProvider` 列表最新一帧，空则 0/0）。
  XbTraffic currentTraffic(WidgetRef ref) => selectTraffic(ref, (value) => value);

  /// Project the last sample without allocating a snapshot of the history.
  T selectTraffic<T>(WidgetRef ref, T Function(XbTraffic) project, {bool listen = true}) {
    final selected = trafficsProvider.select((samples) {
      if (samples.length == 0) return project((up: 0, down: 0));
      final last = samples[samples.length - 1];
      return project((up: last.up, down: last.down));
    });
    return listen ? ref.watch(selected) : ref.read(selected);
  }
}

/// 速度适配器单例 provider（Tab 经此取，测试可 override）。
final xbTrafficAdapterProvider = Provider<XbTrafficAdapter>(
  (ref) => const XbTrafficAdapter(),
);
