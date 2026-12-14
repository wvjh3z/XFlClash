import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_notice.dart';
import 'package:fl_clash/xboard/providers/notice_provider.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/network_recovery_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fl_clash/xboard/providers/display_snapshot.dart';
import 'package:fl_clash/xboard/util/notice_read_store.dart';
import 'package:fl_clash/xboard/widgets/xb_announcement.dart';
import 'package:fl_clash/xboard/shell/tabs/home/home_tab.dart' show XbHomeSyncNotice;
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';

class _Service extends Mock implements XboardService {}

class _Store extends NoticeReadStore {
  final requests = <Completer<void>>[];
  final owners = <String>[];
  final batches = <List<int>>[];
  @override
  Future<void> markRead(List<XbNotice> notices, {required String userIdHash}) {
    batches.add([for (final notice in notices) notice.id]);
    owners.add(userIdHash);
    final request = Completer<void>();
    requests.add(request);
    return request.future;
  }
}
void main() {
  for (final width in [390.0, 1000.0]) {
    testWidgets('live unread opens on visible home only; same version stays read ($width)', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 900);
      addTearDown(t.view.reset);
      final visible = ValueNotifier(false);
      addTearDown(visible.dispose);
      final store = _Store();
      var version = 1;
      final c = ProviderContainer(overrides: [
        noticeReadStoreProvider.overrideWithValue(store),
        noticeStateProvider.overrideWith((_) async => XbNoticeState(
          userIdHash: 'owner', unreadIds: {1, 2},
          notices: [XbNotice(id: 2, title: '更早未读', content: '旧正文',
              createdAt: DateTime(2025), updatedAt: 1),
            XbNotice(id: 3, title: '更晚但已读', content: '历史正文',
              createdAt: DateTime(2026, 2), updatedAt: 1),
            XbNotice(id: 1, title: '版本 $version', content: '正文',
              createdAt: DateTime(2026), updatedAt: version)],
        )),
      ]);
      addTearDown(c.dispose);
      c.read(bootstrapReadyProvider.notifier).set(true);
      c.read(authStateProvider.notifier).markAuthenticated();
      await t.pumpWidget(UncontrolledProviderScope(container: c, child: MaterialApp(
        home: ValueListenableBuilder<bool>(valueListenable: visible,
          builder: (_, enabled, child) => TickerMode(enabled: enabled, child: child!),
          child: const XbNoticePill()),
      )));
      await t.pumpAndSettle();
      expect(store.requests, isEmpty);
      visible.value = true;
      await t.pumpAndSettle();
      expect(find.text('版本 1', findRichText: true), findsOneWidget);
      expect(find.text('公告详情'), findsOneWidget);
      expect(find.text('正文', findRichText: true), findsWidgets);
      expect(store.batches, [[1]]);
      await t.tap(find.text('我知道了'));
      await t.pumpAndSettle();
      c.invalidate(noticeStateProvider);
      await t.pumpAndSettle();
      expect(find.text('公告列表'), findsNothing, reason: '同批次不重复提醒');
      expect(find.text('公告详情'), findsNothing, reason: '关闭后不连弹旧未读');
      expect(store.batches, [[1]]);
      await t.tap(find.text('查看公告'));
      await t.pumpAndSettle();
      expect(t.getSemantics(find.text('全部')).getSemanticsData().flagsCollection.isSelected.name, 'isTrue');
      expect(find.text('公告列表'), findsOneWidget);
      await t.tap(find.text('版本 1', findRichText: true)); await t.pumpAndSettle();
      expect(store.batches, [[1]]);
      store.requests.single.complete();
      await t.tap(find.text('返回列表')); await t.pumpAndSettle();
      expect(find.text('未读 1'), findsOneWidget);
      await t.tap(find.text('我知道了'));
      await t.pumpAndSettle();
      c.invalidate(noticeStateProvider);
      await t.pumpAndSettle();
      expect(find.text('公告列表'), findsNothing);
      version++;
      c.invalidate(noticeStateProvider);
      await t.pumpAndSettle();
      expect(find.text('版本 2', findRichText: true), findsOneWidget);
      expect(find.text('公告详情'), findsOneWidget);
      expect(store.requests.length, 2);
      store.requests.last.complete();
      await t.tap(find.text('返回列表'));
      await t.pumpAndSettle();
      await t.tap(find.text('更早未读', findRichText: true));
      await t.pumpAndSettle();
      store.requests.last.complete();
      await t.tap(find.text('返回列表'));
      await t.pumpAndSettle();
      expect(find.text('公告已全部读完'), findsOneWidget);
      await t.tap(find.text('查看全部公告'));
      await t.pumpAndSettle();
      expect(find.text('更晚但已读', findRichText: true), findsOneWidget);
      expect(store.batches, [[1], [1], [2]]);
      await t.pumpWidget(const SizedBox());
    });
  }
  testWidgets('API 恢复先于公告首读失败，只补读一次且无需手点', (tester) async {
    final service = _Service();
    final slow = Completer<XbResult<List<XbNotice>>>();
    var calls = 0;
    when(service.getNotices).thenAnswer((_) async => ++calls == 1
        ? slow.future : const XbSuccess(<XbNotice>[]));
    final c = ProviderContainer(overrides: [xboardServiceProvider.overrideWithValue(service)]);
    addTearDown(c.dispose);
    c.read(bootstrapReadyProvider.notifier).set(true);
    c.read(authStateProvider.notifier).markAuthenticated();
    await tester.pumpWidget(UncontrolledProviderScope(container: c,
      child: const MaterialApp(home: Scaffold(body: XbNoticePill()))));
    c.read(networkRecoveryProvider.notifier).publish();
    expect(calls, 1);
    slow.complete(const XbFailure(XbNetwork(XbNetworkKind.cancelled, 'network changed')));
    await tester.pumpAndSettle();
    expect(find.text('公告重试'), findsNothing);
    expect(calls, 2);
  });
  testWidgets('公告读取失败显示重试，恢复后的成功空列表才隐藏提示', (tester) async {
    final service = _Service();
    var calls = 0;
    when(service.getNotices).thenAnswer((_) async => ++calls == 1
        ? const XbFailure<List<XbNotice>>(XbNetwork(XbNetworkKind.connectionFailed, 'offline'))
        : const XbSuccess(<XbNotice>[]));
    final container = ProviderContainer(overrides: [xboardServiceProvider.overrideWithValue(service),
      userProfileProvider.overrideWith((_) async => const XbDomainSubscription(email: 'test', uuid: 'fixture', totalBytes: 0, usedBytes: 0))]);
    addTearDown(container.dispose);
    container.read(bootstrapReadyProvider.notifier).set(true);
    container.read(authStateProvider.notifier).markAuthenticated();
    await tester.pumpWidget(UncontrolledProviderScope(container: container,
        child: const MaterialApp(home: Scaffold(body: Column(children: [XbNoticePill(), XbHomeSyncNotice()])))));
    await tester.pumpAndSettle();
    expect(find.text('公告暂未更新'), findsOneWidget);
    container.read(networkRecoveryProvider.notifier).publish();
    await tester.pumpAndSettle();
    expect(find.text('公告暂未更新'), findsNothing);
    expect(find.text('查看公告'), findsNothing);
    container.read(networkRecoveryProvider.notifier).publish();
    await tester.pumpAndSettle();
    expect(calls, 2);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('visible polling, hidden pause, one resume read and capped retry delays', (t) async {
    var reads=0, fail=false;
    final service=_Service();
    when(service.getNotices).thenAnswer((_) async {
      reads++;
      return fail ? const XbFailure(XbNetwork(XbNetworkKind.connectionFailed,'offline')) : const XbSuccess(<XbNotice>[]);
    });
    final c=ProviderContainer(overrides:[xboardServiceProvider.overrideWithValue(service),
      noticeClockProvider.overrideWithValue(t.binding.clock.now)]);
    addTearDown(c.dispose);
    c.read(bootstrapReadyProvider.notifier).set(true);c.read(authStateProvider.notifier).markAuthenticated();
    await t.pumpWidget(UncontrolledProviderScope(container:c, child: const MaterialApp(home: XbNoticePill())));
    await t.pumpAndSettle();expect(reads,1);
    await t.pump(const Duration(minutes:5));await t.pump();expect(reads,2);
    Future<void> life(AppLifecycleState state) async {t.binding.handleAppLifecycleStateChanged(state);await t.pump(Duration.zero);}
    await life(AppLifecycleState.inactive);await life(AppLifecycleState.hidden);
    await t.pump(const Duration(hours:2));expect(reads,2);
    await life(AppLifecycleState.inactive);await life(AppLifecycleState.resumed);await t.pump();expect(reads,3);
    await life(AppLifecycleState.inactive);await life(AppLifecycleState.resumed);await t.pump();expect(reads,3);
    fail=true;await t.pump(const Duration(minutes:5));await t.pump();expect(reads,4);
    for(final delay in [1,2,4,8,16,30,30]) {
      final before=reads;
      await t.pump(Duration(minutes:delay)-const Duration(seconds:1));expect(reads,before);
      await t.pump(const Duration(seconds:1));await t.pump();expect(reads,before+1);
    }
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('hidden home defers initial read; cold cache survives network failure and is isolated', (t) async {
    SharedPreferences.setMockInitialValues({});
    final cached = XbNotice(id: 7,title: '缓存公告',content:'缓存正文',createdAt: DateTime(2026),updatedAt: 1);
    await NoticeReadStore().saveSnapshot('account-A', [cached], 'owner-A');
    expect(await NoticeReadStore().loadSnapshot('account-B'), isNull);
    final service = _Service();
    final pending = Completer<XbResult<List<XbNotice>>>();
    var reads = 0;
    when(service.getNotices).thenAnswer((_) { reads++; return pending.future; });
    final c = ProviderContainer(overrides: [xboardServiceProvider.overrideWithValue(service),
      displaySnapshotKeyProvider.overrideWithValue('account-A')]);
    addTearDown(c.dispose);
    c.read(bootstrapReadyProvider.notifier).set(true);c.read(authStateProvider.notifier).markAuthenticated();
    final visible = ValueNotifier(false); addTearDown(visible.dispose);
    await t.pumpWidget(UncontrolledProviderScope(container:c, child: MaterialApp(home:
      ValueListenableBuilder<bool>(valueListenable:visible,builder:(_,v,child)=>TickerMode(enabled:v,child:child!),child:const XbNoticePill()))));
    await t.pump(const Duration(hours:2));expect(reads,0);
    visible.value = true;await t.pumpAndSettle();expect(reads,1);expect(find.text('查看公告'),findsOneWidget);
    // A slow request spans a poll deadline, and hide/show.
    // None of these may start a parallel HTTP read.
    await t.pump(const Duration(minutes: 6));
    visible.value = false; await t.pump();
    visible.value = true; await t.pump(Duration.zero);
    expect(reads, 1);
    pending.complete(const XbFailure(XbNetwork(XbNetworkKind.connectionFailed,'offline')));
    await t.pumpAndSettle();expect(find.text('查看公告'), findsOneWidget);
    await t.tap(find.text('查看公告'));await t.pumpAndSettle();
    expect(find.text('缓存公告',findRichText:true), findsOneWidget);
    await t.tap(find.text('我知道了'));await t.pumpAndSettle();
    expect(find.text('查看公告'),findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  for (final brand in ['brand_a', 'brand_b']) {
    for (final platform in [TargetPlatform.android, TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux]) {
      for (final mode in ['dispose', 'repeat', 'remount', 'logout-kept']) {
        testWidgets('$brand $platform notice $mode', (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = platform == TargetPlatform.android ? const Size(430, 950) : const Size(1000, 950);
          addTearDown(tester.view.reset);
          XboardConfig.bind(XboardConfig(appName: brand, flavorId: brand, subscribeUserAgent: 'fixture', devApiEndpoint: '', devSubscriptionEndpoint: '', debug: true, kIsTest: true, formA: true));
          addTearDown(XboardConfig.resetForTest);
          final store = _Store();
          final visible = ValueNotifier(true);
          addTearDown(visible.dispose);
          var reads = 0;
          var state = XbNoticeState(notices: [XbNotice(id: 1, title: 'fixture notice', content: '<p>fixture body</p>', createdAt: DateTime(2026), updatedAt: 1)], unreadIds: {1}, userIdHash: 'fixture-owner');
          await tester.pumpWidget(ProviderScope(overrides: [
            noticeReadStoreProvider.overrideWithValue(store),
            noticeStateProvider.overrideWith((ref) async { reads++; return state; }),
          ], child: MaterialApp(theme: ThemeData(platform: platform), home: Scaffold(body: ValueListenableBuilder<bool>(valueListenable: visible, builder: (context, value, _) => value ? const XbNoticePill() : const SizedBox())))));
          await tester.pumpAndSettle();
          final container = ProviderScope.containerOf(tester.element(find.byType(XbNoticePill)));
          container.read(authStateProvider.notifier).markAuthenticated();
          await tester.pumpAndSettle();
          VoidCallback tapCallback() => tester.widget<TextButton>(find.ancestor(of: find.text('查看公告'), matching: find.byType(TextButton)).first).onPressed!;
          final tap = tapCallback();
          tap();
          expect(store.requests, isEmpty, reason: 'pushing a route is not displaying the sheet');
          await tester.pumpAndSettle();
          expect(find.text('fixture notice', findRichText: true), findsOneWidget);
          expect(store.requests, isEmpty);
          await tester.tap(find.text('fixture notice', findRichText:true));await tester.pumpAndSettle();
          expect(store.requests.length, 1);
          if (mode == 'dispose' || mode == 'remount') {
            visible.value = false; await tester.pump();
            store.requests[0].complete();
            await tester.tap(find.text('我知道了'));await tester.pumpAndSettle();
            if (mode == 'remount') { visible.value = true;await tester.pumpAndSettle(); }
            expect(find.text('公告列表', skipOffstage: false), findsNothing);
            expect(store.requests.length, 1);
          } else if (mode == 'repeat') {
            tap();tap();await tester.pump();expect(store.requests.length, 1);
            state = XbNoticeState(notices: [...state.notices, XbNotice(id: 2, title: 'new',
              content: 'new', createdAt: DateTime(2026), updatedAt: 2)], unreadIds: {1,2}, userIdHash: state.userIdHash);
            container.invalidate(noticeStateProvider);
            await tester.pump();
            expect(find.text('new'), findsNothing);
            expect(store.batches.single,[1]);
            store.requests[0].complete();
            await tester.tap(find.text('我知道了'));await tester.pumpAndSettle();
            expect(find.text('查看公告'), findsOneWidget);
            expect(reads, 2, reason: 'only the explicit refresh, not marking as read, refetched');
          } else {
            container.read(authStateProvider.notifier).markUnauthenticated();
            state = XbNoticeState.empty;container.invalidate(noticeStateProvider);
            await tester.pumpAndSettle();store.requests[0].complete();await tester.pumpAndSettle();
            expect(store.owners, ['fixture-owner']);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
