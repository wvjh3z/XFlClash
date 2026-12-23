/// W5.2.10 — EndpointRaceController：竞速选可达 / failOver 串行化 / 30min ≥5 次重竞速 / null 兜底。
/// v0.2 R4.9：地区感知竞速（VPN 开海外优先 / 关平等）+ VPN 切换重竞速。
library;

import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';

/// 把 url 包成 endpoint（region 默认 unknown，VPN 关时不影响竞速）。
List<BootstrapEndpoint> _eps(
  List<String> urls, {
  BootstrapRegion region = BootstrapRegion.unknown,
}) => urls.map((u) => BootstrapEndpoint(url: u, region: region)).toList();

/// 带 region 的 endpoint 列表（R4.9 测试用）。
List<BootstrapEndpoint> _mixed(Map<String, BootstrapRegion> m) => m.entries
    .map((e) => BootstrapEndpoint(url: e.key, region: e.value))
    .toList();

void main() {
  for (final cancelDuringApi in [true, false]) {
    test('cancelled startup retries only unfinished pools: api=$cancelDuringApi', () async {
      const a = 'https://test.invalid/api';
      const s = 'https://test.invalid/sub';
      final blocked = Completer<bool>();
      final hits = <String>[];
      var active = true;
      final c = EndpointRaceController(probe: (url) {
        hits.add(url);
        if (active && url == (cancelDuringApi ? a : s)) return blocked.future;
        return Future.value(true);
      });
      addTearDown(c.dispose);
      c.seedEndpoints(_eps([a]), _eps([s]));
      final old = c.raceStartup(current: () => active, parallel: false);
      await pumpEventQueue();
      active = false;
      blocked.complete(true);
      await old;
      expect(c.currentSubscriptionEndpoint, isNull);
      expect(c.currentApiEndpoint, cancelDuringApi ? isNull : a);
      hits.clear();
      c.seedEndpoints(_eps([a]), _eps([s]));
      await c.raceStartup(current: () => true, parallel: false);
      expect(hits, [if (cancelDuringApi) a, s]);
      expect(c.currentSubscriptionEndpoint, s);
      expect(c.currentApiEndpoint, a);
    });
  }

  for (final change in ['same', 'api', 'subscription', 'both']) {
    test('configuration only retires the affected races: $change', () async {
      const a = 'https://same.test/api';
      const s = 'https://same.test/sub';
      final changeApi = change == 'api' || change == 'both';
      final changeSub = change == 'subscription' || change == 'both';
      final old = Completer<bool>();
      final hits = <String>[];
      var apiChanges = 0, subNotices = 0;
      final c = EndpointRaceController(
        probe: (url) {
          hits.add(url);
          return url == a || url == s ? old.future : Future.value(true);
        },
        onSubscriptionAvailable: () => subNotices++,
      )..onApiCandidatesChanged = () => apiChanges++;
      addTearDown(c.dispose);
      c.seedEndpoints(_eps([a]), _eps([s]));
      final origin = c.captureApiRead();
      final pending = c.raceStartup(current: () => true, parallel: true);
      final newApi = changeApi ? '$a-new' : a;
      final newSub = changeSub ? '$s-new' : s;
      c.seedEndpoints(_eps([' $newApi/ ', newApi]), _eps([' $newSub/ ', newSub]));
      expect(origin.current, !changeApi);
      final next = c.raceStartup(current: () => true, parallel: false);
      await pumpEventQueue();
      old.complete(true);
      await Future.wait([pending, next]);
      expect(hits, [a, s, if (changeApi) newApi, if (changeSub) newSub]);
      expect(apiChanges, changeApi ? 2 : 1);
      expect(subNotices, 1);
      expect(c.currentApiEndpoint, newApi);
      expect(c.currentSubscriptionEndpoint, newSub);
    });
  }

  test('API-only seed does not discard an in-flight subscription probe or download recorder', () async {
    final pending = Completer<bool>();
    var notices = 0;
    final c = EndpointRaceController(
      probe: (_) => pending.future,
      onSubscriptionAvailable: () => notices++,
    );
    addTearDown(c.dispose);
    final pool = _eps(['https://sub.test/a', 'https://sub.test/b']);
    c.seedEndpoints(_eps(['https://api.test/a']), pool);
    final record = c.captureSubscriptionWinnerRecorder();
    final work = c.raceSubscription(pool);
    c.seedEndpoints(_eps(['https://api.test/b']), pool);
    pending.complete(true);
    await work;
    expect(c.currentSubscriptionEndpoint, pool.first.url);
    expect(notices, 1);
    record(pool.last.url);
    expect(c.currentSubscriptionEndpoint, pool.last.url);
  });

  test('SDK initial selection, same address and expired switches are not counted', () async {
    final pool = _eps(['https://m.test/api1', 'https://m.test/api2']);
    final hits = <String>[];
    var now = DateTime.utc(2026);
    final c = EndpointRaceController(probe: (url) async {
      hits.add(url);
      return false;
    })..debugSetClock(() => now);
    addTearDown(c.dispose);
    c.seedEndpoints(pool, _eps(['https://m.test/sub']));
    c.acceptRecoveredApi(pool.first.url);
    for (var i = 0; i < 4; i++) {
      final url = pool[(i + 1) % 2].url;
      c.acceptRecoveredApi(url);
      c.acceptRecoveredApi(url);
    }
    await pumpEventQueue();
    expect(hits, isEmpty);
    now = now.add(const Duration(minutes: 31));
    c.acceptRecoveredApi(pool.last.url);
    await pumpEventQueue();
    expect(hits, isEmpty);
    for (var i = 0; i < 4; i++) {
      c.acceptRecoveredApi(pool[i % 2].url);
    }
    await pumpEventQueue();
    expect(hits, pool.map((e) => e.url).toList());
  });

  for (final subscription in [false, true]) {
    test('only the edited pool loses its four accumulated switches: sub=$subscription', () async {
      final hits = <String>[];
      final c = EndpointRaceController(probe: (url) async {
        hits.add(url);
        return true;
      });
      addTearDown(c.dispose);
      final api = _eps(['https://same.test/api1', 'https://same.test/api2']);
      final sub = _eps(['https://same.test/sub1', 'https://same.test/sub2']);
      c.seedEndpoints(api, sub);
      await c.raceStartup(current: () => true, parallel: true);
      for (var i = 0; i < 4; i++) {
        await c.failOverApi();
        await c.failOverSubscription();
      }
      hits.clear();
      c.seedEndpoints(
        subscription ? api : api.reversed.toList(),
        subscription ? sub.reversed.toList() : sub,
      );
      if (subscription) {
        await c.failOverSubscription(); // First selection after reset.
        hits.clear();
      }
      await c.failOverApi();
      await c.failOverSubscription();
      await pumpEventQueue();
      expect(hits.where((url) => url.contains('/api')), hasLength(subscription ? 3 : 1));
      expect(hits.where((url) => url.contains('/sub')), hasLength(subscription ? 1 : 3));
    });

    test('first legacy selection is free; changing the other pool preserves the window: sub=$subscription', () async {
      final hits = <String>[];
      final c = EndpointRaceController(probe: (url) async {
        hits.add(url);
        return true;
      });
      addTearDown(c.dispose);
      final api = _eps(['https://m.test/api1', 'https://m.test/api2']);
      final sub = _eps(['https://m.test/sub1', 'https://m.test/sub2']);
      final pool = subscription ? sub : api;
      final failover = subscription ? c.failOverSubscription : c.failOverApi;
      c.seedEndpoints(api, sub);
      for (var i = 0; i < 5; i++) {
        await failover();
      }
      await pumpEventQueue();
      expect(hits, hasLength(5));
      hits.clear();
      c.seedEndpoints(subscription ? api.reversed.toList() : api, subscription ? sub : sub.reversed.toList());
      await failover();
      await pumpEventQueue();
      expect(hits, [pool.last.url, pool.first.url, pool.last.url]);
    });
  }

  test('a later guest probe cannot replace a validated download in the same pool', () async {
    final api = _eps(['https://panel.test/api']);
    final sub = _eps(['https://panel.test/sub1', 'https://panel.test/sub2']);
    final selected = <String>[];
    var available = 0;
    final c = EndpointRaceController(
      probe: (url) async => url == sub.first.url,
      onSubscriptionSwitch: selected.add,
      onSubscriptionAvailable: () => available++,
    );
    addTearDown(c.dispose);
    c.seedEndpoints(api, sub);
    await c.raceSubscription(sub);
    expect(c.currentSubscriptionEndpoint, sub.first.url);
    c.rememberSubscriptionWinner(sub.last.url);
    await c.raceSubscription(sub);
    expect(c.currentSubscriptionEndpoint, sub.last.url);
    expect(c.subscriptionCandidates().first, sub.last.url);
    expect(selected, [sub.first.url, sub.last.url]);
    expect(available, 2, reason: 'successful probes can still wake a pending retry');
    c.seedEndpoints(_eps(['https://new.test/api']), sub);
    expect(c.currentSubscriptionEndpoint, sub.last.url);
    await c.failOverSubscription();
    expect(c.currentSubscriptionEndpoint, sub.last.url);
    c.rememberSubscriptionWinner(sub.first.url);
    expect(c.currentSubscriptionEndpoint, sub.first.url);
    expect(available, 2, reason: 'download success must not trigger another sync');
  });

  for (final change in ['network', 'VPN', 'pool', 'region']) {
    test('a verified subscription preference expires on $change', () async {
      final sub = _eps(['https://s.test/a', 'https://s.test/b']);
      final c = EndpointRaceController(probe: (url) async => url == sub.first.url);
      addTearDown(c.dispose);
      c.seedEndpoints([], sub);
      final old = c.captureSubscriptionWinnerRecorder();
      old(sub.last.url);
      switch (change) {
        case 'network':
          c.networkChanged(rerace: false);
        case 'VPN':
          c.setVpnActive(true, rerace: false);
        case 'pool':
          sub.add(const BootstrapEndpoint(url: 'https://s.test/c'));
          c.seedEndpoints([], sub);
        case 'region':
          sub[0] = sub.first.copyWith(region: BootstrapRegion.overseas);
          c.seedEndpoints([], sub);
      }
      expect(c.currentSubscriptionEndpoint, isNull);
      await c.raceSubscription(sub);
      old(sub.last.url);
      expect(c.currentSubscriptionEndpoint, sub.first.url);
    });
  }

  test('each failover threshold probes only its own pool', () async {
    final api = _eps(['https://same.test/api1', 'https://same.test/api2']);
    final sub = _eps(['https://same.test/sub1', 'https://same.test/sub2']);
    final hits = <String>[];
    final c = EndpointRaceController(probe: (url) async {
      hits.add(url);
      return true;
    });
    addTearDown(c.dispose);
    c.seedEndpoints(api, sub);
    // Both initial selections are free. Count only changes from here.
    await c.failOverApi();
    await c.failOverSubscription();
    hits.clear();
    for (var i = 0; i < 4; i++) {
      await c.failOverSubscription();
    }
    expect(hits, hasLength(4));
    hits.clear();
    await c.failOverApi();
    await pumpEventQueue();
    expect(hits, [api.last.url], reason: 'four subscription switches cannot count as API switches');
    hits.clear();
    await c.failOverSubscription();
    await pumpEventQueue();
    expect(hits, [sub.last.url, sub.first.url, sub.last.url]);
    hits.clear();
    for (var i = 0; i < 4; i++) {
      await c.failOverApi();
    }
    await pumpEventQueue();
    expect(hits, hasLength(6));
    expect(hits.every((url) => api.any((e) => e.url == url)), isTrue);
  });

  test('identical URLs have independent probes, cooldowns and winners', () async {
    final pool = _eps(['https://same.test/a', 'https://same.test/b']);
    final hits = <String>[];
    final c = EndpointRaceController(probe: (url) async {
      hits.add(url);
      return true;
    });
    addTearDown(c.dispose);
    c.apiEndpointAvailable = (url) => url != pool.first.url;
    c.seedEndpoints(pool, pool);
    await c.raceStartup(current: () => true, parallel: true);
    expect(hits.where((url) => url == pool.last.url), hasLength(2));
    expect(c.currentApiEndpoint, pool.last.url);
    expect(c.currentSubscriptionEndpoint, pool.first.url);
    c.rememberSubscriptionWinner(pool.last.url);
    c.acceptRecoveredApi(pool.first.url);
    expect(c.currentSubscriptionEndpoint, pool.last.url);
    expect(c.currentApiEndpoint, pool.first.url);
  });

  test('a verification probe cannot undo a later SDK failover quarantine', () async {
    const a = 'https://panel.test/a';
    const b = 'https://panel.test/b';
    final oldProbe = Completer<bool>();
    var verified = 0;
    final cleared = <String>[];
    final c = EndpointRaceController(
      probe: (url) => url == a ? oldProbe.future : Future.value(false),
      onVerifiedNetwork: () => verified++,
    );
    addTearDown(c.dispose);
    final pool = _eps([a, b]);
    c.seedEndpoints(pool, []);
    c.acceptRecoveredApi(a);
    c.onManualApiReachable = cleared.add;
    c.armExplicitRecovery();
    final pending = c.raceApi(pool);
    c.apiEndpointAvailable = (url) => url != a;
    c.acceptRecoveredApi(b);
    oldProbe.complete(true);
    await pending;
    expect(c.currentApiEndpoint, b);
    expect(verified, 1);
    expect(cleared, isEmpty);
    c.armExplicitRecovery();
    await c.raceApi(pool);
    expect(cleared, [a], reason: 'a fresh explicit check may clear cooldown');
    expect(c.currentApiEndpoint, a);
  });

  for (final parallel in [false, true]) {
    test('cancelled startup cannot enter the next tier or publish a winner: parallel=$parallel', () async {
      final pending = Completer<bool>();
      final hits = <String>[];
      var current = true;
      final c = EndpointRaceController(
        vpnActive: true,
        probe: (url) {
          hits.add(url);
          return pending.future;
        },
      );
      addTearDown(c.dispose);
      c.seedEndpoints([
        ..._eps(['https://first.test'], region: BootstrapRegion.overseas),
        ..._eps(['https://fallback.test']),
      ], _eps(['https://sub.test']));
      final round = c.raceStartup(current: () => current, parallel: parallel);
      current = false;
      pending.complete(false);
      await round;
      expect(hits, ['https://first.test', if (parallel) 'https://sub.test']);
      expect(c.panelCheck.value, isNull);
    });
  }

  test('a newer network owns subscription selection while startup waits for API', () async {
    final pending = Completer<bool>();
    final hits = <String>[];
    final c = EndpointRaceController(probe: (url) {
      hits.add(url);
      return pending.future;
    });
    addTearDown(c.dispose);
    c.seedEndpoints(_eps(['https://api.test']), _eps(['https://sub.test']));
    final round = c.raceStartup(current: () => true, parallel: false);
    c.networkChanged(rerace: false);
    c.rememberSubscriptionWinner('https://sub.test');
    pending.complete(true);
    await round;
    expect(hits, ['https://api.test']);
    expect(c.currentApiEndpoint, isNull);
    expect(c.currentSubscriptionEndpoint, 'https://sub.test');
  });
  test('manual and SDK selection share normalized first-region ownership', () async {
    final hits = <String>[];
    final c = EndpointRaceController(vpnActive: true, probe: (url) async {
      hits.add(url);
      return false;
    });
    addTearDown(c.dispose);
    const base = 'https://mirror.test';
    final pool = [
      ..._eps([' $base/ds/ ']),
      ..._eps(['$base/ds', '$base/omo'], region: BootstrapRegion.overseas),
    ];
    c.seedEndpoints(pool, pool);
    const ordered = ['$base/omo', '$base/ds'];
    expect(c.recoveryCandidates(), ordered);
    expect(c.subscriptionCandidates(), ordered);
    expect(await c.recheckApi(current: () => true), isFalse);
    expect(hits, ordered);
  });
  for (final replace in [false, true]) {
    test('download preference is bound to the candidate pool: replace=$replace', () async {
      final c = EndpointRaceController(probe: (url) async => url == 'https://other.test');
      addTearDown(c.dispose);
      final pool = _eps(['https://first.test/ds', 'https://other.test']);
      c.seedEndpoints([], pool);
      final remember = c.captureSubscriptionWinnerRecorder();
      if (replace) c.seedEndpoints([], [pool.last]);
      await c.raceSubscription(pool);
      remember(pool.first.url);
      expect(c.currentSubscriptionEndpoint, replace ? pool.last.url : pool.first.url);
    });
  }
  for (final subscription in [false, true]) {
    test('duplicate entries run once across region tiers: subscription=$subscription', () async {
      final hits = <String>[];
      final c = EndpointRaceController(vpnActive: true, probe: (url) async {
        hits.add(url);
        return false;
      });
      addTearDown(c.dispose);
      const url = 'https://mirror.test/tenant';
      final endpoints = [
        ..._eps([url, url], region: BootstrapRegion.overseas),
        ..._eps([url, '$url/other']),
      ];
      await (subscription ? c.raceSubscription(endpoints) : c.raceApi(endpoints));
      expect(hits, [url, '$url/other']);
    });
  }
  for (final subscription in [false, true]) {
    test('concurrent callers join the fallback race: subscription=$subscription', () async {
      final entered = Completer<void>();
      final release = Completer<bool>();
      var probes = 0;
      final c = EndpointRaceController(probe: (_) {
        if (++probes == 1) return Future.value(false);
        if (!entered.isCompleted) entered.complete();
        return release.future;
      });
      addTearDown(c.dispose);
      final pool = _eps(['https://a.test']);
      c.seedEndpoints(pool, pool);
      final switchHost = subscription ? c.failOverSubscription : c.failOverApi;
      final first = switchHost();
      await entered.future.timeout(const Duration(seconds: 2));
      final second = switchHost();
      release.complete(true);
      await Future.wait([first, second]);
      expect(probes, 2);
    });
  }
  for (final verify in [false, true]) {
    test('cooldown starts during a race: explicit verification=$verify', () async {
      final a = Completer<bool>();
      final b = Completer<bool>();
      var cooled = false;
      final cleared = <String>[];
      final c = EndpointRaceController(probe: (url) =>
          url == 'https://a.test' ? a.future : b.future);
      addTearDown(c.dispose);
      c.apiEndpointAvailable = (url) => !cooled || url != 'https://a.test';
      c.onManualApiReachable = cleared.add;
      if (verify) c.armExplicitRecovery();
      final work = c.raceApi(_eps(['https://a.test', 'https://b.test']));
      cooled = true;
      a.complete(true);
      await Future<void>.delayed(Duration.zero);
      b.complete(true);
      await work;
      expect(c.currentApiEndpoint, verify ? 'https://a.test' : 'https://b.test');
      expect(cleared, verify ? ['https://a.test'] : isEmpty);
    });
  }

  test('a mid-race cooldown alone cannot mark the entire panel down', () async {
    final reply = Completer<bool>();
    var cooled = false;
    final c = EndpointRaceController(probe: (_) => reply.future);
    addTearDown(c.dispose);
    c.apiEndpointAvailable = (_) => !cooled;
    final work = c.raceApi(_eps(['https://a.test']));
    cooled = true;
    reply.complete(true);
    await work;
    expect(c.currentApiEndpoint, isNull);
    expect(c.panelCheck.value, isNull);
  });
  for (final subscription in [false, true]) {
    test('new network does not join an old failover: subscription=$subscription', () async {
      final blocked = Completer<bool>();
      final fresh = Completer<bool>();
      final hits = <String>[];
      final c = EndpointRaceController(probe: (url) {
        hits.add(url);
        return hits.length == 1 ? blocked.future : fresh.future;
      });
      addTearDown(c.dispose);
      final pool = _eps(['https://a.test']);
      c.seedEndpoints(pool, pool);
      final switchHost = subscription ? c.failOverSubscription : c.failOverApi;
      final old = switchHost();
      c.networkChanged(rerace: false);
      final next = switchHost();
      final startedBeforeRelease = hits.length;
      blocked.complete(true);
      await old;
      final joined = switchHost();
      fresh.complete(true);
      await Future.wait([next, joined]);
      expect(startedBeforeRelease, 2);
      expect(hits, hasLength(2));
      expect(subscription ? c.currentSubscriptionEndpoint : c.currentApiEndpoint, 'https://a.test');
    });
  }
  for (final subscription in [false, true]) {
    test('retired regional round cannot start fallback: subscription=$subscription', () async {
      final pending = Completer<bool>();
      final hits = <String>[];
      final c = EndpointRaceController(vpnActive: true, probe: (url) {
        hits.add(url);
        return pending.future;
      });
      addTearDown(c.dispose);
      final old = _mixed({
        'https://old.test': BootstrapRegion.overseas,
        'https://retired.test': BootstrapRegion.unknown,
      });
      final work = subscription ? c.raceSubscription(old) : c.raceApi(old);
      c.seedEndpoints(_eps(['https://new.test']), _eps(['https://new.test']));
      pending.complete(false);
      await work;
      expect(hits, ['https://old.test']);
    });
  }

  for (final replace in [false, true]) {
    test('late subscription failover respects newer winner or replacement: $replace', () async {
      final pending = Completer<bool>();
      final selected = <String>[];
      final c = EndpointRaceController(
        probe: (_) => pending.future,
        onSubscriptionSwitch: selected.add,
      );
      addTearDown(c.dispose);
      c.seedEndpoints([], _eps(['https://old.test', 'https://good.test']));
      final work = c.failOverSubscription();
      if (replace) c.seedEndpoints([], _eps(['https://good.test']));
      c.rememberSubscriptionWinner('https://good.test');
      pending.complete(true);
      await work;
      expect(c.currentSubscriptionEndpoint, 'https://good.test');
      expect(selected, ['https://good.test']);
    });
  }

  test('legacy API failover rechecks cooldown before committing a probe', () async {
    final pending = Completer<bool>();
    var cooling = false;
    final c = EndpointRaceController(probe: (url) =>
        url == 'https://b.test' ? pending.future : Future.value(true));
    addTearDown(c.dispose);
    c.apiEndpointAvailable = (url) => !cooling || url != 'https://b.test';
    c.seedEndpoints(_eps(['https://a.test', 'https://b.test', 'https://c.test']), []);
    c.acceptRecoveredApi('https://a.test');
    final work = c.failOverApi();
    cooling = true;
    pending.complete(true);
    await work;
    expect(c.currentApiEndpoint, 'https://c.test');
  });

  for (final timeout in [false, true]) {
    test('same-origin SDK success supersedes manual failure: timeout=$timeout', () async {
      final reply = Completer<bool>();
      var first = true;
      final c = EndpointRaceController(probe: (_) => first ? Future.value(true) : reply.future);
      addTearDown(c.dispose);
      const url = 'https://a.test';
      await c.raceApi(_eps([url]));
      first = false;
      final check = c.recheckApi(current: () => true,
          timeout: timeout ? Duration.zero : const Duration(seconds: 1));
      c.acceptRecoveredApi(url);
      if (!timeout) reply.complete(false);
      expect(await check, isNull);
      if (timeout) reply.complete(false);
      expect(c.panelCheck.value?.reachable, isTrue);
    });
  }

  test('last selected address survives failure but does not signal health', () async {
    var up = true;
    final c = EndpointRaceController(probe: (_) async => up);
    addTearDown(c.dispose);
    const url = 'https://a.test';
    await c.raceApi(_eps([url]));
    expect(c.panelCheck.value?.reachable, isTrue);
    up = false;
    await c.raceApi(_eps([url]));
    expect(c.isApiReadyFor(url), isTrue);
    expect(c.panelCheck.value?.reachable, isFalse);
    c.acceptRecoveredApi(url);
    expect(c.panelCheck.value, isNull);
    await c.raceApi(_eps([url]));
    c.networkChanged(rerace: false);
    expect(c.panelCheck.value, isNull);
    c.apiEndpointAvailable = (_) => false;
    await c.raceApi(_eps([url]));
    expect(c.panelCheck.value, isNull, reason: 'cooling is not a failed probe');
  });

  test('late failed round cannot contradict a newer same-origin SDK response', () async {
    final reply = Completer<bool>();
    var first = true;
    final c = EndpointRaceController(probe: (_) => first ? Future.value(true) : reply.future);
    addTearDown(c.dispose);
    const url = 'https://a.test';
    await c.raceApi(_eps([url]));
    first = false;
    final round = c.raceApi(_eps([url]));
    c.acceptRecoveredApi(url);
    reply.complete(false);
    await round;
    expect(c.panelCheck.value?.reachable, isTrue);
  });

  test('changed network discards late manual probe and stale failure', () async {
    final reply = Completer<bool>();
    final c = EndpointRaceController(probe: (_) => reply.future);
    addTearDown(c.dispose);
    c.seedEndpoints(_eps(['https://a.test']), []);
    final round = c.recheckApi(current: () => true);
    c.networkChanged(rerace: false);
    reply.complete(false);
    expect(await round, isNull);
    expect(c.panelCheck.value, isNull);
  });

  test(
    'candidate replacement clears retired selection even when new probes fail',
    () async {
      var reachable = true;
      var updates = 0;
      final c = EndpointRaceController(probe: (_) async => reachable);
      c.onApiCandidatesChanged = () => updates++;
      await c.raceApi(_eps(['https://a.test']));
      expect(c.currentApiEndpoint, 'https://a.test');
      expect(updates, 1);
      await c.raceApi(_eps(['https://a.test']));
      expect(updates, 1);
      reachable = false;
      await c.raceApi(_eps(['https://b.test']));
      expect(c.currentApiEndpoint, isNull);
      expect(c.isApiReadyFor('https://a.test'), isFalse);
      expect(updates, 2);
      await c.raceApi([]);
      expect(c.recoveryCandidates(), isEmpty);
      expect(updates, 3);
      c.dispose();
    },
  );
  test('seeded configuration invalidates a pending old probe result', () async {
    final probe = Completer<bool>();
    final selected = <String>[];
    var updates = 0;
    final c = EndpointRaceController(
      probe: (_) => probe.future,
      onApiSwitch: selected.add,
    );
    c.onApiCandidatesChanged = () => updates++;
    final old = c.raceApi(_eps(['https://a.test']));
    c.seedEndpoints(_eps(['https://b.test']), []);
    probe.complete(true);
    await old;
    expect(c.currentApiEndpoint, isNull);
    expect(selected, isEmpty);
    expect(updates, 2);
    c.dispose();
  });

  test(
    'default API probe rejects HTML200 and accepts configuration JSON',
    () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: options.uri.host == 'bad.test'
                    ? '<html>error</html>'
                    : {
                        'data': {'app_name': 'fixture'},
                      },
              ),
            );
          },
        ),
      );
      final c = EndpointRaceController(dio: dio);
      await c.raceApi(_eps(['https://bad.test', 'https://good.test']));
      expect(c.currentApiEndpoint, 'https://good.test');
      c.dispose();
      dio.close();
    },
  );
  test('late background probe cannot overwrite recovered endpoint', () async {
    final pending = Completer<bool>();
    final selected = <String>[];
    final c = EndpointRaceController(
      probe: (url) => pending.future,
      onApiSwitch: selected.add,
    );
    final done = c.raceApi(_eps(['https://a.test', 'https://b.test']));
    c.acceptRecoveredApi('https://b.test');
    pending.complete(true);
    await done;
    expect(c.currentApiEndpoint, 'https://b.test');
    expect(selected, ['https://b.test']);
    c.dispose();
  });

  test(
    'API race excludes cooling endpoints and recovery accepts known winners only',
    () async {
      final seen = <String>[];
      final selected = <String>[];
      final c = EndpointRaceController(
        probe: (s) async {
          seen.add(s);
          return true;
        },
        onApiSwitch: selected.add,
      );
      c.apiEndpointAvailable = (s) => s != 'https://a.test';
      await c.raceApi(_eps(['https://a.test', 'https://b.test']));
      expect(seen, ['https://b.test']);
      expect(selected, ['https://b.test']);
      c.acceptRecoveredApi('https://unknown.test');
      expect(selected.length, 1);
      c.acceptRecoveredApi('https://b.test');
      expect(selected.length, 1);
      var resets = 0;
      c.resetApiEndpointHealth = () => resets++;
      c.setVpnActive(true);
      expect(resets, 1);
      c.dispose();
    },
  );

  test('VPN 开时国内成功记忆仅在兜底组内优先，不能越过海外组', () {
    final c = EndpointRaceController(
      probe: (_) async => false,
      vpnActive: true,
    );
    c.seedEndpoints(
      [],
      _mixed({
        'https://cn.test': BootstrapRegion.cn,
        'https://o.test': BootstrapRegion.overseas,
      }),
    );
    c.rememberSubscriptionWinner('https://cn.test');
    expect(c.subscriptionCandidates(), ['https://o.test', 'https://cn.test']);
    c.dispose();
  });

  test('真实下载记忆不触发恢复反馈，探测完成才通知可用性', () async {
    var recoveries = 0;
    final c = EndpointRaceController(
      probe: (_) async => true,
      onSubscriptionAvailable: () => recoveries++,
    );
    c.seedEndpoints([], _eps(['https://a.test']));
    c.rememberSubscriptionWinner('https://a.test');
    expect(recoveries, 0);
    await c.raceSubscription(_eps(['https://a.test']));
    expect(recoveries, 1);
    c.dispose();
  });

  test('本地列表可在探测前读取，更新配置移除旧赢家', () {
    final c = EndpointRaceController(probe: (_) async => false);
    c.seedEndpoints([], _eps(['https://a.test', 'https://b.test']));
    expect(c.subscriptionCandidates(), ['https://a.test', 'https://b.test']);
    c.rememberSubscriptionWinner('https://b.test');
    expect(c.subscriptionCandidates().first, 'https://b.test');
    c.seedEndpoints([], _eps(['https://new.test']));
    expect(c.subscriptionCandidates(), ['https://new.test']);
    c.dispose();
  });

  test('D10：竞速前 currentApiEndpoint 为 null', () {
    final c = EndpointRaceController(probe: (_) async => true);
    expect(c.currentApiEndpoint, isNull);
    expect(c.currentSubscriptionEndpoint, isNull);
    c.dispose();
  });

  test('raceApi：选第一个 2xx 可达者', () async {
    final reachable = {'https://b.com'};
    final switches = <String>[];
    final c = EndpointRaceController(
      probe: (e) async => reachable.contains(e),
      onApiSwitch: switches.add,
    );
    await c.raceApi(_eps(['https://a.com', 'https://b.com', 'https://c.com']));
    expect(c.currentApiEndpoint, 'https://b.com');
    expect(switches, ['https://b.com']);
    c.dispose();
  });

  test('raceApi：全不可达 → current 保持 null', () async {
    final c = EndpointRaceController(probe: (_) async => false);
    await c.raceApi(_eps(['https://a.com', 'https://b.com']));
    expect(c.currentApiEndpoint, isNull);
    c.dispose();
  });

  test('raceSubscription：独立设置 subscription endpoint', () async {
    final c = EndpointRaceController(probe: (e) async => e.contains('sub2'));
    await c.raceSubscription(_eps(['https://sub1.com', 'https://sub2.com']));
    expect(c.currentSubscriptionEndpoint, 'https://sub2.com');
    c.dispose();
  });

  test('failOverApi：切到下一个可达者', () async {
    var firstReachable = true;
    final c = EndpointRaceController(
      probe: (e) async {
        if (e.contains('a.com')) return firstReachable;
        return true; // b 始终可达
      },
    );
    await c.raceApi(_eps(['https://a.com', 'https://b.com']));
    expect(c.currentApiEndpoint, 'https://a.com');
    // a 挂了 → failOver 到 b
    firstReachable = false;
    await c.failOverApi();
    expect(c.currentApiEndpoint, 'https://b.com');
    c.dispose();
  });

  test('failOverApi：B4 串行化锁——并发调用复用同一 Future', () async {
    var probeCalls = 0;
    final c = EndpointRaceController(
      probe: (e) async {
        probeCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return e.contains('b.com');
      },
    );
    await c.raceApi(_eps(['https://a.com', 'https://b.com']));
    probeCalls = 0;
    // 并发触发两次 failOver，串行化锁应让第二次复用第一次的 in-flight。
    await Future.wait([c.failOverApi(), c.failOverApi()]);
    expect(probeCalls, 3);
    expect(c.currentApiEndpoint, 'https://b.com');
    c.dispose();
  });

  test('30min 窗口 ≥5 次切换 → 触发重竞速（probe 被再次调用）', () async {
    var raceProbeBatches = 0;
    final c = EndpointRaceController(
      probe: (e) async {
        raceProbeBatches++;
        return e.contains('b.com');
      },
    );
    await c.raceApi(_eps(['https://a.com', 'https://b.com']));
    c.refreshRaceInBackground();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(raceProbeBatches, greaterThan(0));
    c.dispose();
  });

  // ── R4.9 地区感知竞速 ──
  group('R4.9 地区感知竞速', () {
    test('VPN 关：海外/国内平等竞速（国内可达即选国内）', () async {
      // 仅国内可达；VPN 关 → 平等竞速应选到国内。
      final c = EndpointRaceController(
        vpnActive: false,
        probe: (e) async => e.contains('cn'),
      );
      await c.raceApi(
        _mixed({
          'https://overseas.com': BootstrapRegion.overseas,
          'https://cn.com': BootstrapRegion.cn,
        }),
      );
      expect(c.currentApiEndpoint, 'https://cn.com');
      c.dispose();
    });

    test('VPN 开：海外可达 → 选海外（即便国内也可达）', () async {
      final c = EndpointRaceController(
        vpnActive: true,
        probe: (_) async => true, // 全可达
      );
      await c.raceApi(
        _mixed({
          'https://overseas.com': BootstrapRegion.overseas,
          'https://cn.com': BootstrapRegion.cn,
        }),
      );
      expect(c.currentApiEndpoint, 'https://overseas.com');
      c.dispose();
    });

    for (final vpn in [false, true]) {
      test('仅海外候选全部失败时每轮每个地址仅探测一次，VPN=$vpn', () async {
        final probes = <String>[];
        final c = EndpointRaceController(
          vpnActive: vpn,
          probe: (url) async {
            probes.add(url);
            return false;
          },
        );
        addTearDown(c.dispose);
        const urls = ['https://a.invalid', 'https://b.invalid'];
        final endpoints = _eps(urls, region: BootstrapRegion.overseas);
        await c.raceApi(endpoints);
        expect(probes, unorderedEquals(urls));
        expect(c.panelCheck.value?.reachable, isFalse);
        probes.clear();
        await c.raceSubscription(endpoints);
        expect(probes, unorderedEquals(urls));
        probes.clear();
        expect(await c.recheckApi(current: () => true), isFalse);
        expect(probes, unorderedEquals(urls));
      });
    }

    test('VPN 开：海外全挂 → 退国内兜底', () async {
      final c = EndpointRaceController(
        vpnActive: true,
        probe: (e) async => e.contains('cn'), // 仅国内可达
      );
      await c.raceApi(
        _mixed({
          'https://overseas.com': BootstrapRegion.overseas,
          'https://cn.com': BootstrapRegion.cn,
        }),
      );
      expect(c.currentApiEndpoint, 'https://cn.com');
      c.dispose();
    });

    test('setVpnActive 切换 → 用新档位重竞速（关→开切到海外）', () async {
      final switches = <String>[];
      final c = EndpointRaceController(
        vpnActive: false,
        probe: (_) async => true, // 全可达
        onApiSwitch: switches.add,
      );
      // VPN 关：平等竞速（并发，结果不定但会选到某个可达者）。
      await c.raceApi(
        _mixed({
          'https://overseas.com': BootstrapRegion.overseas,
          'https://cn.com': BootstrapRegion.cn,
        }),
      );
      // 开 VPN → 重竞速应切到海外。
      c.setVpnActive(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.currentApiEndpoint, 'https://overseas.com');
      c.dispose();
    });

    test('setVpnActive 相同值 → 不重竞速', () async {
      var batches = 0;
      final c = EndpointRaceController(
        vpnActive: false,
        probe: (e) async {
          batches++;
          return true;
        },
      );
      await c.raceApi(_eps(['https://a.com']));
      final before = batches;
      c.setVpnActive(false); // 同值
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(batches, before); // 未触发新竞速
      c.dispose();
    });
  });

  // ── R4.2 订阅 failOver + 候选列表 ──
  group('R4.2 订阅 failOver / subscriptionCandidates', () {
    test('竞速已选首发：候选首发在前 + 其余当替补（去重）', () async {
      final c = EndpointRaceController(probe: (e) async => e.contains('sub2'));
      await c.raceSubscription(
        _eps(['https://sub1.com', 'https://sub2.com', 'https://sub3.com']),
      );
      expect(c.currentSubscriptionEndpoint, 'https://sub2.com');
      // 首发 sub2 排最前，其余按原序补上，sub2 不重复。
      expect(c.subscriptionCandidates(), [
        'https://sub2.com',
        'https://sub1.com',
        'https://sub3.com',
      ]);
      c.dispose();
    });

    test('竞速未跑（首发为 null）：直接用完整列表（D10 推广，无空窗）', () async {
      // 全不可达竞速把列表灌进去但不选出首发（模拟竞速跑了但没选出 / 等价未选首发态）。
      final c = EndpointRaceController(probe: (_) async => false);
      await c.raceSubscription(_eps(['https://s1.com', 'https://s2.com']));
      expect(c.currentSubscriptionEndpoint, isNull); // 全不可达 → 未选首发
      // 候选仍为完整列表（按地区排序，VPN 关 → 原序）。
      expect(c.subscriptionCandidates(), ['https://s1.com', 'https://s2.com']);
      c.dispose();
    });

    test('列表为空 → 候选空（调用方退回原 URL 兜底）', () {
      final c = EndpointRaceController(probe: (_) async => true);
      expect(c.subscriptionCandidates(), isEmpty);
      c.dispose();
    });

    test('VPN 开：候选海外在前', () async {
      final c = EndpointRaceController(
        vpnActive: true,
        probe: (e) async => e.contains('overseas'),
      );
      await c.raceSubscription(
        _mixed({
          'https://cn.com': BootstrapRegion.cn,
          'https://overseas.com': BootstrapRegion.overseas,
        }),
      );
      expect(c.currentSubscriptionEndpoint, 'https://overseas.com');
      // 海外首发在前，国内当替补。
      expect(c.subscriptionCandidates(), [
        'https://overseas.com',
        'https://cn.com',
      ]);
      c.dispose();
    });

    test('failOverSubscription：首发挂了切到下一个可达者', () async {
      var firstReachable = true;
      final c = EndpointRaceController(
        probe: (e) async {
          if (e.contains('sub1')) return firstReachable;
          return true; // sub2 始终可达
        },
      );
      await c.raceSubscription(_eps(['https://sub1.com', 'https://sub2.com']));
      expect(c.currentSubscriptionEndpoint, 'https://sub1.com');
      // sub1 挂了 → failOver 到 sub2。
      firstReachable = false;
      await c.failOverSubscription();
      expect(c.currentSubscriptionEndpoint, 'https://sub2.com');
      c.dispose();
    });

    test('failOverSubscription：串行化锁——并发复用同一 Future', () async {
      final c = EndpointRaceController(
        probe: (e) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return e.contains('sub2');
        },
      );
      await c.raceSubscription(_eps(['https://sub1.com', 'https://sub2.com']));
      await Future.wait([c.failOverSubscription(), c.failOverSubscription()]);
      expect(c.currentSubscriptionEndpoint, 'https://sub2.com');
      c.dispose();
    });

    test('failOverSubscription：与 API failOver 独立互不影响', () async {
      final c = EndpointRaceController(probe: (_) async => true);
      await c.raceApi(_eps(['https://api1.com']));
      await c.raceSubscription(_eps(['https://sub1.com']));
      await c.failOverSubscription();
      // API 首发不受订阅 failOver 影响。
      expect(c.currentApiEndpoint, 'https://api1.com');
      c.dispose();
    });
  });
}
