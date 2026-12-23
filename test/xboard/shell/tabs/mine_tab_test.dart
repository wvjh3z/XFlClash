/// W4.3·W4.4·W4.5 — MineTab 单测（游客卡 / 账号卡用量 / 重置入口阈值 / 设置入口）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart' show InterceptorsWrapper;
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:crisp_chat/crisp_chat.dart';
import 'package:fl_clash/xboard/services/crisp_chat_driver.dart';
import 'package:fl_clash/xboard/services/crisp_support_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, PlatformException, SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/pages/legal_pages.dart' show PrivacyPage, TermsPage;
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/account_refresh.dart';
import 'package:fl_clash/xboard/providers/subscription_expiry.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/shell/tabs/mine/mine_tab.dart';
import 'package:fl_clash/xboard/shell/widgets/xb_tab_refresh_indicator.dart';
import 'package:fl_clash/xboard/shell/widgets/xb_nav_rail.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart'
    show XbListCard, XbSkeletonBar, XbSyncBanner;
import 'package:fl_clash/xboard/widgets/xb_plan_notice_card.dart';
import '../../golden/golden_environment.dart' show loadGoldenFonts;

class _MockService extends Mock implements XboardService {
  @override
  final Object officialSiteContext = Object();
}
class _DisplayService extends Mock implements XboardService, XboardDisplayReads {}

class _MockCrispDriver extends Mock implements CrispChatDriver {}

class _WebsiteLoopback extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final roots = SecurityContext()..setTrustedCertificates('test/_fixtures/update_routing/localhost.crt');
    return super.createHttpClient(roots)..findProxy = (uri) {
      if (uri.host != '127.0.0.1') throw StateError('Non-loopback website');
      return 'DIRECT';
    };
  }
}

class _SiteService extends XboardServiceImpl {
  _SiteService(this.io, sdk.XBoardSDK instance) : super(sdk: instance);
  final Zone io;
  void Function()? afterResolve;

  @override
  Future<XbResult<int>> getCommissionRate() => io.run(super.getCommissionRate);

  @override
  Future<XbResult<Uri>> getOfficialSiteUrl({
    required bool quickLogin,
    required bool Function() isActive,
    Future<XbOfficialSite?> Function(List<XbOfficialSite>)? select,
  }) async {
    final result = await io.run(() => super.getOfficialSiteUrl(
      quickLogin: quickLogin, isActive: isActive, select: select,
    ));
    if (result.dataOrNull != null) afterResolve?.call();
    return result;
  }
}

class _FakeAuth extends AuthStateNotifier {
  _FakeAuth(this._initial);
  final AuthState _initial;
  @override
  AuthState build() => _initial;
}

XbDomainSubscription _sub({required int total, required int used}) =>
    XbDomainSubscription(
      email: 'demo@example.com',
      uuid: 'uid-123',
      planName: '专业版',
      totalBytes: total,
      usedBytes: used,
      expiredAt: DateTime(2026, 12, 31),
      planId: 1,
    );

XbInviteInfo _inviteInfo(int rate) => XbInviteInfo(
  code: null,
  registeredCount: 0,
  pendingYuan: 0,
  totalYuan: 0,
  commissionRate: rate,
  commissionBalanceYuan: 0,
  accountBalanceYuan: 0,
);

Future<void> pumpMine(
  WidgetTester tester, {
  required AuthState auth,
  XbDomainSubscription? sub,
  XboardService? service,
  bool failProfile = false,
  Future<bool> Function(Uri)? siteLauncher,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authStateProvider.overrideWith(() => _FakeAuth(auth)),
        if (service != null) xboardServiceProvider.overrideWithValue(service),
        if (siteLauncher != null) officialSiteLauncherProvider.overrideWithValue(siteLauncher),
        if (failProfile)
          userProfileProvider.overrideWith(
            (ref) async => throw StateError('offline'),
          ),
        if (sub != null) userProfileProvider.overrideWith((ref) async => sub),
      ],
      child: const MaterialApp(home: Scaffold(body: MineTab())),
    ),
  );
  // 注：账号卡加载骨架（XbSkeletonBar）含无限 shimmer 动画，pumpAndSettle 会永不收敛。
  // 用固定多次 pump 让 async provider 落地 + skeleton 被真实卡片替换。
  await tester.pump(); // 触发 provider future
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
  // 账号卡进入时有「流量数字 count-up + 进度条填充」入场动画（_fill 700ms 有限动画）。
  // 再 pump 让它跑完，断言取终值（用量%/流量数字）。
  await tester.pump(const Duration(milliseconds: 800));
}

