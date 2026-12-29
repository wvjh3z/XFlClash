/// D9 — CrispSupportService 单测（入口显隐 / 来源平台 / 永不抛）。
///
/// 注：openCrispChat 走平台 channel，测试环境无插件实现 → 调用会抛 MissingPluginException，
/// 服务内部全捕获返 false（验证「永不抛」契约）。会话数据透传的具体值由真机/手测核对。
library;

import 'dart:async';

import 'package:crisp_chat/crisp_chat.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/services/crisp_support_service.dart';
import 'package:fl_clash/xboard/services/crisp_chat_driver.dart';
import 'package:fl_clash/xboard/services/runtime_evidence.dart';

class _ResultDriver implements CrispChatDriver {
  CrispChatException? failure;
  Completer<void>? starting;
  bool failWrite = false;
  int opens = 0;
  final writes = <String>[];

  @override
  Stream<void> get sessionLoaded => const Stream.empty();

  @override
  Future<void> open(CrispConfig config) async {
    opens++;
    await starting?.future;
    if (failure != null) throw failure!;
  }

  @override
  Future<String?> sessionId() async => 'ready';

  @override
  Future<void> setString(String key, String value) async {
    if (failWrite) throw StateError('synthetic metadata failure');
    writes.add(key);
  }

  @override
  Future<void> reset(String websiteId) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(XboardConfig.resetForTest);
  setUp(() => CrispSupportService.setDriverForTest(NativeCrispChatDriver()));

