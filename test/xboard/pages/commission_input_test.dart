import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/pages/invite_commission_page.dart';
import 'package:fl_clash/xboard/pages/commission_records_page.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/providers/invite_provider.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/network_recovery_provider.dart';
import 'package:fl_clash/xboard/providers/share_link_provider.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';

class _Service extends Mock implements XboardService {}
class _Auth extends AuthStateNotifier {
  @override
  AuthState build() => AuthState.authenticated;
}

void main() {
  for (final uncertain in [false, true]) {
    testWidgets('首次无码只创建一次，确认有效后才开放官网分享：结果待确认=$uncertain', (tester) async {
      final service = _Service();
      var reads = 0, saves = 0;
      var used = false;
      when(service.getInviteInfo).thenAnswer((_) async => XbSuccess(XbInviteInfo(
        code: ++reads == 1 || used ? null : saves == 2 ? 'NextCode' : 'NewCode8',
        registeredCount: 0, pendingYuan: 0, totalYuan: 0,
        commissionRate: 10, commissionBalanceYuan: 0, accountBalanceYuan: 0,
      )));
      when(service.generateInviteCode).thenAnswer((_) async {
        saves++;
        if (uncertain && saves == 1) {
          return const XbFailure(XbUnconfirmed('generateInviteCode', '结果待确认'));
        }
        used = false;
        return XbSuccess(saves == 2 ? 'NextCode' : 'NewCode8');
      });
      final writes = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') writes.add(call.arguments['text'] as String);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      tester.view.physicalSize = const Size(1100, 1150);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authStateProvider.overrideWith(_Auth.new),
          xboardServiceProvider.overrideWithValue(service),
          commissionRecordsProvider.overrideWith((_) async => []),
          shareLinkProvider.overrideWith((_) async => const XbShareLink(enabled: false, primaryUrl: '', backupUrl: '')),
          officialSitesProvider.overrideWith((_) async => [
            XbOfficialSite(region: XbSiteRegion.china, name: '国内站', base: Uri.parse('https://site.test/sub/')),
          ]),
        ],
        child: const MaterialApp(home: InviteCommissionPage()),
      ));
      await tester.pumpAndSettle();
      if (uncertain) {
        expect(find.text('国内站'), findsNothing);
        expect(find.text('取得有效邀请码后，才可复制官网邀请链接。'), findsOneWidget);
        await tester.tap(find.text('生成结果未确认，查询邀请码'));
        await tester.pumpAndSettle();
      }
      expect(find.text('国内站'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '复制'));
      await tester.pump();
      expect(writes, ['https://site.test/sub/account/create/?code=NewCode8\n\n邀您使用，登录注册，然后下载APP即可用']);
      expect(saves, 1);
      expect(reads, 2);
      used = true;
      await tester.tap(find.text('刷新邀请码'));
      await tester.pumpAndSettle();
      expect(find.text('国内站'), findsNothing);
      expect(saves, 1);
      expect(find.text('重新获取邀请码'), findsOneWidget);
      await tester.tap(find.text('重新获取邀请码'));
      await tester.pumpAndSettle();
      expect(saves, 2);
      expect(find.text('NextCode'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '复制'));
      await tester.pump();
      expect(writes.last, 'https://site.test/sub/account/create/?code=NextCode\n\n邀您使用，登录注册，然后下载APP即可用');
    });
  }

  test('官网列表丢弃前一会话的在途请求和迟到结果', () async {
    final service = _Service();
    final session = Provider((_) => CommissionSession(1));
    final pending = Completer<XbResult<List<XbOfficialSite>>>();
    final active = <bool Function()>[];
    final latest = XbOfficialSite(region: XbSiteRegion.overseas, name: '新站', base: Uri.parse('https://new.test'));
    when(() => service.getOfficialSites(isActive: any(named: 'isActive'))).thenAnswer((call) async {
      active.add(call.namedArguments[#isActive] as bool Function());
      if (active.length == 1) return pending.future;
      return XbSuccess([latest]);
    });
    final scope = ProviderContainer(overrides: [
      bootstrapReadyProvider.overrideWithBuild((_, _) => true),
      xboardServiceProvider.overrideWithValue(service),
      commissionSessionProvider.overrideWith((ref) => ref.watch(session)),
    ]);
    addTearDown(scope.dispose);
    final subscription = scope.listen(officialSitesProvider, (_, _) {}, fireImmediately: true);
    expect(active.single(), isTrue);
    scope.invalidate(session);
    expect(await scope.read(officialSitesProvider.future), [latest]);
    expect(active.first(), isFalse);
    pending.complete(const XbSuccess([]));
    await scope.pump();
    expect(subscription.read().requireValue, [latest]);
    subscription.close();
    await scope.pump();
    expect(active.last(), isFalse);
  });

  testWidgets('320 宽双倍字号下两种余额与操作均可见', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        inviteInfoProvider.overrideWith((_) async => const XbInviteInfo(
          code: 'fixture', registeredCount: 1, pendingYuan: 0, totalYuan: 200,
          commissionRate: 10, commissionBalanceYuan: 200, accountBalanceYuan: 75,
        )),
        commissionRecordsProvider.overrideWith((_) async => []),
        officialSitesProvider.overrideWith((_) async => [
          XbOfficialSite(region: XbSiteRegion.hongKong, name: '香港官网长名称示例', base: Uri.parse('https://hk.example.org/long/path')),
        ]),
        shareLinkProvider.overrideWith((_) async =>
            const XbShareLink(enabled: false, primaryUrl: '', backupUrl: '')),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const InviteCommissionPage(),
      ),
    ));
    await tester.pumpAndSettle();
    for (final label in ['佣金余额', '账户余额', '佣金提现', '划转到余额']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    await tester.scrollUntilVisible(find.text('香港官网长名称示例'), 180, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('香港官网长名称示例').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('返佣宽窗按当前页逐笔分值合计，缩窄后恢复单列', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        commissionRecordsProvider.overrideWith((_) async => [
          for (final (id, cents) in [(1, 10), (2, 20), (3, 1001)])
            XbCommissionRecord(id: id, amountCents: cents, createdAt: DateTime(2026)),
        ]),
      ],
      child: const MaterialApp(home: CommissionRecordsPage()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('本页返佣 · 3 条记录'), findsOneWidget);
    expect(find.text('+¥10.31'), findsOneWidget);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    expect(find.text('+¥10.31'), findsNothing);
    expect(find.text('套餐订单返佣'), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('大额返佣逐笔与合计保留原始整数分', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        commissionRecordsProvider.overrideWith((_) async => [
          XbCommissionRecord(id: 1, amountCents: 9007199254740990, createdAt: DateTime(2026)),
          XbCommissionRecord(id: 2, amountCents: 1, createdAt: DateTime(2026)),
        ]),
      ],
      child: const MaterialApp(home: CommissionRecordsPage()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('+¥90071992547409.90'), findsOneWidget);
    expect(find.text('+¥0.01'), findsOneWidget);
    expect(find.text('+¥90071992547409.91'), findsOneWidget);
  });

  for (final (id, amount) in [
    (1, 100), (1, 200), (0, 100), (2, 0), (2, -100),
    (9007199254740992, 100), (2, 9007199254740991),
  ]) {
    testWidgets('异常流水整页拒绝并可重试：$id / $amount', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var retry = false;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          commissionRecordsProvider.overrideWith((_) async => [
            XbCommissionRecord(id: 1, amountCents: 100, createdAt: DateTime(2026)),
            XbCommissionRecord(id: retry ? 2 : id,
                amountCents: retry ? 29 : amount, createdAt: DateTime(2026)),
          ]),
        ],
        child: const MaterialApp(home: CommissionRecordsPage()),
      ));
      await tester.pumpAndSettle();
      expect(find.text('加载返佣记录失败'), findsOneWidget);
      expect(find.textContaining('本页返佣'), findsNothing);
      expect(find.textContaining('+¥'), findsNothing);
      tester.view.physicalSize = const Size(390, 800);
      await tester.pumpAndSettle();
      expect(find.text('套餐订单返佣'), findsNothing);
      expect(find.text('暂无返佣记录'), findsNothing);
      retry = true;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('套餐订单返佣'), findsNWidgets(2));
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(find.text('+¥1.29'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('返佣刷新遇到重复记录只保留有明确提示的上次合计', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var duplicate = false;
    final container = ProviderContainer(overrides: [
      commissionRecordsProvider.overrideWith((_) async => [
        for (final id in [1, if (duplicate) 1])
          XbCommissionRecord(id: id, amountCents: 100, createdAt: DateTime(2026)),
      ]),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container,
        child: const MaterialApp(home: CommissionRecordsPage())));
    await tester.pumpAndSettle();
    duplicate = true;
    container.invalidate(commissionRecordsProvider);
    await tester.pumpAndSettle();
    expect(find.textContaining('当前显示上次数据'), findsOneWidget);
    expect(find.text('本页返佣 · 1 条记录'), findsOneWidget);
    expect(find.text('+¥2.00'), findsNothing);
  });

  testWidgets('返佣首读失败后只读恢复，慢分享不挡主内容，也不自动生成邀请码', (tester) async {
    final service = _Service();
    final share = Completer<XbShareLink>();
    var reads = 0;
    when(service.getInviteInfo).thenAnswer((_) async => ++reads == 1
        ? const XbFailure(XbNetwork(XbNetworkKind.timeout, 'offline'))
        : const XbSuccess(XbInviteInfo(code: null, registeredCount: 3,
            pendingYuan: 0, totalYuan: 1, commissionRate: 5,
            commissionBalanceYuan: 1, accountBalanceYuan: 0)));
    final container = ProviderContainer(overrides: [
      authStateProvider.overrideWith(_Auth.new),
      xboardServiceProvider.overrideWithValue(service),
      commissionRecordsProvider.overrideWith((_) async => []),
      shareLinkProvider.overrideWith((_) => share.future),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container,
        child: const MaterialApp(home: InviteCommissionPage())));
    await tester.pumpAndSettle();
    container.read(networkRecoveryProvider.notifier).publish();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('佣金余额'), findsOneWidget);
    verifyNever(service.generateInviteCode);
    share.completeError(const XbNetwork(XbNetworkKind.timeout, 'offline'));
    await tester.pumpAndSettle();
    expect(find.textContaining('分享链接加载失败'), findsOneWidget);
    expect(find.text('佣金余额'), findsOneWidget);
  });

  testWidgets('单次码分享后回到前台只读核验，失败或已使用时不再提供旧码', (tester) async {
    tester.view.physicalSize = const Size(1100, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = _Service();
    XbInviteInfo info(String? code) => XbInviteInfo(
      code: code, registeredCount: 1, pendingYuan: 0, totalYuan: 1,
      commissionRate: 10, commissionBalanceYuan: 1, accountBalanceYuan: 0,
    );
    final refresh = Completer<XbResult<XbInviteInfo>>();
    var reads = 0;
    when(service.getInviteInfo).thenAnswer((_) async {
      reads++;
      if (reads == 1) return XbSuccess(info('SingleUse'));
      if (reads == 2) return refresh.future;
      return XbSuccess(info(null));
    });
    final writes = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authStateProvider.overrideWith(_Auth.new),
        xboardServiceProvider.overrideWithValue(service),
        commissionRecordsProvider.overrideWith((_) async => []),
        officialSitesProvider.overrideWith((_) async => [
          XbOfficialSite(region: XbSiteRegion.china, name: '国内站', base: Uri.parse('https://cn.test/')),
        ]),
        shareLinkProvider.overrideWith((_) async => const XbShareLink(
          enabled: true, primaryUrl: 'https://download.example/', backupUrl: 'https://backup.example/',
        )),
      ],
      child: const MaterialApp(home: InviteCommissionPage()),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('无限次'), findsNothing);
    expect(find.textContaining('再次分享前请刷新'), findsOneWidget);
    expect(find.text('主要地址'), findsOneWidget);
    expect(find.text('国内站'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '复制'));
    await tester.pump();
    expect(writes, ['SingleUse']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    void expectBlocked() {
      expect(find.text('佣金余额'), findsOneWidget);
      expect(find.text('SingleUse'), findsNothing);
      expect(find.text('已生效'), findsNothing);
      expect(find.text('主要地址'), findsNothing);
      expect(find.text('备用地址'), findsNothing);
      expect(find.text('国内站'), findsNothing);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '复制')).onPressed, isNull);
    }
    expectBlocked();
    refresh.complete(const XbFailure(XbNetwork(XbNetworkKind.timeout, 'offline')));
    await tester.pumpAndSettle();
    expectBlocked();
    expect(find.textContaining('当前显示上次数据'), findsOneWidget);
    await tester.tap(find.text('刷新邀请码'));
    await tester.pumpAndSettle();
    expectBlocked();
    expect(find.text('重新获取邀请码'), findsOneWidget);
    expect(reads, 3);
    verifyNever(service.generateInviteCode);
    expect(writes, ['SingleUse']);
  });

  test('只读核对与资金操作互斥；核对成功不解除原操作锁', () async {
    final session = CommissionSession(3);
    final outstanding = Completer<void>();
    final first = session.backgroundRead(() => outstanding.future);
    expect(session.acquire(), isTrue);
    var settled = false;
    final ready = session.readersDone.then((_) => settled = true);
    await Future<void>.value();
    expect(settled, isFalse);
    outstanding.complete();
    await first;
    await ready;
    var ran = false;
    final delayed = session.backgroundRead(() async => ran = true);
    await Future<void>.value();
    expect(ran, isFalse);
    session.markUnknown('划转', 29);
    session.release();
    await delayed;
    expect(session.acquire(), isFalse);
    expect(session.acquire(reconciliation: true), isTrue);
    session.release();
    expect(session.acquire(), isFalse);
  });
  for (final (size, expected) in [
    (7, '共 7 条'),
    (commissionRecordsPageSize, '至少 $commissionRecordsPageSize 条'),
    (0, null), // SDK 可能把缺失的 data 折叠为空列表。
    (-1, null), // 接口失败不阻挡记录入口。
  ]) {
    testWidgets('邀请说明使用真实比例，记录入口只显示可核实数量 $size', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          inviteInfoProvider.overrideWith((_) async => const XbInviteInfo(
            code: 'fixture',
            registeredCount: 975,
            pendingYuan: 0,
            totalYuan: 10,
            commissionRate: 37,
            commissionBalanceYuan: 10,
            accountBalanceYuan: 0,
          )),
          shareLinkProvider.overrideWith((_) async =>
              const XbShareLink(enabled: false, primaryUrl: '', backupUrl: '')),
          commissionRecordsProvider.overrideWith((_) async {
            if (size < 0) throw StateError('fixture unavailable');
            return [
              for (var i = 1; i <= size; i++)
                XbCommissionRecord(id: i, amountCents: 100, createdAt: DateTime(2026)),
            ];
          }),
        ],
        child: const MaterialApp(home: InviteCommissionPage()),
      ));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('我的邀请码').first, 160);
      expect(find.text('我的邀请码'), findsOneWidget);
      if (size == 7) {
        final copy = find.text('复制');
        final painted = find.ancestor(of: copy, matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox && w.child is FilledButton && w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).gradient is LinearGradient,
        ));
        expect(painted, findsOneWidget);
        String? copied;
        final release = Completer<void>();
        var writes = 0;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            writes++;
            copied = call.arguments['text'] as String?;
            await release.future;
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
        await tester.ensureVisible(copy);
        await tester.tap(copy);
        await tester.pump();
        expect(copied, 'fixture');
        final busy = find.text('正在复制…');
        expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '正在复制…')).onPressed, isNull);
        await tester.tap(busy);
        expect(writes, 1);
        release.complete();
        await tester.pumpAndSettle();
        expect(find.text('已复制'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(copy, findsOneWidget);
      }
      await tester.scrollUntilVisible(find.text('查看返佣记录'), 320);
      await tester.pumpAndSettle();
      expect(find.textContaining('订单金额 37% 的返佣', findRichText: true), findsOneWidget);
      if (expected == null) {
        expect(find.textContaining(RegExp(r'(共|至少) \d+ 条')), findsNothing);
      } else {
        expect(find.text(expected), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final brand in ['brand_a', 'brand_b']) {
    testWidgets('$brand commission decimal input validation', (tester) async {
      tester.view.physicalSize = const Size(1280, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      XboardConfig.bind(
        XboardConfig(
          appName: brand,
          flavorId: brand,
          subscribeUserAgent: 'fixture',
          devApiEndpoint: '',
          devSubscriptionEndpoint: '',
          debug: true,
          kIsTest: true,
          formA: true,
        ),
      );
      addTearDown(XboardConfig.resetForTest);
      final service = _Service();
      var canReadBalance = false;
      when(service.getInviteInfo).thenAnswer((_) async => !canReadBalance
          ? const XbFailure(XbNetwork(XbNetworkKind.timeout, 'fixture offline'))
          : const XbSuccess(
        XbInviteInfo(code: 'fixture', registeredCount: 0, pendingYuan: 0,
          totalYuan: 10, commissionRate: 10, commissionBalanceYuan: 10,
          accountBalanceYuan: 0),
      ));
      when(() => service.getCommissionRecords(pageSize: commissionRecordsPageSize))
          .thenAnswer((_) async => const XbSuccess(<XbCommissionRecord>[]));
      when(() => service.transferCommissionToBalance(any())).thenAnswer(
        (_) async => const XbFailure(
          XbBusiness(XbBusinessKind.generic, 'fixture rejection', null),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith(_Auth.new),
            xboardServiceProvider.overrideWithValue(service),
            commissionRecordsProvider.overrideWith((_) async => []),
            inviteInfoProvider.overrideWith(
              (ref) async => const XbInviteInfo(
                code: 'fixture',
                registeredCount: 0,
                pendingYuan: 0,
                totalYuan: 10,
                commissionRate: 10,
                commissionBalanceYuan: 10,
                accountBalanceYuan: 0,
              ),
            ),
            shareLinkProvider.overrideWith(
              (ref) async => const XbShareLink(
                enabled: false,
                primaryUrl: '',
                backupUrl: '',
              ),
            ),
          ],
          child: const MaterialApp(home: InviteCommissionPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('划转到余额'));
      await tester.pumpAndSettle();
      expect(find.text('划转金额'), findsOneWidget);
      for (final label in ['划转金额', '账户余额']) {
        final field = find.descendant(of: find.byType(AlertDialog), matching: find.text(label));
        final shell = find.ancestor(of: field, matching: find.byType(Container)).first;
        final box = tester.widget<Container>(shell).decoration! as BoxDecoration;
        expect(box.color, XbTokens.light.actionSurface);
        expect(box.border?.top.color, XbTokens.light.actionEdge);
      }
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '10.00');
      for (final bad in [
        'NaN',
        'Infinity',
        '1.001',
        '0',
        '-1',
        '1e1',
        '10.01',
      ]) {
        await tester.enterText(find.byType(TextField), bad);
        await tester.tap(find.text('确认划转'));
        await tester.pumpAndSettle();
      }
      verifyNever(() => service.transferCommissionToBalance(any()));
      await tester.enterText(find.byType(TextField), '0.29');
      await tester.tap(find.text('确认划转'));
      await tester.pumpAndSettle();
      expect(find.textContaining('未提交划转'), findsOneWidget);
      verifyNever(() => service.transferCommissionToBalance(any()));
      canReadBalance = true;
      await tester.tap(find.text('确认划转'));
      await tester.pumpAndSettle();
      verify(() => service.transferCommissionToBalance(0.29)).called(1);
      when(() => service.transferCommissionToBalance(0.30)).thenAnswer((_) async =>
          const XbSuccess(true));
      await tester.enterText(find.byType(TextField), '0.30');
      await tester.tap(find.text('确认划转'));
      await tester.pumpAndSettle();
      verify(() => service.transferCommissionToBalance(0.30)).called(1);
      expect(find.text('确认划转'), findsNothing);
      await tester.tap(find.text('划转到余额'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '0.29');
      when(() => service.transferCommissionToBalance(0.29)).thenAnswer((_) async =>
        const XbFailure(XbUnconfirmed('transferCommissionToBalance', 'fixture')));
      await tester.tap(find.text('确认划转'));
      await tester.pumpAndSettle();
      expect(find.textContaining('划转结果尚未确认'), findsOneWidget);
      expect(find.text('确认划转'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('划转到余额'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('只读核对余额和流水'));
      await tester.pumpAndSettle();
      expect(find.textContaining('佣金余额：¥10.00'), findsOneWidget);
      expect(find.text('确认划转'), findsNothing);
      verify(() => service.transferCommissionToBalance(0.29)).called(1);
      verify(() => service.getCommissionRecords(pageSize: commissionRecordsPageSize)).called(1);
      verifyNever(() => service.withdrawCommission(method: any(named: 'method'), account: any(named: 'account')));
      expect(tester.takeException(), isNull);
    });
  }
}