void main() {
  testWidgets('account cooldown changes only the refresh button', (tester) async {
    await pumpMine(tester, auth: AuthState.authenticated, sub: _sub(total: 100, used: 10));
    await tester.pumpAndSettle();
    final title = find.text('我的').first;
    final before = tester.widget(title);
    final c = ProviderScope.containerOf(tester.element(title), listen: false);
    c.read(accountCooldownProvider.notifier).start();
    await tester.pump();
    expect(find.text('刷新信息 60s'), findsOneWidget);
    expect(tester.widget(title), same(before));
    await tester.pumpWidget(const SizedBox());
  });
  const gb = 1024 * 1024 * 1024;
  setUpAll(loadGoldenFonts);
  setUpAll(() => registerFallbackValue(() => true));
  const urlChannel = MethodChannel('plugins.flutter.io/url_launcher');

  for (final width in [320.0, 360.0, 390.0, 1100.0]) {
    testWidgets('游客、首次加载、失败与正常账号卡外框同尺寸 $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.reset);
      final surface = find.byKey(const ValueKey('mine-account-surface'));
      await pumpMine(tester, auth: AuthState.authenticated,
          sub: _sub(total: 100 * gb, used: 575 * gb ~/ 10).copyWith(
            expiredAt: DateTime.now().add(const Duration(days: 183, hours: 12)),
            nextResetAt: DateTime.now().add(const Duration(days: 1)),
            email: 'long-fixture-account@example.invalid',
          ));
      final normal = tester.getSize(surface);
      expect(normal.height, width >= 600 ? 136 : 128);
      await tester.pumpWidget(const SizedBox());
      await pumpMine(tester, auth: AuthState.unauthenticated);
      expect(find.text('未登录'), findsOneWidget);
      expect(tester.getSize(surface), normal);
      await tester.pumpWidget(const SizedBox());
      final pending = Completer<XbDomainSubscription>();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
          userProfileProvider.overrideWith((ref) => pending.future),
        ],
        child: const MaterialApp(home: Scaffold(body: MineTab())),
      ));
      await tester.pump();
      expect(find.byType(XbSkeletonBar), findsWidgets);
      expect(tester.getSize(surface), normal);
      await tester.pumpWidget(const SizedBox());
      await pumpMine(tester, auth: AuthState.authenticated, failProfile: true);
      expect(tester.getSize(surface), normal);
      expect(find.text('账号资料同步失败'), findsOneWidget);
    });
  }

  setUpAll(() => registerFallbackValue(CrispConfig(websiteID: 'test')));

  for (final mode in [
    'guest', 'signed', 'config', 'list', 'guest switch', 'switch back',
    'pool', 'network', 'queued', 'during signing', 'handoff',
  ]) {
    final guest = mode.startsWith('guest');
    testWidgets('real HTTPS website selection to external browser: $mode', (t) async {
      SharedPreferences.setMockInitialValues({});
      final instance = sdk.XBoardSDK.instance;
      final requests = <String>[];
      final headers = <({String path, String? auth, String? cookie})>[];
      final signingBodies = <String>[];
      final opened = <Uri>[];
      final slow = Completer<void>();
      late HttpServer server;
      late String base;
      late _SiteService service;
      var retired = false;
      void changePanel() {
        retired = true;
        if (mode == 'pool') {
          instance.httpService.endpointCandidatesChanged();
          retired = false;
          instance.httpService.endpointCandidatesChanged();
        } else if (mode == 'network') {
          instance.httpService.resetEndpointHealth();
        } else {
          instance.switchBaseUrl('$base/backup');
          instance.switchBaseUrl('$base/panel');
        }
      }
      await t.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
        server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0,
          SecurityContext()
            ..useCertificateChain('test/_fixtures/update_routing/localhost.crt')
            ..usePrivateKey('test/_fixtures/update_routing/localhost.key'));
        base = 'https://127.0.0.1:${server.port}';
        server.listen((r) async {
          final body = await utf8.decoder.bind(r).join();
          final path = r.uri.path;
          final login = path == '/panel/api/v1/user/getQuickLoginUrl';
          final account = path == '/panel/api/v1/user/invite/fetch';
          requests.add('${r.method} ${r.uri}');
          // A socket callback can run during tester.pump. Assert in the test
          // zone after the operation, never from the HTTP server's zone.
          headers.add((path: path, auth: r.headers.value('authorization'), cookie: r.headers.value('cookie')));
          r.response.headers.contentType = ContentType.json;
          if (account) {
            r.response.write('{"status":"success","data":{"codes":[],"stat":[0,0,0,10,0]}}');
          } else if (login) {
            if (mode == 'during signing') changePanel();
            signingBodies.add(body);
            r.response.write(jsonEncode({
              'status': 'success', 'data': 'https://default.invalid/#/login?verify=oneTime&redirect=dashboard',
            }));
          } else if (path.endsWith('/comm/config')) {
            if (mode == 'config') changePanel();
            r.response.write('{"status":"success","data":{"app_url":"https://default.invalid/"}}');
          } else if (path.endsWith('/official-sites')) {
            if (mode == 'list') changePanel();
            r.response.write(jsonEncode({
              'status': 'success',
              'data': {
                'enabled': true,
                'sites': {
                  'china': [{'name': '慢站', 'url': '$base/slow'}],
                  'hong_kong': [{'name': '香港站', 'url': '$base/site///'}],
                  'overseas': [],
                },
              },
            }));
          } else {
            if (path == '/slow/') await slow.future;
            if (path == '/site/' && ['guest switch', 'switch back', 'pool', 'network'].contains(mode)) {
              changePanel();
            }
            r.response.headers.contentType = ContentType.html;
            r.response.write('<!doctype html><html><head><meta name="site-base-path" content="/">'
                '<meta name="site-release" content="1234567890abcdef"></head><body>ok</body></html>');
          }
          await r.response.close();
        });
        await instance.initialize('$base/panel', customStorage: MemoryTokenStorage());
        instance.httpService.configureEndpointRecovery(
          candidates: () => [if (!retired || mode != 'pool') '$base/panel', '$base/backup'],
          onSuccess: instance.switchBaseUrl,
        );
        if (!guest) await instance.saveToken('fixture');
        if (mode == 'queued') {
          // Interleave after request construction but before the SDK transport guard.
          // ignore: deprecated_member_use
          instance.httpService.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
            if (options.path.endsWith('/getQuickLoginUrl')) changePanel();
            handler.next(options);
          }));
        }
        service = _SiteService(Zone.current, instance);
        if (mode == 'handoff') service.afterResolve = changePanel;
      }, _WebsiteLoopback()));
      try {
        await pumpMine(t, auth: guest ? AuthState.unauthenticated : AuthState.authenticated,
          sub: _sub(total: gb, used: 0), service: service, siteLauncher: (url) async {
            opened.add(url);
            return true;
          });
        final trigger = find.text('打开官网');
        await t.ensureVisible(trigger);
        await t.tap(trigger);
        var sawSuccess = false;
        for (var n = 0; n < 300 && opened.isEmpty; n++) {
          await t.pump(const Duration(milliseconds: 16));
          if (find.text('探测到快速可达官网').evaluate().isNotEmpty) sawSuccess = true;
          if (find.text('暂时无法访问官网').evaluate().isNotEmpty ||
              (requests.contains('GET /site/') && trigger.evaluate().isNotEmpty)) {
            break;
          }
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        }
        for (final header in headers) {
          final authenticated = header.path == '/panel/api/v1/user/getQuickLoginUrl' ||
              header.path == '/panel/api/v1/user/invite/fetch';
          expect(header.auth, authenticated ? 'Bearer fixture' : isNull, reason: header.path);
          expect(header.cookie, isNull, reason: header.path);
        }
        for (final body in signingBodies) {
          expect(jsonDecode(body), {'redirect': 'dashboard'});
        }
        if (mode != 'guest' && mode != 'signed') {
          await t.pump(const Duration(milliseconds: 500));
          expect(find.text('暂时无法访问官网'), findsOneWidget);
          if (mode == 'config' || mode == 'list') {
            expect(requests, isNot(contains('GET /site/')));
          } else {
            expect(requests, contains('GET /site/'));
          }
          if (mode != 'pool') expect(retired, isTrue);
          expect(opened, isEmpty, reason: mode);
          expect(requests.where((e) => e.startsWith('POST')),
              hasLength(mode == 'during signing' || mode == 'handoff' ? 1 : 0));
          return;
        }
        expect(opened.map((uri) => uri.toString()), [
          '$base/site/${guest ? '' : '#/login?verify=oneTime&redirect=dashboard'}',
        ], reason: '$requests');
        expect(sawSuccess, isTrue);
        expect(requests, contains('GET /panel/api/v1/guest/official-sites'));
        expect(requests, contains('GET /site/'));
        expect(requests.where((e) => e.contains('verify')), isEmpty);
        expect(requests.where((e) => e.startsWith('POST')), [
          if (!guest) 'POST /panel/api/v1/user/getQuickLoginUrl',
        ]);
        if (!guest) {
          expect(requests.indexOf('POST /panel/api/v1/user/getQuickLoginUrl'),
              greaterThan(requests.indexOf('GET /site/')));
        }
        await t.pumpAndSettle();
      } finally {
        slow.complete();
        await t.pumpWidget(const SizedBox());
        await t.runAsync(() async {
          instance.dispose();
          await server.close(force: true);
        });
      }
    });
  }

  for (final leave in ['covered', 'background']) {
    testWidgets('官网检测离开时丢弃迟到结果：$leave', (t) async {
      final service = _MockService();
      final pending = Completer<XbResult<Uri>>();
      var opens = 0;
      when(() => service.getOfficialSiteUrl(quickLogin: false,
          isActive: any(named: 'isActive'), select: any(named: 'select'))).thenAnswer((_) => pending.future);
      await pumpMine(t, auth: AuthState.unauthenticated, service: service,
          siteLauncher: (_) async { opens++; return true; });
      final trigger = find.text('打开官网');
      await t.ensureVisible(trigger);
      await t.tap(trigger);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      final nav = Navigator.of(t.element(find.text('正在检测官网')));
      if (leave == 'covered') {
        unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('另一页')))));
      } else {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      pending.complete(XbSuccess(Uri.parse('https://site.test/')));
      if (leave == 'covered') {
        expect(find.text('另一页'), findsOneWidget);
        nav.pop();
      } else {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      await t.pumpAndSettle();
      expect(opens, 0);
      expect(trigger, findsOneWidget);
    });
  }

  for (final width in [320.0, 1100.0]) {
    testWidgets('官网检测取消、失败重试与浏览器拒绝 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 900);
      addTearDown(t.view.reset);
      final service = _MockService();
      final gate = Completer<XbResult<Uri>>();
      final url = Uri.parse('https://site.test/');
      var attempts = 0, launches = 0;
      late bool Function() active;
      when(() => service.getOfficialSiteUrl(quickLogin: false,
          isActive: any(named: 'isActive'), select: any(named: 'select'))).thenAnswer((call) async {
        active = call.namedArguments[#isActive] as bool Function();
        attempts++;
        if (attempts == 1) return gate.future;
        if (attempts == 2) {
          final select = call.namedArguments[#select] as Future<XbOfficialSite?> Function(List<XbOfficialSite>);
          await select([]);
          return const XbFailure(XbUnexpected('site', 'unavailable'));
        }
        return XbSuccess(url);
      });
      await pumpMine(t, auth: AuthState.unauthenticated, service: service,
          siteLauncher: (_) async => ++launches > 1);
      Future<void> tap(String caption) async {
        await t.ensureVisible(find.text(caption));
        await t.tap(find.text(caption));
        await t.pump();
        await t.pump(const Duration(milliseconds: 350));
      }
      await tap('打开官网');
      expect(active(), isTrue);
      await tap('取消');
      expect(active(), isFalse);
      gate.complete(XbSuccess(url));
      await t.pumpAndSettle();
      expect(launches, 0);
      await tap('打开官网');
      await t.pumpAndSettle();
      expect(find.text('暂时无法访问官网'), findsOneWidget);
      expect(find.text('手动选站'), findsNothing);
      await tap('重新检测');
      await t.pumpAndSettle();
      expect(find.text('未能打开系统浏览器，请重新检测。'), findsOneWidget);
      await tap('重新检测');
      await t.pumpAndSettle();
      expect(launches, 2);
      expect(attempts, 4);
      expect(find.text('打开官网'), findsOneWidget);
    });
  }

  for (final days in <int?>[5, 0, null, -1]) {
    for (final guest in [true, false]) {
    testWidgets('official site row opens externally once, guest=$guest', (t) async {
      final service = _MockService();
      final gate = Completer<XbResult<Uri>>();
      var calls = 0;
      final launched = <Uri>[];
      when(() => service.getOfficialSiteUrl(quickLogin: !guest, isActive: any(named: 'isActive'),
          select: any(named: 'select')))
          .thenAnswer((_) { calls++; return gate.future; });
      await pumpMine(t, auth: guest ? AuthState.unauthenticated : AuthState.authenticated,
        sub: _sub(total: gb, used: 0), service: service, siteLauncher: (uri) async { launched.add(uri); return true; });
      final open = find.text('打开官网');
      await t.ensureVisible(open); await t.tap(open); await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(find.text('正在检测官网'), findsOneWidget);
      expect(find.text('检测到快速可达官网时，将自动在浏览器打开。'), findsOneWidget);
      expect(find.text('手动选站'), findsNothing);
      expect(calls, 1);
      final url = Uri.parse('https://site.example/');
      gate.complete(XbSuccess(url)); await t.pumpAndSettle();
      expect(launched,[url]); expect(open,findsOneWidget);
    });
  }
  testWidgets('没有明确重置时间时仅展示有效剩余天数：$days', (tester) async {
      await pumpMine(
        tester,
        auth: AuthState.authenticated,
        sub: _sub(total: gb, used: 0).copyWith(resetDay: days),
      );
      expect(find.textContaining('每月'), findsNothing);
      if (days == null || days < 0) {
        expect(find.textContaining('流量重置'), findsNothing);
      } else {
        expect(find.text(days == 0 ? '流量重置 已到重置时间' : '流量重置 剩余 $days 天'), findsOneWidget);
      }
    });
  }

  testWidgets('有明确重置时间时优先使用它', (tester) async {
    await pumpMine(tester, auth: AuthState.authenticated,
        sub: _sub(total: gb, used: 0).copyWith(resetDay: 4, nextResetAt: DateTime(2030, 4, 17, 10, 25)));
    expect(find.textContaining('17号10:25'), findsOneWidget);
    expect(find.text('流量重置 剩余 4 天'), findsNothing);
  });

  testWidgets('账号初载时刷新按钮禁用，下拉不重复拉取，成功后恢复', (tester) async {
    final pending = Completer<XbDomainSubscription>();
    final service = _MockService();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
        xboardServiceProvider.overrideWithValue(service),
        userProfileProvider.overrideWith((ref) => pending.future),
      ],
      child: const MaterialApp(home: Scaffold(body: MineTab())),
    ));
    await tester.pump();
    expect(find.byType(XbSkeletonBar), findsWidgets);
    expect(find.byType(XbPlanNoticeCard), findsNothing);
    final indicator = tester.widget<XbTabRefreshIndicator>(find.byType(XbTabRefreshIndicator));
    await indicator.onRefresh();
    expect(tester.widget<TextButton>(find.ancestor(
      of: find.text('刷新中…'), matching: find.byWidgetPredicate((w) => w is TextButton),
    )).onPressed, isNull);
    verifyNever(service.getSubscription);
    pending.complete(_sub(total: gb, used: 0));
    await tester.pump();
    await tester.pump();
    expect(find.text('刷新信息'), findsOneWidget);
  });

  testWidgets('客服打开期间显示进度并防止重复点击', (tester) async {
    XboardConfig.bind(
      const XboardConfig(
        subscribeUserAgent: 'test',
        devApiEndpoint: 'https://test.invalid',
        devSubscriptionEndpoint: 'https://test.invalid',
        debug: false,
        kIsTest: true,
        crispWebsiteId: 'test',
      ),
    );
    addTearDown(XboardConfig.resetForTest);
    final driver = _MockCrispDriver();
    final opened = Completer<void>();
    when(() => driver.sessionLoaded).thenAnswer((_) => const Stream.empty());
    when(() => driver.open(any())).thenAnswer((_) => opened.future);
    when(
      () => driver.sessionId(),
    ).thenAnswer((_) => Future<String?>.value('ready'));
    when(() => driver.setString(any(), any())).thenAnswer((_) async {});
    await tester.runAsync(() => CrispSupportService.setDriverForTest(driver));
    await pumpMine(tester, auth: AuthState.unauthenticated);
    await tester.ensureVisible(find.text('在线客服'));
    await tester.runAsync(() => tester.tap(find.text('在线客服')));
    await tester.pump();
    expect(find.text('正在打开客服…'), findsOneWidget);
    await tester.tap(find.text('正在打开客服…'));
    await tester.runAsync(() async {
      opened.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('在线客服'), findsOneWidget);
    verify(() => driver.open(any())).called(1);
  });

  group('客服失败提示与运行组件下载', () {
    setUp(() {
      XboardConfig.bind(
        const XboardConfig(
          subscribeUserAgent: 'test',
          devApiEndpoint: 'https://test.invalid',
          devSubscriptionEndpoint: 'https://test.invalid',
          debug: false,
          kIsTest: true,
          crispWebsiteId: 'test',
        ),
      );
    });
    tearDown(XboardConfig.resetForTest);

    Future<_MockCrispDriver> pumpFailure(
      WidgetTester tester,
      CrispChatFailure failure, {
      AuthState auth = AuthState.unauthenticated,
      XboardService? service,
      bool failProfile = false,
    }) async {
      final driver = _MockCrispDriver();
      when(() => driver.sessionLoaded).thenAnswer((_) => const Stream.empty());
      when(() => driver.open(any())).thenThrow(CrispChatException(failure));
      await tester.runAsync(() => CrispSupportService.setDriverForTest(driver));
      await pumpMine(
        tester,
        auth: auth,
        service: service,
        failProfile: failProfile,
      );
      await tester.ensureVisible(find.text('在线客服'));
      await tester.runAsync(() async {
        await tester.tap(find.text('在线客服'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      // 运行组件确认框等待用户决策时，提交 spinner 仍会转，不能 pumpAndSettle。
      await tester.pump(const Duration(milliseconds: 300));
      return driver;
    }

    List<MethodCall> mockBrowser(
      WidgetTester tester, {
      bool succeeds = true,
      bool throws = false,
      Future<bool>? pending,
    }) {
      final calls = <MethodCall>[];
      CrispSupportService.appImageBrowserOverride = (uri) async {
        calls.add(MethodCall('launch', {'url': uri.toString()}));
        if (throws) throw PlatformException(code: 'launch_failed');
        return pending ?? succeeds;
      };
      addTearDown(() => CrispSupportService.appImageBrowserOverride = null);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        urlChannel,
        (call) async {
          calls.add(call);
          if (throws) throw PlatformException(code: 'launch_failed');
          return pending ?? succeeds;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          urlChannel,
          null,
        ),
      );
      return calls;
    }

    Future<void> pumpSupportIdle(WidgetTester tester) async {
      // Stream cancellation/method-channel completions can cross the real async
      // zone used by the preceding single-flight test. Give them one bounded
      // turn, then assert actual submit completion instead of settling every
      // animation in MineTab (a busy spinner would otherwise wait ten minutes).
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (find.text('在线客服').evaluate().isNotEmpty &&
            find.byType(AlertDialog).evaluate().isEmpty) {
          break;
        }
      }
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('正在打开客服…'), findsNothing);
      expect(find.text('在线客服'), findsOneWidget);
    }

    Future<void> finishToast(WidgetTester tester) async {
      if (find.byType(AlertDialog).evaluate().isNotEmpty) {
        await tester.tap(find.text('取消'));
      }
      await pumpSupportIdle(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('缺少 WebView2 → 说明组件名称；取消不会打开浏览器', (tester) async {
      final calls = mockBrowser(tester);
      await pumpFailure(tester, CrispChatFailure.webView2Unavailable);
      expect(find.text('需要安装客服运行组件'), findsOneWidget);
      expect(
        find.textContaining('Microsoft Edge WebView2 Runtime'),
        findsOneWidget,
      );
      expect(calls, isEmpty);
      await tester.tap(find.text('取消'));
      await pumpSupportIdle(tester);
      expect(find.text('需要安装客服运行组件'), findsNothing);
      expect(find.text('在线客服'), findsOneWidget);
      expect(calls, isEmpty);
    });

    testWidgets('浏览器备用入口只打开访客客服且不携带账号资料', (tester) async {
      final calls = mockBrowser(tester);
      await pumpFailure(tester, CrispChatFailure.sessionNotReady);
      await tester.tap(find.text('浏览器打开'));
      await pumpSupportIdle(tester);
      final uri = Uri.parse((calls.single.arguments as Map)['url'] as String);
      expect(uri.host, 'go.crisp.chat');
      expect(uri.path, '/chat/embed/');
      expect(uri.queryParameters.keys, ['website_id']);
    });

    for (final site in ['brand-a-site', 'brand-b-site']) {
      testWidgets(
        'AppImage $site bypasses unavailable account data and native WebView',
        (tester) async {
          XboardConfig.bind(
            XboardConfig(
              subscribeUserAgent: 'test',
              devApiEndpoint: 'https://test.invalid',
              devSubscriptionEndpoint: 'https://test.invalid',
              debug: false,
              kIsTest: true,
              crispWebsiteId: site,
            ),
          );
          final calls = mockBrowser(tester);
          CrispSupportService.externalBrowserOverride = true;
          addTearDown(() => CrispSupportService.externalBrowserOverride = null);
          final service = _MockService();
          when(
            () => service.getSubscription(),
          ).thenThrow(StateError('must not fetch'));
          final driver = await pumpFailure(
            tester,
            CrispChatFailure.startupFailed,
            auth: AuthState.authenticated,
            service: service,
            failProfile: true,
          );
          expect(calls, hasLength(1));
          final uri = Uri.parse(
            (calls.single.arguments as Map)['url'] as String,
          );
          expect(uri.host, 'go.crisp.chat');
          expect(uri.path, '/chat/embed/');
          expect(uri.queryParameters, {'website_id': site});
          verifyNever(() => driver.open(any()));
          verifyNever(() => service.getSubscription());
          expect(find.byType(AlertDialog), findsNothing);
          await pumpSupportIdle(tester);
        },
      );
    }

    for (final throws in [false, true]) {
      testWidgets('AppImage browser failure ($throws) restores support entry', (
        tester,
      ) async {
        CrispSupportService.externalBrowserOverride = true;
        addTearDown(() => CrispSupportService.externalBrowserOverride = null);
        final calls = mockBrowser(tester, succeeds: false, throws: throws);
        final driver = await pumpFailure(
          tester,
          CrispChatFailure.startupFailed,
        );
        expect(calls, hasLength(1));
        verifyNever(() => driver.open(any()));
        expect(find.byType(AlertDialog), findsNothing);
        await finishToast(tester);
      });
    }

    testWidgets('AppImage browser late failure after page disposal is silent', (
      tester,
    ) async {
      CrispSupportService.externalBrowserOverride = true;
      addTearDown(() => CrispSupportService.externalBrowserOverride = null);
      final launched = Completer<bool>();
      mockBrowser(tester, pending: launched.future);
      await pumpFailure(tester, CrispChatFailure.startupFailed);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      launched.complete(false);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });

    testWidgets('用户点击下载 → 仅用系统浏览器打开微软官方页面', (tester) async {
      final calls = mockBrowser(tester);
      await pumpFailure(tester, CrispChatFailure.webView2Unavailable);
      await tester.tap(find.text('前往下载'));
      await pumpSupportIdle(tester);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'launch');
      final arguments = calls.single.arguments as Map;
      expect(
        arguments['url'],
        'https://developer.microsoft.com/microsoft-edge/webview2/',
      );
      expect(arguments['useWebView'], isFalse);
      expect(arguments['useSafariVC'], isFalse);
      expect(find.text('在线客服'), findsOneWidget);
    });

    for (final throws in [false, true]) {
      testWidgets('浏览器打开${throws ? '抛异常' : '返回失败'} → 显示可操作提示并恢复入口', (
        tester,
      ) async {
        final calls = mockBrowser(tester, succeeds: false, throws: throws);
        await pumpFailure(tester, CrispChatFailure.webView2Unavailable);
        await tester.tap(find.text('前往下载'));
        await pumpSupportIdle(tester);
        expect(calls, hasLength(1));
        expect(find.text('浏览器无法打开，请稍后重试'), findsOneWidget);
        expect(find.text('在线客服'), findsOneWidget);
        await finishToast(tester);
      });
    }

    testWidgets('浏览器迟到失败时页面已销毁 → 静默结束', (tester) async {
      final launched = Completer<bool>();
      mockBrowser(tester, pending: launched.future);
      await pumpFailure(tester, CrispChatFailure.webView2Unavailable);
      await tester.tap(find.text('前往下载'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      launched.complete(false);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('浏览器无法打开，请稍后重试'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('数据目录失败 → 提示存储权限，与网络加载失败区别', (tester) async {
      await pumpFailure(tester, CrispChatFailure.profileUnavailable);
      expect(
        find.textContaining('客服数据无法保存，请检查应用的存储权限或可用空间后重试'),
        findsOneWidget,
      );
      expect(find.textContaining('客服加载失败，请检查网络后重试'), findsNothing);
      expect(find.text('需要安装客服运行组件'), findsNothing);
      await finishToast(tester);
    });

    testWidgets('会话网络未就绪 → 提示检查网络，不引导安装组件', (tester) async {
      await pumpFailure(tester, CrispChatFailure.sessionNotReady);
      expect(find.textContaining('客服加载失败，请检查网络后重试'), findsOneWidget);
      expect(find.textContaining('客服数据无法保存，请检查应用的存储权限或可用空间后重试'), findsNothing);
      expect(find.text('需要安装客服运行组件'), findsNothing);
      await finishToast(tester);
    });

    testWidgets('macOS/Linux 组件不可用 → 不提供 Windows Runtime 下载', (tester) async {
      final calls = mockBrowser(tester);
      await pumpFailure(tester, CrispChatFailure.webViewUnavailable);
      expect(find.textContaining('当前系统的客服组件不可用，请检查应用安装是否完整'), findsOneWidget);
      expect(find.text('需要安装客服运行组件'), findsNothing);
      expect(calls, isEmpty);
      await finishToast(tester);
    });

    for (final failure in [
      CrispChatFailure.windowClosed,
      CrispChatFailure.cancelled,
      CrispChatFailure.notConfigured,
    ]) {
      testWidgets('${failure.name} → 静默结束，保留可点击入口', (tester) async {
        final calls = mockBrowser(tester);
        await pumpFailure(tester, failure);
        await pumpSupportIdle(tester);
        expect(find.textContaining('客服'), findsOneWidget);
        expect(find.text('在线客服'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(calls, isEmpty);
      });
    }
  });

  testWidgets('游客态 → 登录引导卡（R6.10）', (tester) async {
    await pumpMine(tester, auth: AuthState.unauthenticated);
    expect(find.text('未登录'), findsOneWidget);
    expect(find.text('登录后查看套餐、线路和订单'), findsOneWidget);
    expect(find.text('登录 / 注册'), findsOneWidget);
    // 游客保留设置，订单、返佣与教程只读。
    expect(find.text('登录后可见'), findsNWidgets(3));
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('退出登录'), findsNothing);
  });

  testWidgets('320 窄屏双倍字号下游客卡随文字增高，说明和登录按钮互不遮挡', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpMine(tester, auth: AuthState.unauthenticated);
    final surface = find.byKey(const ValueKey('mine-account-surface'));
    final normal = tester.getSize(surface);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pump();
    final card = tester.getRect(surface);
    final description = tester.getRect(find.text('登录后查看套餐、线路和订单'));
    final login = tester.getRect(find.text('登录 / 注册'));
    expect(card.width, normal.width);
    expect(card.height, greaterThanOrEqualTo(normal.height * 2));
    expect(description.bottom, lessThan(login.top));
    expect(login.bottom, lessThan(card.bottom));
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 1280.0]) {
    for (final (label, page) in [('服务条款', TermsPage), ('隐私政策', PrivacyPage)]) {
      testWidgets('游客协议页脚只出现一次，$width 可打开$label', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 1000);
        addTearDown(tester.view.reset);
        await pumpMine(tester, auth: AuthState.unauthenticated);
        expect(find.text('登录即同意'), findsOneWidget);
        expect(find.text('服务条款'), findsOneWidget);
        expect(find.text('隐私政策'), findsOneWidget);
        final link = find.text(label);
        await tester.ensureVisible(link);
        await tester.tap(link);
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('手机三组菜单依次展示，退出位于应用卡外', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1400);
    addTearDown(tester.view.reset);
    await pumpMine(tester, auth: AuthState.authenticated,
        sub: _sub(total: 100 * gb, used: 95 * gb));
    var previous = 0.0;
    for (final label in ['订单与返佣', '我的订单', '邀请返佣', '帮助与支持',
      '使用教程', '打开官网', '应用', '设置', '分享好友', '关于', '退出登录']) {
      final y = tester.getCenter(find.text(label)).dy;
      expect(y, greaterThan(previous), reason: label);
      previous = y;
    }
    expect(find.ancestor(of: find.text('退出登录'), matching: find.byType(XbListCard)),
        findsNothing);
    expect(find.text('已用 95.0%'), findsOneWidget);
  });

  testWidgets('已登录 → 账号卡显示邮箱(掩码)/套餐/用量%', (tester) async {
    await pumpMine(
      tester,
      auth: AuthState.authenticated,
      sub: _sub(total: 100 * gb, used: 37 * gb),
    );
    expect(find.text('demo@example.com'), findsOneWidget);
    expect(find.text('专业版', findRichText: true), findsOneWidget);
    // 紧凑卡：用量% 在流量行右侧「已用 N%」（去掉了原「本月已用流量（已使用 N%）」标签行）。
    expect(find.text('已用 37.0%'), findsOneWidget);
    expect(find.text('退出登录'), findsOneWidget);
    // 邮箱后有复制按钮（已登录账号卡）。
    expect(find.byIcon(Icons.content_copy), findsOneWidget);
  });

  for (final width in [320.0, 390.0, 1280.0]) {
    for (final name in [null, '套餐', '测试套餐' * 5]) {
      testWidgets('$width 无到期日：${name ?? '无套餐'}，邮箱复制可达', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 1000);
        addTearDown(tester.view.reset);
        final sub = _sub(total: name == null ? 0 : gb, used: 0).copyWith(
          planName: name,
          planId: name == null ? null : 1,
          expiredAt: null,
        );
        await pumpMine(tester, auth: AuthState.authenticated, sub: sub);
        expect(find.text(name ?? '未订阅套餐', findRichText: true), findsOneWidget);
        expect(find.text('长期有效'), name == null ? findsNothing : findsOneWidget);
        expect(find.text('登录即同意'), findsNothing);
        expect(tester.getSize(find.text(sub.email)).width, greaterThan(0));
        expect(find.byIcon(Icons.content_copy).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final (planId, total, freshName) in [(1, 0, '专业版'), (null, gb, null)]) {
    testWidgets('桌面账号卡与侧栏在刷新前后忽略无套餐残留信息 id=$planId total=$total', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final previous = _sub(total: total, used: 0).copyWith(
        planId: planId,
        expiredAt: DateTime(2030, 6, 1),
        resetDay: 3,
      );
      final service = _MockService();
      final refresh = Completer<XbResult<XbDomainSubscription>>();
      when(service.getInviteInfo).thenAnswer((_) async => XbSuccess(_inviteInfo(10)));
      when(service.getSubscription).thenAnswer((_) async => XbSuccess(previous));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
          expiryClockProvider.overrideWithValue(() => DateTime(2030, 5, 1)),
          xboardServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp(home: Scaffold(body: Row(children: [
          XbNavRail(currentIndex: 3, onTap: (_) {}, onTapAccount: () {}),
          const Expanded(child: MineTab()),
        ]))),
      ));
      await tester.pumpAndSettle();

      void expectNoPlan() {
        expect(find.text('未订阅套餐', findRichText: true), findsNWidgets(2));
        expect(find.text('专业版', findRichText: true), findsNothing);
        expect(find.textContaining('06-01'), findsNothing);
        expect(find.textContaining('流量重置'), findsNothing);
        expect(find.text('长期有效'), findsNothing);
      }

      expect(find.text(previous.email), findsNWidgets(2));
      expectNoPlan();
      when(service.getSubscription).thenAnswer((_) => refresh.future);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MineTab)),
        listen: false,
      );
      container.invalidate(userProfileProvider);
      await tester.pump();
      expect(find.text('正在同步账号信息'), findsOneWidget);
      expect(find.text('正在同步账号资料…'), findsOneWidget);
      expectNoPlan();

      refresh.complete(XbSuccess(previous.copyWith(
        planId: 1,
        totalBytes: gb,
        planName: freshName,
      )));
      await tester.pumpAndSettle();
      expect(find.text(freshName ?? '套餐', findRichText: true), findsNWidgets(2));
      expect(find.textContaining('06-01'), findsNWidgets(2));
      expect(find.textContaining('流量重置'), findsOneWidget);
    });
  }

  testWidgets('资料同步完成后，账号卡与侧栏同时跨过到期时刻', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final deadline = DateTime(2030, 6, 1, 12);
    const step = Duration(minutes: 1);
    var now = deadline.subtract(step);
    final sub = _sub(total: gb, used: 0).copyWith(expiredAt: deadline);
    final service = _MockService();
    when(service.getInviteInfo).thenAnswer((_) async => XbSuccess(_inviteInfo(10)));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
        expiryClockProvider.overrideWithValue(() => now),
        userProfileProvider.overrideWith((_) async => sub),
        xboardServiceProvider.overrideWithValue(service),
      ],
      child: MaterialApp(home: Scaffold(body: Row(children: [
        XbNavRail(currentIndex: 3, onTap: (_) {}, onTapAccount: () {}),
        const Expanded(child: MineTab()),
      ]))),
    ));
    await tester.pumpAndSettle();
    expect(find.text('剩余1小时'), findsOneWidget);
    expect(find.text('到期 2030-06-01 12:00（剩余1小时）'), findsOneWidget);
    now = deadline;
    await tester.pump(step);
    await tester.pump();
    expect(find.textContaining('剩余1小时'), findsNothing);
    expect(find.text('已过期'), findsOneWidget);
    expect(find.text('已过期 2030-06-01 12:00'), findsOneWidget);
  });

  testWidgets('点复制按钮 → 邮箱写入剪贴板 + toast', (tester) async {
    // 拦截剪贴板平台调用并记录写入值。
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await pumpMine(
      tester,
      auth: AuthState.authenticated,
      sub: _sub(total: 100 * gb, used: 37 * gb),
    );
    await tester.tap(find.byIcon(Icons.content_copy));
    await tester.pump();
    expect(copied, 'demo@example.com', reason: '点复制应把邮箱写入剪贴板');
    expect(find.text('已复制邮箱'), findsOneWidget, reason: 'toast 提示');
    // 消耗 xbToast 的 2s 自动消失 timer,避免 pending timer 报错。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('游客态 → 无复制按钮（无邮箱）', (tester) async {
    await pumpMine(tester, auth: AuthState.unauthenticated);
    expect(find.byIcon(Icons.content_copy), findsNothing);
  });

  testWidgets('用量 <90% → 不显示流量重置入口（R6.3）', (tester) async {
    await pumpMine(
      tester,
      auth: AuthState.authenticated,
      sub: _sub(total: 100 * gb, used: 50 * gb),
    );
    expect(find.text('流量重置'), findsNothing);
  });

  testWidgets('用量 ≥90% → 我的不重复显示首页流量提醒', (tester) async {
    await pumpMine(
      tester,
      auth: AuthState.authenticated,
      sub: _sub(total: 100 * gb, used: 95 * gb),
    );
    expect(find.text('流量重置'), findsNothing);
    expect(find.textContaining('流量即将用尽'), findsNothing);
  });

  testWidgets('已订阅只展示账号资料，购买与续费使用商店', (tester) async {
    await pumpMine(
      tester,
      auth: AuthState.authenticated,
      sub: _sub(total: 100 * gb, used: 10 * gb),
    );
    expect(find.text('续费当前套餐'), findsNothing);
    expect(find.text('购买 / 更改套餐'), findsNothing);
  });

  testWidgets('首次进入我的才读取比例，往返切页复用同一请求', (tester) async {
    final service = _DisplayService();
    final rate = Completer<XbResult<int>>();
    when(service.getCommissionRate).thenAnswer((_) => rate.future);
    final active = ValueNotifier(false);
    addTearDown(active.dispose);
    await tester.pumpWidget(ProviderScope(overrides: [
      authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
      xboardServiceProvider.overrideWithValue(service),
      userProfileProvider.overrideWith((_) async => _sub(total: gb, used: 0)),
    ], child: MaterialApp(home: Scaffold(body: ValueListenableBuilder<bool>(
      valueListenable: active, builder: (_, visible, _) => MineTab(active: visible),
    )))));
    await tester.pump();
    verifyNever(service.getCommissionRate);
    for (final visible in [true, false, true]) {
      active.value = visible;
      await tester.pump();
    }
    rate.complete(const XbSuccess(17));
    await tester.pumpAndSettle();
    expect(find.text('返 17%'), findsOneWidget);
    verify(service.getCommissionRate).called(1);
    verifyNever(service.getInviteInfo);
  });

  for (final (used, label) in [(8999, '89.9'), (9000, '90'), (9999, '99.9'), (10000, '100')]) {
    testWidgets('侧栏用量不提前进入下一档：$used/10000', (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(overrides: [
        authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
        userProfileProvider.overrideWith((_) async => _sub(total: 10000, used: used)),
      ], child: MaterialApp(home: Scaffold(body: XbNavRail(
        currentIndex: 0, onTap: (_) {}, onTapAccount: () {},
      )))));
      await tester.pumpAndSettle();
      expect(find.text('已用 $label%'), findsOneWidget);
    });
  }

  for (final cached in [false, true]) {
    testWidgets('侧栏失败点击重读，成功后点击跳转 cached=$cached', (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = _MockService();
      final fresh = Completer<XbResult<XbDomainSubscription>>();
      var calls = 0;
      var taps = 0;
      final account = _sub(total: gb, used: 0).copyWith(
        expiredAt: DateTime.now().add(const Duration(days: 366)),
      );
      when(service.getSubscription).thenAnswer((_) async {
        if (++calls == 1) return const XbFailure(XbNetwork(XbNetworkKind.unknown, 'offline'));
        return fresh.future;
      });
      await tester.pumpWidget(ProviderScope(overrides: [
        authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
        xboardServiceProvider.overrideWithValue(service),
        staleAccountDisplayProvider.overrideWithValue(cached ? account : null),
      ], child: MaterialApp(home: Scaffold(body: XbNavRail(
        currentIndex: 0, onTap: (_) {}, onTapAccount: () => taps++,
      )))));
      await tester.pumpAndSettle();
      final retry = find.text(cached ? '上次资料 · 点击重试' : '点击重新加载');
      await tester.tap(retry);
      await tester.tap(retry);
      await tester.pump();
      expect(taps, 0);
      expect(calls, 2);
      expect(find.text('正在同步账号信息'), findsOneWidget);
      fresh.complete(XbSuccess(account));
      await tester.pumpAndSettle();
      await tester.tap(find.text('demo@example.com'));
      expect(taps, 1);
      expect(calls, 2);
    });
  }

  testWidgets('已登录只展示接口真实返佣比例，不在我的页生成邀请码', (tester) async {
    final service = _MockService();
    final response = Completer<XbResult<XbInviteInfo>>();
    when(service.getInviteInfo).thenAnswer((_) => response.future);

    await pumpMine(
      tester,
      auth: AuthState.authenticated,
      sub: _sub(total: 100 * gb, used: 10 * gb),
      service: service,
    );
    expect(find.text('邀请返佣'), findsOneWidget);
    expect(find.textContaining(RegExp(r'返 \d+%')), findsNothing);

    response.complete(XbSuccess(_inviteInfo(17)));
    await tester.pumpAndSettle();
    expect(find.text('返 17%'), findsOneWidget);
    expect(find.text('返 20%'), findsNothing);
    verify(service.getInviteInfo).called(1);
    verifyNever(service.generateInviteCode);
  });

  for (final result in <XbResult<XbInviteInfo>>[
    XbSuccess(_inviteInfo(0)),
    const XbFailure(XbNetwork(XbNetworkKind.unknown, 'offline')),
  ]) {
    testWidgets('无可展示的返佣比例（${result.runtimeType}）只保留邀请入口', (tester) async {
      final service = _MockService();
      when(service.getInviteInfo).thenAnswer((_) async => result);

      await pumpMine(
        tester,
        auth: AuthState.authenticated,
        sub: _sub(total: 100 * gb, used: 10 * gb),
        service: service,
      );
      expect(find.text('邀请返佣'), findsOneWidget);
      expect(find.textContaining(RegExp(r'返 \d+%')), findsNothing);
      verifyNever(service.generateInviteCode);
    });
  }

  testWidgets('游客不请求返佣比例', (tester) async {
    final service = _MockService();
    await pumpMine(tester, auth: AuthState.unauthenticated, service: service);
    expect(find.text('邀请返佣'), findsOneWidget);
    expect(find.textContaining(RegExp(r'返 \d+%')), findsNothing);
    verifyNever(service.getInviteInfo);
  });

  testWidgets('首次失败无假资料，提示条刷新时恢复骨架并防重入', (tester) async {
    final svc = _MockService();
    // 重试调用service：延迟后返回失败，骨架应正常撤除。
    when(svc.getSubscription).thenAnswer((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return XbResult.failure(const XbNetwork(XbNetworkKind.unknown, 'down'));
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith(
            () => _FakeAuth(AuthState.authenticated),
          ),
          xboardServiceProvider.overrideWithValue(svc),
        ],
        child: const MaterialApp(home: Scaffold(body: MineTab())),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(find.text('暂未获取账号资料，请刷新重试。'), findsOneWidget);
    expect(find.textContaining('已用 '), findsNothing);
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);

    // 点重新加载后显示骨架，不额外显示同步横幅。
    await tester.tap(find.text('刷新'));
    await tester.pump();
    expect(find.text('正在刷新服务，请稍候…'), findsNothing);
    expect(find.byType(XbSyncBanner), findsNothing);
    expect(find.byType(XbPlanNoticeCard), findsNothing);
    // 重试态与首次加载同样保留账号骨架，无重复购买入口。
    expect(
      find.byType(XbSkeletonBar),
      findsWidgets,
      reason: '重试态保留骨架卡占位（卡片不丢，原型 11d）',
    );
    expect(find.text('续费当前套餐'), findsNothing);

    // 等 getSubscription 落定 + invalidate + setState(_retrying=false)。
    final indicator = tester.widget<XbTabRefreshIndicator>(find.byType(XbTabRefreshIndicator));
    await indicator.onRefresh();
    expect(tester.widget<TextButton>(find.ancestor(
      of: find.text('刷新中…'), matching: find.byWidgetPredicate((w) => w is TextButton),
    )).onPressed, isNull);
    verify(svc.getSubscription).called(2); // initial read + one user retry
    // _retry等待service结果，失败也必须退出骨架忙态。
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(find.byType(XbSyncBanner), findsNothing);
    expect(find.text('账号资料同步失败'), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 30)));

  for (final mode in Brightness.values) {
    testWidgets('320dp $mode：缓存只读显示，卡内刷新不移动菜单，成功后恢复原信息', (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final account = _sub(total: 100 * gb, used: 10 * gb);
      final svc = _MockService();
      final next = Completer<XbResult<XbDomainSubscription>>();
      var reads = 0;
      when(svc.getSubscription).thenAnswer((_) async {
        if (++reads == 1) return const XbFailure(XbNetwork(XbNetworkKind.unknown, 'down'));
        return next.future;
      });
      when(svc.getInviteInfo).thenAnswer((_) async => XbResult.success(_inviteInfo(10)));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
          xboardServiceProvider.overrideWithValue(svc),
          staleAccountDisplayProvider.overrideWithValue(account),
        ],
        child: MaterialApp(theme: ThemeData(brightness: mode),
            home: const Scaffold(body: MineTab())),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text(account.email), findsOneWidget);
      expect(find.text('当前显示上次资料，请刷新重试。'), findsOneWidget);
      final card = find.byKey(const ValueKey('mine-account-surface'));
      final size = tester.getSize(card);
      final menuTop = tester.getTopLeft(find.text('我的订单')).dy;
      expect(find.descendant(of: card, matching: find.text('刷新')), findsOneWidget);
      expect(tester.takeException(), isNull);
      clearInteractions(svc);
      await tester.tap(find.text('刷新'));
      await tester.pump();
      expect(find.text(account.email), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('正在同步账号资料…')), findsOneWidget);
      expect(tester.getSize(card), size);
      expect(tester.getTopLeft(find.text('我的订单')).dy, menuTop);
      expect(find.byType(XbPlanNoticeCard), findsNothing);
      next.complete(XbResult.success(account.copyWith(email: 'fresh@example.invalid')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.text('fresh@example.invalid'), findsOneWidget);
      expect(tester.getSize(card), size);
      expect(tester.getTopLeft(find.text('我的订单')).dy, menuTop);
      expect(find.byType(XbPlanNoticeCard), findsNothing);
      verify(svc.getSubscription).called(1);
      verifyNoMoreInteractions(svc);
      expect(tester.takeException(), isNull);
    });
  }

  group('在线客服入口（D9 Crisp，按 crispWebsiteId 显隐）', () {
    tearDown(XboardConfig.resetForTest);

    testWidgets('crispWebsiteId 空（默认）→ 入口隐藏', (tester) async {
      // 占位默认 crispWebsiteId='' → CrispSupportService.isEnabled false。
      await pumpMine(
        tester,
        auth: AuthState.authenticated,
        sub: _sub(total: 100 * gb, used: 10 * gb),
      );
      expect(find.text('在线客服'), findsNothing);
    });

    testWidgets('已登录客服使用 flavor 的站点和当前账号资料', (tester) async {
      CrispSupportService.externalBrowserOverride = false;
      addTearDown(() => CrispSupportService.externalBrowserOverride = null);
      XboardConfig.bind(
        const XboardConfig(
          subscribeUserAgent: 'x flclash',
          devApiEndpoint: 'https://x',
          devSubscriptionEndpoint: 'https://x',
          debug: false,
          kIsTest: true,
          crispWebsiteId: 'ws-abc-123',
        ),
      );
      final driver = _MockCrispDriver();
      when(() => driver.open(any())).thenAnswer((_) async {});
      // timeout 的回调会返回 null，mock 也须保留驱动可空的 Future 类型。
      when(() => driver.sessionId()).thenAnswer(
        (_) => Future<String?>.value('ready'),
      );
      when(() => driver.setString(any(), any())).thenAnswer((_) async {});
      await tester.runAsync(() => CrispSupportService.setDriverForTest(driver));
      await pumpMine(
        tester,
        auth: AuthState.authenticated,
        sub: _sub(total: 100 * gb, used: 10 * gb),
      );
      expect(find.text('在线客服'), findsOneWidget);
      await tester.ensureVisible(find.text('在线客服'));
      verifyNever(() => driver.open(any()));
      verifyNever(() => driver.setString(any(), any()));
      // Crisp 的串行队列以真实异步运行；让点击和会话清理在同一异步区完成。
      await tester.runAsync(() async {
        final cancelled = Completer<void>();
        final sessions = StreamController<void>.broadcast(
          onCancel: cancelled.complete,
        );
        when(() => driver.sessionLoaded).thenAnswer((_) => sessions.stream);
        try {
          await tester.tap(find.text('在线客服'));
          await cancelled.future.timeout(
            const Duration(seconds: 2),
            onTimeout: () => throw StateError('客服会话监听未在打开后清理'),
          );
        } finally {
          await sessions.close();
        }
        // onCancel 在服务的 finally 内触发；让提交守卫也完成复位。
        await Future<void>(() {});
      });
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);
      expect(find.text('正在打开客服…'), findsNothing);
      expect(find.text('在线客服'), findsOneWidget);

      final config =
          verify(() => driver.open(captureAny())).captured.single as CrispConfig;
      expect(config.websiteID, 'ws-abc-123');
      expect(config.user?.email, 'demo@example.com');
      verify(() => driver.setString('Email', 'demo@example.com')).called(1);
    });

    testWidgets('crispWebsiteId 有值 → 游客也显示入口', (tester) async {
      XboardConfig.bind(
        const XboardConfig(
          subscribeUserAgent: 'x flclash',
          devApiEndpoint: 'https://x',
          devSubscriptionEndpoint: 'https://x',
          debug: false,
          kIsTest: true,
          crispWebsiteId: 'ws-abc-123',
        ),
      );
      await pumpMine(tester, auth: AuthState.unauthenticated);
      expect(find.text('在线客服'), findsOneWidget);
    });
  });
}