  /// crisp_chat 平台 channel：测试里 mock 成 no-op（返 null），避免 fire-and-forget 的
  /// setSessionString/openCrispChat 抛 MissingPluginException（异步未捕获会拖垮测试）。
  const channel = MethodChannel('flutter_crisp_chat');
  void mockCrispChannel(Object? Function(MethodCall)? handler) {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          handler == null ? null : (c) async => handler(c),
        );
  }

  tearDown(() => mockCrispChannel(null));

  XboardConfig cfg({required String crispWebsiteId}) => XboardConfig(
    subscribeUserAgent: 'x flclash',
    devApiEndpoint: 'https://x',
    devSubscriptionEndpoint: 'https://x',
    debug: false,
    kIsTest: true,
    crispWebsiteId: crispWebsiteId,
  );

  group('isEnabled', () {
    test('websiteId 空 → false（入口隐藏）', () {
      XboardConfig.bind(cfg(crispWebsiteId: ''));
      expect(CrispSupportService.isEnabled, isFalse);
    });

    test('websiteId 仅空白 → false', () {
      XboardConfig.bind(cfg(crispWebsiteId: '   '));
      expect(CrispSupportService.isEnabled, isFalse);
    });

    test('websiteId 有值 → true', () {
      XboardConfig.bind(cfg(crispWebsiteId: 'ws-abc-123'));
      expect(CrispSupportService.isEnabled, isTrue);
    });
  });

  group('Android 3.x', () {
    const sub = XbDomainSubscription(
      email: 'fixture@example.invalid', uuid: 'private-test-uuid',
      planName: 'Basic', totalBytes: 1073741824, usedBytes: 0,
    );
    late List<MethodCall> calls;
    setUp(() async {
      await CrispSupportService.setDriverForTest(AndroidCrispChatDriver());
      XboardConfig.bind(cfg(crispWebsiteId: 'site-a'));
      calls = [];
      mockCrispChannel((call) {
        calls.add(call);
        if (call.method == 'getSessionIdentifier') return 'session-a';
        return null;
      });
    });

    test('preheat has no payload; draft remains in memory until a single explicit open', () async {
      XboardConfig.bind(cfg(crispWebsiteId: ''));
      await CrispSupportService.preheatAndroid();
      expect(calls, isEmpty);
      XboardConfig.bind(cfg(crispWebsiteId: 'site-a'));
      await CrispSupportService.preheatAndroid();
      CrispSupportService.prepareAndroidProfile(sub);
      final draft = CrispSupportService.prepare(sub);
      expect(CrispSupportService.prepare(sub), same(draft));
      expect(calls.single.method, 'preheat');
      expect(calls.single.arguments, isNull);
      final first = CrispSupportService.openPrepared(draft);
      final second = CrispSupportService.openPrepared(draft);
      expect(second, same(first));
      expect((await first).opened, isTrue);
      final args = calls.singleWhere((c) => c.method == 'openCrispChat').arguments as Map;
      expect(args['websiteId'], 'site-a');
      expect(args['nickname'], 'fixture');
      expect(args['account'], isTrue);
      expect(args['fields'], draft.fields);
      expect((args['fields'] as Map).keys, unorderedEquals(['Source', 'Email', 'Plan', 'Expires', 'Traffic']));
      expect(args.toString(), isNot(contains('private-test-uuid')));
      expect(args.containsKey('tokenId'), isFalse);
      expect(calls.where((c) => c.method == 'setSessionString'), isEmpty);
      await CrispSupportService.reset();
      expect(CrispSupportService.prepare(sub), isNot(same(draft)));
      expect(calls.last.arguments, {'websiteId': 'site-a'});
      calls.clear();
      expect(await CrispSupportService.open(), isTrue);
      final guest = calls.singleWhere((c) => c.method == 'openCrispChat').arguments as Map;
      expect(guest['account'], isFalse);
      expect((guest['fields'] as Map).keys, ['Source']);
      expect(guest.toString(), isNot(contains('fixture@example.invalid')));
    });

    test('Android reports only timings and bounded WebView hints after readiness', () async {
      final reports = <Map<String, Object>>[];
      RuntimeEvidence.android = RuntimeEvidence(random: () => 0, snapshot: (_) {},
          report: (_, fields) => reports.add(fields));
      addTearDown(RuntimeEvidence.stop);
      mockCrispChannel((call) {
        if (call.method == 'getSessionIdentifier') return 'session-secret';
        if (call.method == 'diagnosticHints') {
          expect(call.arguments, isNull);
          return {'warm': 'ready', 'major': 130, 'path': 'secret'};
        }
        return null;
      });
      expect((await CrispSupportService.openWithResult(sub: sub)).opened, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(reports.single.keys, unorderedEquals(['preheat','webview_major','launch_ms','elapsed_ms']));
      expect(reports.single['webview_major'], 130);
      expect(reports.toString(), isNot(contains('secret')));
      expect(reports.toString(), isNot(contains('fixture')));
    });

    test('IP is written only against the ready session and is unbound at logout', () async {
      final ip = ValueNotifier<String?>('1.2.3.4');
      addTearDown(ip.dispose);
      final result = await CrispSupportService.openWithResult(sub: sub, clientIp: ip);
      expect(result.opened, isTrue);
      await Future<void>.delayed(Duration.zero);
      final writes = calls.where((c) => c.method == 'setSessionString');
      expect(writes.single.arguments, {'sessionId': 'session-a', 'key': 'client_ip', 'value': '1.2.3.4'});
      ip.value = null;
      await Future<void>.delayed(Duration.zero);
      expect((writes.last.arguments as Map)['value'], '');
      await CrispSupportService.reset();
      ip.value = '1.2.3.5';
      await Future<void>.delayed(Duration.zero);
      expect(writes, hasLength(2));
    });

    test('preheat failure does not block a tap, closed chat cannot report success', () async {
      mockCrispChannel((call) {
        calls.add(call);
        if (call.method == 'preheat') throw PlatformException(code: 'UNAVAILABLE');
        if (call.method == 'getSessionIdentifier') throw PlatformException(code: 'CHAT_CLOSED');
        return null;
      });
      await CrispSupportService.preheatAndroid();
      expect((await CrispSupportService.openWithResult(sub: sub)).failure, CrispChatFailure.windowClosed);
      expect(calls.where((c) => c.method == 'openCrispChat'), hasLength(1));
      expect(calls.last.method, 'dismissCrispChat');
    });

    test('missing WebView is distinct from closing, stale account cannot start a chat', () async {
      mockCrispChannel((call) {
        calls.add(call);
        if (call.method == 'getSessionIdentifier') throw PlatformException(code: 'WEBVIEW_UNAVAILABLE');
        return null;
      });
      final cancelled = await CrispSupportService.openWithResult(sub: sub, isCurrent: () => false);
      expect(cancelled.failure, CrispChatFailure.cancelled);
      expect(calls, isEmpty);
      final result = await CrispSupportService.openWithResult(sub: sub);
      expect(result.failure, CrispChatFailure.webViewUnavailable);
      expect(calls.last.method, 'dismissCrispChat');
    });
  });

  test('sourcePlatform 非空（平台名）', () {
    expect(CrispSupportService.sourcePlatform, isNotEmpty);
    expect([
      'Android',
      'iOS',
      'Windows',
      'macOS',
      'Linux',
      '未知',
    ], contains(CrispSupportService.sourcePlatform));
  });

  group('open', () {
    test('websiteId 空 → 直接返 false（不调平台）', () async {
      XboardConfig.bind(cfg(crispWebsiteId: ''));
      expect(await CrispSupportService.open(), isFalse);
    });

    test('websiteId 有值 + 已登录 → 调平台成功返 true，且透传会话数据', () async {
      XboardConfig.bind(cfg(crispWebsiteId: 'ws-abc-123'));
      final calls = <MethodCall>[];
      mockCrispChannel((c) {
        calls.add(c);
        // session 立即就绪 → 轮询第一次即命中，触发会话数据写入。
        if (c.method == 'getSessionIdentifier') return 'sess-1';
        return null;
      });
      final sub = XbDomainSubscription(
        email: 'demo@example.com',
        uuid: 'u1',
        planName: '专业版',
        totalBytes: 100 * 1024 * 1024 * 1024,
        usedBytes: 90 * 1024 * 1024 * 1024,
        expiredAt: DateTime(2026, 12, 31),
        planId: 1,
      );
      expect(await CrispSupportService.open(sub: sub), isTrue);
      await Future<void>.delayed(
        const Duration(milliseconds: 50),
      ); // 等后台轮询写完会话数据
      final methods = calls.map((c) => c.method).toList();
      expect(methods, contains('setSessionString'));
      expect(methods, contains('openCrispChat'));
      // 锁死顺序：openCrispChat（=Crisp.configure）必须在 setSessionString 之前，
      // 且 setSessionString 在 session 就绪（getSessionIdentifier 命中）之后。
      expect(
        methods.indexOf('openCrispChat') < methods.indexOf('setSessionString'),
        isTrue,
        reason: 'setSessionString 必须在 openCrispChat/configure 之后调',
      );
      final strKeys = calls
          .where((c) => c.method == 'setSessionString')
          .map((c) => (c.arguments as Map)['key'])
          .toList();
      // 字段名对齐 Crisp_bot/EZ-Xbaord：Email/Plan/Expires/Traffic + Source。
      expect(
        strKeys,
        containsAll(['Email', 'Plan', 'Expires', 'Traffic', 'Source']),
      );
      // 不再发 used_percent / 小写旧键。
      expect(strKeys, isNot(contains('used_percent')));
      expect(strKeys, isNot(contains('plan')));
      // Source 带客户端版本，格式 `平台(v...)`，如 Android(v0.0.1-...)。
      final source = calls.firstWhere(
        (c) =>
            c.method == 'setSessionString' &&
            (c.arguments as Map)['key'] == 'Source',
      );
      final srcVal = (source.arguments as Map)['value'] as String;
      expect(srcVal, contains('(v'));
      expect(srcVal, endsWith(')'));
    });

    test('游客（sub=null）→ 仅带来源，仍返 true', () async {
      XboardConfig.bind(cfg(crispWebsiteId: 'ws-abc-123'));
      final calls = <MethodCall>[];
      mockCrispChannel((c) {
        calls.add(c);
        if (c.method == 'getSessionIdentifier') return 'sess-1';
        return null;
      });
      expect(await CrispSupportService.open(), isTrue);
      await Future<void>.delayed(
        const Duration(milliseconds: 50),
      ); // 等后台轮询写完会话数据
      final strKeys = calls
          .where((c) => c.method == 'setSessionString')
          .map((c) => (c.arguments as Map)['key'])
          .toList();
      expect(strKeys, contains('Source'));
      expect(strKeys, isNot(contains('Plan')), reason: '游客不带套餐数据');
    });

    test('平台抛异常 → 捕获返 false（永不抛）', () async {
      XboardConfig.bind(cfg(crispWebsiteId: 'ws-abc-123'));
      mockCrispChannel((c) {
        if (c.method == 'openCrispChat') {
          throw PlatformException(code: 'boom');
        }
        return null;
      });
      expect(await CrispSupportService.open(), isFalse);
    });
  });

  group('actionable open result', () {
    test(
      'unconfigured support returns a reason without opening a driver',
      () async {
        final driver = _ResultDriver();
        await CrispSupportService.setDriverForTest(driver);
        final result = await CrispSupportService.openWithResult();
        expect(result.opened, isFalse);
        expect(result.failure, CrispChatFailure.notConfigured);
        expect(driver.opens, 0);
      },
    );

    test(
      'runtime failure is distinct from network and profile failures',
      () async {
        XboardConfig.bind(cfg(crispWebsiteId: 'ws-test'));
        final driver = _ResultDriver();
        await CrispSupportService.setDriverForTest(driver);
        for (final failure in [
          CrispChatFailure.webView2Unavailable,
          CrispChatFailure.profileUnavailable,
          CrispChatFailure.sessionNotReady,
        ]) {
          driver.failure = CrispChatException(failure);
          final result = await CrispSupportService.openWithResult();
          expect(result.opened, isFalse);
          expect(result.failure, failure);
        }
        driver.failure = null;
        expect((await CrispSupportService.openWithResult()).opened, isTrue);
        expect(driver.writes, ['Source']);
      },
    );

    test(
      'boolean and detailed callers share the same in-flight operation',
      () async {
        XboardConfig.bind(cfg(crispWebsiteId: 'ws-test'));
        final driver = _ResultDriver()..starting = Completer<void>();
        await CrispSupportService.setDriverForTest(driver);
        final detailed = CrispSupportService.openWithResult();
        final legacy = CrispSupportService.open();
        expect(
          identical(detailed, CrispSupportService.openWithResult()),
          isTrue,
        );
        await Future<void>.delayed(Duration.zero);
        driver.starting!.complete();
        expect((await detailed).opened, isTrue);
        expect(await legacy, isTrue);
        expect(driver.opens, 1);
        expect(driver.writes, ['Source']);
      },
    );

    test(
      'account changes during startup cancel instead of showing an error',
      () async {
        XboardConfig.bind(cfg(crispWebsiteId: 'ws-test'));
        final driver = _ResultDriver()..starting = Completer<void>();
        await CrispSupportService.setDriverForTest(driver);
        var current = true;
        final pending = CrispSupportService.openWithResult(
          isCurrent: () => current,
        );
        await Future<void>.delayed(Duration.zero);
        current = false;
        driver.starting!.complete();
        final result = await pending;
        expect(result.failure, CrispChatFailure.cancelled);
        expect(driver.writes, isEmpty);
      },
    );

    test(
      'metadata errors have a separate result and subsequent opens recover',
      () async {
        XboardConfig.bind(cfg(crispWebsiteId: 'ws-test'));
        final driver = _ResultDriver()..failWrite = true;
        await CrispSupportService.setDriverForTest(driver);
        expect(
          (await CrispSupportService.openWithResult()).failure,
          CrispChatFailure.sessionDataFailed,
        );
        driver.failWrite = false;
        expect((await CrispSupportService.openWithResult()).opened, isTrue);
      },
    );
  });

  test(
    'late startup failures belong to the cancelled account, then recover',
    () async {
      XboardConfig.bind(cfg(crispWebsiteId: 'ws-test'));
      final driver = _ResultDriver()
        ..starting = Completer<void>()
        ..failure = const CrispChatException(
          CrispChatFailure.profileUnavailable,
        );
      await CrispSupportService.setDriverForTest(driver);
      var current = true;
      final pending = CrispSupportService.openWithResult(
        isCurrent: () => current,
      );
      await Future<void>.delayed(Duration.zero);
      current = false;
      driver.starting!.complete();
      expect((await pending).failure, CrispChatFailure.cancelled);
      expect(driver.writes, isEmpty);
      driver.failure = null;
      expect((await CrispSupportService.openWithResult()).opened, isTrue);
      expect(driver.writes, ['Source']);
    },
  );

  test('原生 NO_SESSION 表示尚未就绪，随后就绪仍能打开并写入', () async {
    XboardConfig.bind(cfg(crispWebsiteId: 'ws-abc-123'));
    var reads = 0;
    final writes = <String>[];
    mockCrispChannel((call) {
      if (call.method == 'getSessionIdentifier') {
        if (++reads == 1) throw PlatformException(code: 'NO_SESSION');
        return 'ready';
      }
      if (call.method == 'setSessionString') {
        writes.add((call.arguments as Map)['key'] as String);
      }
      return null;
    });
    expect(await CrispSupportService.open(), isTrue);
    expect(reads, 2);
    expect(writes, ['Source']);
  });

  test('其他原生会话错误仍作为失败返回，不掩盖异常', () async {
    XboardConfig.bind(cfg(crispWebsiteId: 'ws-abc-123'));
    mockCrispChannel((call) {
      if (call.method == 'getSessionIdentifier') {
        throw PlatformException(code: 'BROKEN_SESSION');
      }
      return null;
    });
    expect(await CrispSupportService.open(), isFalse);
  });

  group('reset（登出/换号清会话）', () {
    test('调 resetCrispChatSession 平台方法', () async {
      final calls = <MethodCall>[];
      mockCrispChannel((c) {
        calls.add(c);
        return null;
      });
      await CrispSupportService.reset();
      expect(calls.map((c) => c.method), contains('resetCrispChatSession'));
    });

    test('平台抛异常 → 静默吞掉（永不抛）', () async {
      mockCrispChannel((c) => throw PlatformException(code: 'no-session'));
      // 不应抛。
      await CrispSupportService.reset();
    });
  });
}
