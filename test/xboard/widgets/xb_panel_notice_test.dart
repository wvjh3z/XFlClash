import 'dart:async';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/widgets/xb_panel_notice.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const endpoints = [BootstrapEndpoint(url: 'https://panel.invalid')];
  for (final desktop in [false, true]) {
    testWidgets(
      'panel retry coalesces, offline wins, business errors stay separate: $desktop',
      (tester) async {
        final manual = Completer<bool>();
        var calls = 0;
        final race = EndpointRaceController(
          probe: (_) => ++calls == 1 ? Future.value(false) : manual.future,
        );
        final c = ProviderContainer();
        addTearDown(race.dispose);
        addTearDown(c.dispose);
        c.read(injectedRaceControllerProvider.notifier).set(race);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              theme: buildXbTheme(
                brandColor: Colors.blue,
                brightness: Brightness.light,
              ),
              home: Scaffold(
                body: XbPanelNotice(
                  centered: desktop,
                  child: const Text('公告暂未更新'),
                ),
              ),
            ),
          ),
        );
        expect(find.text('公告暂未更新'), findsOneWidget);
        expect(calls, 0);
        await race.raceApi(endpoints);
        await tester.pump();
        expect(find.text('暂时无法连接面板'), findsOneWidget);
        expect(find.text('公告暂未更新'), findsNothing);
        c.read(interfaceUnavailableProvider.notifier).set(true);
        await tester.pump();
        expect(find.textContaining('未检测到网络'), findsOneWidget);
        expect(find.text('重新检测'), findsNothing);
        c.read(interfaceUnavailableProvider.notifier).set(false);
        await tester.pump();
        await tester.tap(find.text('重新检测'));
        await tester.pump();
        expect(find.text('正在检测服务线路'), findsOneWidget);
        await tester.tap(find.text('检测中'));
        expect(calls, 2);
        manual.complete(true);
        await tester.pumpAndSettle();
        expect(find.text('公告暂未更新'), findsOneWidget);
        expect(find.text('暂时无法连接面板'), findsNothing);
        await tester.pump(const Duration(minutes: 10));
        expect(calls, 2);
      },
    );
  }

  testWidgets('failed observation expires without another probe', (
    tester,
  ) async {
    var calls = 0;
    final race = EndpointRaceController(
      probe: (_) async {
        calls++;
        return false;
      },
    );
    addTearDown(race.dispose);
    await race.raceApi(endpoints);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          injectedRaceControllerProvider.overrideWithBuild((_, _) => race),
        ],
        child: const MaterialApp(home: Scaffold(body: XbPanelNotice())),
      ),
    );
    expect(find.text('重新检测'), findsOneWidget);
    await tester.pump(const Duration(minutes: 6));
    expect(find.text('重新检测'), findsNothing);
    expect(calls, 1);
  });
}
