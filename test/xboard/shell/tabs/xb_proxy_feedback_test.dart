import 'dart:async';
import 'package:fl_clash/common/proxy.dart';
import 'package:fl_clash/models/models.dart' show ProxyState;
import 'package:fl_clash/providers/state.dart' show proxyStateProvider;
import 'package:fl_clash/xboard/shell/adapters/xb_takeover_adapter.dart';
import 'package:fl_clash/xboard/shell/tabs/home/home_tab.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Proxy implements SystemProxy {
  final calls = <String>[];
  Future<bool> Function() reply = () async => true;
  @override
  Future<bool> start(int port, List<String> bypassDomain, String? pacScript) {
    calls.add('start $port');
    return reply();
  }

  @override
  Future<bool> stop() {
    calls.add('stop');
    return reply();
  }
}

ProxyState _state(bool enabled, [int port = 7890]) => ProxyState(
  isStart: true,
  systemProxy: enabled,
  bassDomain: const [],
  port: port,
);

void main() {
  for (final enable in [true, false]) {
    for (final throws in [true, false]) {
      testWidgets(
        'proxy enable=$enable throws=$throws: show failure and retry latest settings',
        (tester) async {
          final proxy = _Proxy();
          final queue = SystemProxyQueue(proxy);
          if (!enable) await queue.apply(_state(true));
          proxy.reply = () async {
            if (throws) throw StateError('fixture');
            return false;
          };
          await queue.apply(_state(enable));
          final failure = queue.lastFailure;
          expect(
            failure?.result,
            enable
                ? SystemProxyResult.enableFailed
                : SystemProxyResult.disableFailed,
          );
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                xbProxyQueueProvider.overrideWithValue(queue),
                proxyStateProvider.overrideWith((_) => _state(enable, 8080)),
              ],
              child: MaterialApp(
                theme: buildXbTheme(
                  brandColor: Colors.red,
                  brightness: Brightness.light,
                ),
                home: const Scaffold(body: XbProxyFailureNotice()),
              ),
            ),
          );
          expect(find.text(enable ? '系统代理设置未完成' : '系统代理关闭未完成'), findsOneWidget);
          final pending = Completer<bool>();
          proxy.reply = () => pending.future;
          await tester.tap(find.text('重试'));
          await queue.retry(_state(enable));
          await tester.pump();
          expect(
            proxy.calls,
            enable
                ? ['start 7890', 'start 8080']
                : ['start 7890', 'stop', 'stop'],
          );
          pending.complete(true);
          await tester.pump();
          expect(find.text('重试'), findsNothing);
          expect(queue.lastFailure, failure);
          expect(
            queue.result.value,
            enable ? SystemProxyResult.enabled : SystemProxyResult.disabled,
          );
          await queue.close();
        },
      );
    }
  }

  test(
    'a late start failure cannot overwrite a newer stop or retry after close',
    () async {
      final pending = Completer<bool>();
      final proxy = _Proxy()..reply = () => pending.future;
      final queue = SystemProxyQueue(proxy);
      final seen = <SystemProxyResult?>[];
      queue.result.addListener(() => seen.add(queue.result.value));
      final start = queue.apply(_state(true));
      await pumpEventQueue();
      final stop = queue.apply(_state(false));
      proxy.reply = () async => true;
      pending.complete(false);
      await Future.wait([start, stop]);
      expect(seen, isNot(contains(SystemProxyResult.enableFailed)));
      expect(queue.lastFailure, isNull);
      expect(queue.result.value, SystemProxyResult.disabled);
      proxy.reply = () async => false;
      await queue.apply(_state(true));
      await queue.retry(_state(false));
      await queue.close();
      await queue.retry(_state(true));
      expect(proxy.calls, ['start 7890', 'stop', 'start 7890', 'stop']);
    },
  );
}
