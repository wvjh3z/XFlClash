import 'dart:async';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/services/xboard_lifecycle_observer.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_connect_adapter.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_layout_adapter.dart';
import 'package:fl_clash/xboard/widgets/xb_panel_notice.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Connected extends XbConnectAdapter {
  @override
  bool isConnected(WidgetRef ref) => true;
}

void main() {
  const endpoints = [BootstrapEndpoint(url: 'https://panel.invalid')];
  const warning = '服务连接异常';
  Widget home(EndpointRaceController race, {ValueNotifier<bool>? shown}) =>
      ProviderScope(
        overrides: [
          injectedRaceControllerProvider.overrideWithBuild((_, _) => race),
          if (shown != null) xbWindowVisibleProvider.overrideWith((ref) {
            void changed() => ref.invalidateSelf();
            shown.addListener(changed);
            ref.onDispose(() => shown.removeListener(changed));
            return shown.value;
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: XbPanelNotice())),
      );

  testWidgets('one transient failure stays silent and only rechecks the panel', (tester) async {
    final hits = <String>[];
    var recoveries = 0;
    final race = EndpointRaceController(
      probe: (url) async {
        hits.add(url);
        return hits.length == 2;
      },
      onVerifiedNetwork: () => recoveries++,
    );
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race));
    race.seedEndpoints(endpoints, [const BootstrapEndpoint(url: 'https://sub.invalid')]);
    race.armNetworkRecovery();
    await race.raceApi(endpoints);
    await tester.pump(const Duration(milliseconds: 4999));
    expect(hits, hasLength(1));
    expect(find.text('重试'), findsNothing);
    expect(race.panelCheck.value?.reachable, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(race.panelCheck.value?.reachable, isTrue);
    expect(find.text(warning), findsNothing);
    await tester.pump(const Duration(minutes: 10));
    expect(hits, [endpoints.single.url, endpoints.single.url]);
    expect(recoveries, 0);
  });

  for (final confirmed in [false, true]) {
    testWidgets('cooldown defers a scheduled probe without consuming it: confirmed=$confirmed', (tester) async {
      var calls = 0, healthy = false;
      final race = EndpointRaceController(probe: (_) async {
        calls++;
        return healthy;
      });
      addTearDown(race.dispose);
      await tester.pumpWidget(home(race));
      await race.raceApi(endpoints);
      if (confirmed) await tester.pump(const Duration(seconds: 5));
      final before = calls;
      final until = tester.binding.clock.now().add(const Duration(seconds: 60));
      race.apiEndpointAvailable = (_) => !tester.binding.clock.now().isBefore(until);
      await tester.pump(const Duration(seconds: 59));
      expect(calls, before);
      expect(race.showPanelWarning, confirmed);
      healthy = true;
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(calls, before + 1);
      expect(race.currentApiEndpoint, endpoints.single.url);
      expect(find.text(warning), findsNothing);
      await tester.pump(const Duration(minutes: 5));
      expect(calls, before + 1);
    });
  }

  for (final initiallyAll in [true, false]) {
    testWidgets('first recovered origin unblocks the waiting pool: all=$initiallyAll', (tester) async {
      const b = BootstrapEndpoint(url: 'https://b.invalid');
      const c = BootstrapEndpoint(url: 'https://c.invalid');
      final hits = <String>[];
      var healthy = false;
      final race = EndpointRaceController(probe: (url) async {
        hits.add(url);
        return healthy && url == b.url;
      });
      addTearDown(race.dispose);
      await tester.pumpWidget(home(race));
      await race.raceApi([...endpoints, b, c]);
      hits.clear();
      race.apiEndpointAvailable = (url) =>
          (!initiallyAll && url == endpoints.single.url) || (healthy && url == b.url);
      await tester.pump(const Duration(seconds: 19));
      expect(hits, [if (!initiallyAll) endpoints.single.url]);
      expect(race.showPanelWarning, isFalse);
      healthy = true;
      await tester.pump(const Duration(seconds: 1));
      expect(race.currentApiEndpoint, b.url);
      expect(hits.where((url) => url == b.url), hasLength(1));
      expect(hits, isNot(contains(c.url)));
    });
  }

  testWidgets('permanent cooldown has a bounded local wait and no network traffic', (tester) async {
    var calls = 0, checks = 0;
    final race = EndpointRaceController(probe: (_) async {
      calls++;
      return false;
    });
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race));
    await race.raceApi(endpoints);
    race.apiEndpointAvailable = (_) {
      checks++;
      return false;
    };
    await tester.pump(const Duration(seconds: 65));
    expect(checks, 13);
    await tester.pump(const Duration(minutes: 10));
    expect(checks, 13);
    expect(calls, 1);
    expect(race.showPanelWarning, isFalse);
  });

  testWidgets('manual takeover covers the deferred VPN tier once and rejects cancelled results', (tester) async {
    const overseas = BootstrapEndpoint(url: 'https://overseas.invalid', region: BootstrapRegion.overseas);
    final hits = <String>[];
    final slow = Completer<bool>(), extra = Completer<bool>();
    var hold = false;
    final race = EndpointRaceController(vpnActive: true, probe: (url) {
      hits.add(url);
      if (!hold) return Future.value(false);
      return url == overseas.url ? slow.future : extra.future;
    });
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race));
    await race.raceApi([overseas, ...endpoints]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    hold = true;
    hits.clear();
    await tester.pump(const Duration(seconds: 30));
    expect(hits, [overseas.url]);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(hits, [overseas.url, endpoints.single.url]);
    await tester.pumpWidget(const SizedBox.shrink());
    slow.complete(false);
    extra.complete(true);
    await tester.pump();
    expect(hits, hasLength(2));
    expect(race.currentApiEndpoint, isNull);
    hold = false;
    await tester.pumpWidget(home(race));
    await tester.pump(const Duration(seconds: 30));
    expect(hits, [overseas.url, endpoints.single.url, overseas.url, endpoints.single.url]);
    expect(race.currentApiEndpoint, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('one tap fills the cooled gap without repeating an in-flight probe', (tester) async {
    const other = BootstrapEndpoint(url: 'https://other.invalid');
    final pending = Completer<bool>();
    final hits = <String>[], confirmed = <String>[];
    var recovered = false;
    final race = EndpointRaceController(probe: (url) {
      hits.add(url);
      if (!recovered) return Future.value(false);
      return url == other.url ? pending.future : Future.value(true);
    });
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race));
    await race.raceApi([...endpoints, other]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    hits.clear();
    recovered = true;
    race.apiEndpointAvailable = (url) => url == other.url;
    race.onManualApiReachable = confirmed.add;
    await tester.pump(const Duration(seconds: 30));
    expect(hits, [other.url]);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(hits, [other.url, endpoints.single.url]);
    expect(confirmed, [endpoints.single.url]);
    expect(race.currentApiEndpoint, endpoints.single.url);
    pending.complete(false);
    await tester.pump();
    expect(find.text(warning), findsNothing);
    expect(race.panelCheck.value?.reachable, isTrue);
  });

  testWidgets('confirmed failure retries at 30, 60 and 120 seconds then stops', (tester) async {
    var calls = 0;
    final race = EndpointRaceController(probe: (_) async {
      calls++;
      return false;
    });
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race));
    await race.raceApi(endpoints);
    await tester.pump();
    expect(find.text('重试'), findsNothing);
    for (final (i, seconds) in [5, 30, 60, 120].indexed) {
      await tester.pump(Duration(seconds: seconds - 1));
      expect(calls, i + 1);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(calls, i + 2);
      expect(find.text(warning), findsOneWidget);
    }
    await tester.pump(const Duration(minutes: 6));
    expect(calls, 5);
    expect(find.text(warning), findsNothing);
  });

  testWidgets('hidden window suspends retries and SDK success clears the episode', (tester) async {
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    var calls = 0;
    final race = EndpointRaceController(probe: (_) async {
      calls++;
      return false;
    });
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race, shown: shown));
    await race.raceApi(endpoints);
    shown.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 40));
    expect(calls, 1);
    shown.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text(warning), findsOneWidget);
    race.acceptRecoveredApi(endpoints.single.url);
    await tester.pump();
    expect(find.text(warning), findsNothing);
    await tester.pump(const Duration(minutes: 5));
    expect(calls, 2);
    await race.raceApi(endpoints);
    await tester.pump();
    expect(find.text(warning), findsNothing);
    race.networkChanged(rerace: false);
    await tester.pump(const Duration(seconds: 10));
    expect(calls, 3);
  });

  testWidgets('manual tap joins a scheduled retry; stale success cannot switch after pool change', (tester) async {
    final pending = Completer<bool>();
    var calls = 0;
    final race = EndpointRaceController(
      probe: (_) => ++calls == 3 ? pending.future : Future.value(false),
    );
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race));
    await race.raceApi(endpoints);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 30));
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(find.text('检测中'), findsOneWidget);
    expect(calls, 3);
    race.seedEndpoints([const BootstrapEndpoint(url: 'https://other.invalid')], []);
    pending.complete(true);
    await tester.pump();
    expect(race.currentApiEndpoint, isNull);
    expect(race.panelCheck.value, isNull);
    await tester.pump(const Duration(minutes: 5));
    expect(calls, 3);
  });

  testWidgets('background during silent overseas check prevents fallback, resumed race takes over', (tester) async {
    final pending = Completer<bool>();
    final hits = <String>[];
    final race = EndpointRaceController(vpnActive: true, probe: (url) {
      hits.add(url);
      return hits.length == 3 ? pending.future : Future.value(hits.length >= 4);
    });
    final observer = XboardLifecycleObserver(raceController: race);
    addTearDown(observer.dispose);
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race));
    const overseas = BootstrapEndpoint(url: 'https://overseas.invalid', region: BootstrapRegion.overseas);
    await race.raceApi([overseas, ...endpoints]);
    await tester.pump(const Duration(seconds: 5));
    expect(hits, [overseas.url, endpoints.single.url, overseas.url]);
    observer.didChangeAppLifecycleState(AppLifecycleState.paused);
    pending.complete(false);
    await tester.pump(const Duration(minutes: 1));
    expect(hits, hasLength(3));
    expect(find.text(warning), findsNothing);
    observer.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 1));
    expect(hits, hasLength(4));
    expect(race.currentApiEndpoint, overseas.url);
    expect(find.text(warning), findsNothing);
  });

  testWidgets('new ordinary probe owns the silent deadline; partial cooldown cannot confirm failure', (tester) async {
    final pending = Completer<bool>();
    var calls = 0;
    final race = EndpointRaceController(probe: (_) => ++calls == 2 ? pending.future : Future.value(false));
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race));
    await race.raceApi(endpoints);
    final next = race.raceApi(endpoints);
    await tester.pump(const Duration(seconds: 8));
    expect(calls, 2);
    race.apiEndpointAvailable = (_) => false;
    pending.complete(false);
    await next;
    await tester.pump(const Duration(seconds: 10));
    expect(find.text(warning), findsNothing);
    expect(calls, 2);
  });

  testWidgets('repeated navigation cannot renew interrupted probe budget', (tester) async {
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    final pending = <Completer<bool>>[];
    var calls = 0;
    final race = EndpointRaceController(probe: (_) {
      if (++calls == 1) return Future.value(false);
      final response = Completer<bool>();
      pending.add(response);
      return response.future;
    });
    addTearDown(race.dispose);
    await tester.pumpWidget(home(race, shown: shown));
    await race.raceApi(endpoints);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 5));
      expect(pending, hasLength(i + 1));
      shown.value = false;
      await tester.pump();
      pending.last.complete(true);
      await tester.pump();
      shown.value = true;
      await tester.pump();
    }
    await tester.pump(const Duration(minutes: 2));
    expect(calls, 5);
    expect(race.currentApiEndpoint, isNull);
    expect(find.text(warning), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('orange warning and connection detail: $brightness', (tester) async {
      final race = EndpointRaceController(probe: (_) async => false);
      addTearDown(race.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          injectedRaceControllerProvider.overrideWithBuild((_, _) => race),
          xbConnectAdapterProvider.overrideWithValue(_Connected()),
        ],
        child: MaterialApp(
          theme: buildXbTheme(brandColor: Colors.red, brightness: brightness),
          home: const Scaffold(body: XbPanelNotice()),
        ),
      ));
      await race.raceApi(endpoints);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      final tokens = XbTokens.of(tester.element(find.text(warning)));
      expect(tester.widget<Text>(find.text(warning)).style?.color, tokens.ipWarningInk);
      expect(tester.widget<Text>(find.text('重试')).style?.color, tokens.ipWarningInk);
      expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, contains('当前代理仍处于连接状态'));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final tab in ['stay', 'leave', 'return']) {
    testWidgets('kept-alive home owns only its visible recheck: $tab', (
      tester,
    ) async {
      final manual = Completer<bool>();
      final switched = <String>[];
      var calls = 0;
      final race = EndpointRaceController(
        probe: (_) => ++calls <= 2 ? Future.value(false) : manual.future,
        onApiSwitch: switched.add,
      );
      addTearDown(race.dispose);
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
      await race.raceApi(endpoints);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(calls, 3);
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
          probe: (_) => ++calls <= 2 ? Future.value(false) : manual.future,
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
        expect(find.text('公告暂未更新'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pump();
        expect(find.text(warning), findsOneWidget);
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
        expect(calls, 3);
        manual.complete(true);
        await tester.pumpAndSettle();
        expect(find.text('公告暂未更新'), findsOneWidget);
        expect(find.text(warning), findsNothing);
        await tester.pump(const Duration(minutes: 10));
        expect(calls, 3);
      },
    );
  }

  testWidgets('manual failure gives immediate feedback and hidden tabs do not poll', (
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
    race.seedEndpoints(endpoints, []);
    await race.recheckApi(current: () => true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          injectedRaceControllerProvider.overrideWithBuild((_, _) => race),
        ],
        child: const MaterialApp(home: Scaffold(body: TickerMode(enabled: false, child: XbPanelNotice()))),
      ),
    );
    expect(find.text('重试'), findsOneWidget);
    await tester.pump(const Duration(minutes: 6));
    expect(find.text('重试'), findsNothing);
    expect(calls, 1);
  });
}
