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
  for (final tab in ['stay', 'leave', 'return']) {
    testWidgets('kept-alive home owns only its visible recheck: $tab', (
      tester,
    ) async {
      final manual = Completer<bool>();
      final switched = <String>[];
      var calls = 0;
      final race = EndpointRaceController(
        probe: (_) => ++calls == 1 ? Future.value(false) : manual.future,
        onApiSwitch: switched.add,
      );
      addTearDown(race.dispose);
      await race.raceApi(endpoints);
      final home = ValueNotifier(true);
      addTearDown(home.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            injectedRaceControllerProvider.overrideWithBuild((_, _) => race),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: home,
                builder: (_, active, child) =>
                    TickerMode(enabled: active, child: child!),
                child: const XbPanelNotice(),
              ),
            ),
          ),
        ),
      );
      final notice = tester.element(find.byType(XbPanelNotice));
      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(calls, 2);
      if (tab != 'stay') {
        home.value = false;
        await tester.pump();
        if (tab == 'return') {
          home.value = true;
          await tester.pump();
        }
      }
      expect(notice.mounted, isTrue);
      expect(ModalRoute.of(notice)!.isCurrent, isTrue);
      manual.complete(true);
      await tester.pump();
      expect(switched, tab == 'stay' ? [endpoints.single.url] : isEmpty);
      expect(race.currentApiEndpoint, tab == 'stay' ? endpoints.single.url : null);
      expect(race.panelCheck.value?.reachable, tab == 'stay');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final desktop in [false, true]) {
    testWidgets(
      'panel retry coalesces, offline wins, business errors stay separate: $desktop',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 1100 : 320, 800);
        addTearDown(tester.view.reset);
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
              home: const Scaffold(
                body: XbPanelNotice(
                  child: Text('公告暂未更新'),
                ),
              ),
            ),
          ),
        );
        expect(find.text('公告暂未更新'), findsOneWidget);
        expect(calls, 0);
        await race.raceApi(endpoints);
        await tester.pump();
        expect(find.text('面板异常'), findsOneWidget);
        expect(find.text('公告暂未更新'), findsNothing);
        c.read(interfaceUnavailableProvider.notifier).set(true);
        await tester.pump();
        expect(find.textContaining('网络断开'), findsOneWidget);
        expect(find.text('重试'), findsNothing);
        c.read(interfaceUnavailableProvider.notifier).set(false);
        await tester.pump();
        await tester.tap(find.text('重试'));
        await tester.pump();
        expect(find.text('服务线路'), findsOneWidget);
        await tester.tap(find.text('检测中'));
        expect(calls, 2);
        manual.complete(true);
        await tester.pumpAndSettle();
        expect(find.text('公告暂未更新'), findsOneWidget);
        expect(find.text('面板异常'), findsNothing);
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
    expect(find.text('重试'), findsOneWidget);
    await tester.pump(const Duration(minutes: 6));
    expect(find.text('重试'), findsNothing);
    expect(calls, 1);
  });
}
