/// SDK 事件与客户端编排的集成边界：用受控会话和清理 Future，无真实账号/网络。
library;

import 'dart:async';

import 'package:fl_clash/core/desktop/lifecycle.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/desktop/startup_diagnostic.dart';
import 'package:fl_clash/enum/enum.dart' show CoreStatus;
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart' show coreStatusProvider, initProvider;
import 'package:fl_clash/providers/config.dart' show patchClashConfigProvider;
import 'package:fl_clash/xboard/providers/auth_expiry_notice_provider.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/desktop_startup_observers.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import 'package:fl_clash/xboard/shell/widgets/xb_login_progress.dart';
import 'package:fl_clash/xboard/util/pii_mask.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../core/desktop/fakes.dart';

class _Sdk extends Mock implements sdk.XBoardSDK {}

class _Core extends CoreAction {
  int launches = 0;
  Completer<CoreLifecycleResult>? pending;
  DesktopCoreLifecycle? lifecycle;
  @override
  Future<void> initCore() async {}

  @override
  Future<CoreLifecycleResult> restartLifecycle() async {
    launches++;
    if (lifecycle case final desktop?) return desktop.restart();
    if (pending case final waiting?) return waiting.future;
    return const CoreLifecycleResult(revision: 1, outcome: CoreLifecycleOutcome.applied);
  }
}

class _Setup extends SetupAction {
  int applies = 0;
  bool applySucceeds = true;
  final starts = <bool>[];

  @override
  Future<bool> applyProfile({bool silence = false, bool force = false,
      Future<void> Function()? preloadInvoke}) async {
    applies++;
    return applySucceeds;
  }

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    starts.add(running);
    return false;
  }
}

class _Subscriptions extends Mock implements XboardSubscriptionService {}

class _NoRoutes extends XbNodesAdapter {
  @override
  bool hasLoginRoutes(WidgetRef ref) => false;
}

class _Service extends Mock implements XboardService, XboardSessionLifecycle {
  int invalidations = 0;
  final endings = <({String? owner, int? revision, bool expired})>[];

  @override
  void invalidateSessionRequests() => invalidations++;

  @override
  Future<void> endSession({
    required String? ownerHash,
    required int? sdkRevision,
    required bool expired,
  }) async {
    endings.add((owner: ownerHash, revision: sdkRevision, expired: expired));
  }
}

class _Fixture {
  final instance = _Sdk();
  final subscriptions = _Subscriptions();
  final service = _Service();
  final changes = StreamController<sdk.AuthSessionChange>.broadcast();
  sdk.AuthSessionSnapshot snapshot = const sdk.AuthSessionSnapshot(
    revision: 1,
    state: sdk.AuthState.authenticated,
  );
  String? token = 'account-a-test-token';
  late final ProviderContainer container;
  Completer<void>? cleanup;
  final cleanedOwners = <String>[];
  bool subscriptionDisposed = false;

  _Fixture({_Core? core, _Setup? setup, bool initiallyConnecting = false}) {
    when(() => instance.authSession).thenAnswer((_) => snapshot);
    when(() => instance.authSessionChanges).thenAnswer((_) => changes.stream);
    when(() => instance.getToken()).thenAnswer((_) async => token);
    when(() => subscriptions.clearForSessionOwner(any())).thenAnswer((
      call,
    ) async {
      cleanedOwners.add(call.positionalArguments[0] as String);
      await cleanup?.future;
    });
    container = ProviderContainer(
      overrides: [
        // Production buildAppStateOverrides supplies AppState's connecting default.
        if (initiallyConnecting)
          coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connecting),
        if (core != null) coreActionProvider.overrideWith(() => core),
        if (setup != null) setupActionProvider.overrideWith(() => setup),
        xboardServiceProvider.overrideWithValue(service),
        xbNodesAdapterProvider.overrideWithValue(_NoRoutes()),
        userProfileProvider.overrideWith((_) => Completer<Never>().future),
        subscriptionServiceProvider.overrideWith((ref) {
          ref.onDispose(() => subscriptionDisposed = true);
          return subscriptions;
        }),
      ],
    );
    container.read(xboardSdkProvider.notifier).set(instance);
    auth.bindSdkSessions(instance);
  }

  AuthStateNotifier get auth => container.read(authStateProvider.notifier);
  AuthState get state => container.read(authStateProvider);
  int get notices => container.read(authExpiryNoticeProvider);

  Future<void> signInA() async {
    expect(await auth.completeAuthentication(), isTrue);
  }

  sdk.AuthSessionChange expire({
    sdk.AuthSessionChangeReason reason = sdk.AuthSessionChangeReason.expired,
  }) {
    final previous = snapshot;
    token = null;
    snapshot = sdk.AuthSessionSnapshot(
      revision: previous.revision + 1,
      state: sdk.AuthState.unauthenticated,
    );
    final event = sdk.AuthSessionChange(
      previous: previous,
      current: snapshot,
      reason: reason,
    );
    changes.add(event);
    return event;
  }

  void saveB({String value = 'account-b-test-token'}) {
    token = value;
    snapshot = sdk.AuthSessionSnapshot(
      revision: snapshot.revision + 1,
      state: sdk.AuthState.authenticated,
    );
  }

  Future<void> close() async {
    container.dispose();
    await changes.close();
  }
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  late _Fixture f;
  setUp(() => f = _Fixture());
  tearDown(() => f.close());

  testWidgets('仅交互换号成功显示进度，冷恢复、失败恢复、清理中和退出不显示', (tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: f.container,
        child: const MaterialApp(
          home: Scaffold(body: XbLoginProgressHost(child: SizedBox.expand())),
        ),
      ),
    );
    final progress = find.descendant(
      of: find.byType(XbLoginProgressHost),
      matching: find.byType(Dialog),
    );
    const delay = Duration(milliseconds: 400);
    await f.signInA();
    await tester.pump(delay);
    expect(progress, findsNothing);

    final failed = f.auth.startAuthenticating();
    f.auth.failAuthentication(failed);
    expect(f.state, AuthState.authenticated);
    await tester.pump(delay);
    expect(progress, findsNothing);

    final attempt = f.auth.startAuthenticating();
    f.saveB();
    f.cleanup = Completer<void>();
    final established = f.auth.completeAuthentication(token: f.token, attempt: attempt);
    await tester.pump();
    expect(f.state, AuthState.unauthenticated);
    await tester.pump(delay);
    expect(progress, findsNothing);
    f.cleanup!.complete();
    expect(await established, isTrue);
    await tester.pump();
    expect(progress, findsNothing);
    await tester.pump(delay);
    expect(progress, findsOneWidget);
    expect(
      find.descendant(of: progress, matching: find.text('正在同步套餐')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: progress, matching: find.text('收起，后台继续')),
      findsOneWidget,
    );
    expect(find.text('重新获取线路'), findsNothing);

    await f.auth.logout();
    await tester.pump(delay);
    expect(progress, findsNothing);
    f.saveB();
    expect(await f.auth.completeAuthentication(), isTrue);
    await tester.pump(delay);
    expect(progress, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('真实生命周期在旧租约释放后才允许一次握手恢复', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final transport = FakeDesktopCoreTransport();
    final first = FakeLauncher(owner: CoreProcessOwner.direct, pid: 42);
    final second = FakeLauncher(owner: CoreProcessOwner.direct, pid: 43);
    final resolver = MutableLauncherResolver(first);
    final lifecycle = DesktopCoreLifecycle(
      transport: transport,
      launcherResolver: resolver,
      sessionIdFactory: () => first.lease.sessionId,
      verifyPeerPid: true,
    );
    final core = _Core()..lifecycle = lifecycle;
    final setup = _Setup();
    final fixture = _Fixture(core: core, setup: setup, initiallyConnecting: true);
    addTearDown(fixture.close);
    await fixture.signInA();
    final c = fixture.container;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Scaffold(
        body: XbLoginProgressHost(child: SizedBox.expand()),
      )),
    ));
    c.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    first.lease.stopGate = Completer<void>();
    Object? failure;
    unawaited(lifecycle.start().then<void>((_) => fail('unexpected startup success'),
        onError: (Object error) { failure = error; }));
    transport.ready();
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(first.lease.stopCount, 1);
    expect(core.launches, 0);
    first.lease.stopGate!.complete();
    await tester.pump();
    expect(failure, isA<DesktopCoreFailure>());
    c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    resolver.launcher = second;
    c.read(initProvider.notifier).value = true;
    await tester.pump();
    transport.ready();
    await tester.pump();
    expect(second.startCount, 1);
    transport.connect(pid: 43, generation: 2);
    await tester.pump();
    expect(c.read(coreStatusProvider), CoreStatus.connected);
    expect(setup.starts, isEmpty);
    expect(setup.applies, 1);
    expect(first.lease.stopCount, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(lifecycle.close());
    expect(second.lease.stopCount, 1);
    transport.disconnect(2);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(transport.closeCount, 1);
    expect(lifecycle.state, isA<DesktopCoreClosed>());
  });

  for (final scenario in [
    'recover', 'second-timeout', 'other-failure', 'reconnected', 'stale-sdk',
    'manual-first', 'disposed', 'macos', 'logout-during-retry', 'tun-prompt',
    'initially-connecting', 'apply-failed',
  ]) {
    testWidgets('仅 Windows 冷启动握手超时自动恢复一次：$scenario', (tester) async {
      debugDefaultTargetPlatformOverride =
          scenario == 'macos' ? TargetPlatform.macOS : TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final core = _Core();
      final setup = _Setup()..applySucceeds = scenario != 'apply-failed';
      final fixture = _Fixture(
        core: core,
        setup: setup,
        initiallyConnecting: scenario == 'initially-connecting',
      );
      addTearDown(fixture.close);
      final c = fixture.container;
      await fixture.signInA();
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
          home: Scaffold(body: XbLoginProgressHost(child: SizedBox.expand())),
        ),
      ));
      final status = c.read(coreStatusProvider.notifier);
      status.value = CoreStatus.connecting;
      final observer = desktopCoreStartupObserver;
      if (scenario == 'macos') {
        expect(observer, isNull);
      } else {
        expect(observer, isNotNull);
      }
      final event = CoreStartupDiagnostic(
        stage: CoreStartupStage.handshake,
        reason: scenario == 'other-failure'
            ? CoreStartupReason.ipcHandshakeFailed
            : CoreStartupReason.handshakeTimeout,
        elapsedMs: 10000,
        leaseAcquired: true,
      );
      observer?.call(event);
      status.value = CoreStatus.disconnected;
      expect(core.launches, 0);
      if (scenario == 'reconnected') status.value = CoreStatus.connected;
      if (scenario == 'stale-sdk') fixture.saveB();
      if (scenario == 'tun-prompt') {
        c.listen(patchClashConfigProvider, (_, _) {});
        c.read(patchClashConfigProvider.notifier).update((s) => s.copyWith.tun(enable: true));
        expect(c.read(patchClashConfigProvider).tun.enable, isTrue);
      }
      if (scenario == 'disposed') await tester.pumpWidget(const SizedBox.shrink());
      final fail = scenario == 'second-timeout' || scenario == 'logout-during-retry';
      if (fail) core.pending = Completer<CoreLifecycleResult>();
      c.read(initProvider.notifier).value = true;
      if (scenario == 'manual-first') {
        await c.read(xbCoreRestartProvider.notifier).restart(fixture.auth.sessionRevision);
      }
      await tester.pump();
      expect(desktopCoreStartupObserver, isNull);
      if (fail) {
        expect(core.launches, 1);
        expect(c.read(xbCoreRestartProvider), isTrue);
        if (scenario == 'logout-during-retry') await fixture.auth.logout();
        observer?.call(event);
        core.pending!.completeError(TimeoutException('second handshake'));
        await tester.pump();
        await tester.pump();
      }
      final attempted = fail || const {
        'recover', 'manual-first', 'initially-connecting', 'apply-failed',
      }.contains(scenario);
      expect(core.launches, attempted ? 1 : 0);
      expect(setup.starts, isEmpty);
      expect(setup.applies, attempted && !fail ? 1 : 0);
      expect(c.read(xbCoreRestartProvider), isFalse);
      expect(find.textContaining('请前往节点页手动重启内核'),
          scenario == 'second-timeout' || scenario == 'tun-prompt'
              ? findsOneWidget : findsNothing);
      expect(find.text('恢复未完成，请检查线路配置和连接状态'),
          scenario == 'apply-failed' ? findsOneWidget : findsNothing);
      if (scenario == 'apply-failed') {
        expect(c.read(coreStatusProvider), CoreStatus.connected);
      }
      if (scenario == 'second-timeout') {
        core.pending = null;
        expect(await c.read(xbCoreRestartProvider.notifier).restart(fixture.auth.sessionRevision), isTrue);
        expect(core.launches, 2);
      }
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('本地握手监听与错误上报开关独立，卸载后不接收旧启动回调', () {
    const event = CoreStartupDiagnostic(stage: CoreStartupStage.handshake,
        reason: CoreStartupReason.handshakeTimeout, elapsedMs: 10000, leaseAcquired: true);
    final reports = <CoreStartupDiagnostic>[];
    final local = <CoreStartupDiagnostic>[];
    addTearDown(() => DesktopStartupObservers.report = null);
    DesktopStartupObservers.report = reports.add;
    final close = DesktopStartupObservers.listenLocally(local.add);
    addTearDown(close);
    final captured = desktopCoreStartupObserver!;
    captured(event);
    DesktopStartupObservers.report = null;
    captured(event);
    expect(reports, hasLength(1));
    expect(local, hasLength(2));
    close();
    captured(event);
    expect(local, hasLength(2));
    expect(desktopCoreStartupObserver, isNull);
  });

  for (final scenario in ['stale-sdk', 'stopped', 'resume-denied']) {
    test('Windows 重启内核保留会话和原启动意图：$scenario', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final core = _Core();
      final setup = _Setup();
      final fixture = _Fixture(core: core, setup: setup);
      addTearDown(fixture.close);
      await fixture.signInA();
      final revision = fixture.auth.sessionRevision;
      final c = fixture.container;
      c.read(initProvider.notifier).value = true;
      c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
      if (scenario == 'stale-sdk') fixture.saveB();
      if (scenario == 'resume-denied') c.read(setupActionProvider.notifier).resumeOnRestart();
      final result = await c.read(xbCoreRestartProvider.notifier).restart(revision);
      expect(core.launches, scenario == 'stale-sdk' ? 0 : 1);
      expect(setup.applies, scenario == 'stopped' ? 1 : 0);
      expect(setup.starts, scenario == 'resume-denied' ? [true] : isEmpty);
      expect(result, scenario == 'stale-sdk' ? null : scenario == 'stopped');
      expect(c.read(xbCoreRestartProvider), isFalse);
    });
  }

  test('同一SDK快照重复完成认证不换业务世代或重复清理', () async {
    await f.signInA();
    final revision = f.auth.sessionRevision;
    expect(await f.auth.completeAuthentication(), isTrue);
    expect(f.auth.sessionRevision, revision);
    expect(f.cleanedOwners, isEmpty);
  });

  test('同 Token 重存立即使旧会话失效，重新建立后只接受新世代', () async {
    await f.signInA();
    final old = f.auth.sessionRevision;
    final owner = f.auth.displayCacheOwner;
    expect(f.auth.isSessionCurrent(old), isTrue);
    final previous = f.snapshot;
    f.saveB(value: f.token!);
    f.changes.add(sdk.AuthSessionChange(
      previous: previous,
      current: f.snapshot,
      reason: sdk.AuthSessionChangeReason.signedIn,
    ));
    expect(f.auth.isSessionCurrent(old), isFalse);
    await _flush();
    expect(f.state, AuthState.authenticated);
    expect(f.auth.sessionRevision, old);
    expect(f.auth.displayCacheOwner, owner);
    expect(f.auth.isSessionCurrent(old), isFalse);
    expect(f.cleanedOwners, isEmpty);
    expect(await f.auth.completeAuthentication(), isTrue);
    expect(f.auth.displayCacheOwner, owner);
    expect(f.auth.isSessionCurrent(old), isFalse);
    expect(f.auth.isSessionCurrent(f.auth.sessionRevision), isTrue);
    expect(f.cleanedOwners, hasLength(1));
  });

  test('SDK 快照不可读或未认证时不能继续使用旧会话', () async {
    await f.signInA();
    final revision = f.auth.sessionRevision;
    f.snapshot = sdk.AuthSessionSnapshot(
      revision: f.snapshot.revision,
      state: sdk.AuthState.unauthenticated,
    );
    expect(f.auth.isSessionCurrent(revision), isFalse);
    when(() => f.instance.authSession).thenThrow(StateError('SDK disposed'));
    expect(f.auth.isSessionCurrent(revision), isFalse);
  });

  test('冷恢复保留A归属，SDK已清Token后一次统一退出与提示', () async {
    await f.signInA();
    final revision = f.auth.sessionRevision;
    final event = f.expire();
    f.changes.add(event);
    await _flush();
    await f.auth.waitForSessionCleanup();
    expect(f.state, AuthState.unauthenticated);
    expect(f.auth.sessionRevision, greaterThan(revision));
    expect(f.notices, 1);
    expect(f.cleanedOwners, [userIdHashFromToken('account-a-test-token')]);
    expect(f.service.endings.single, (
      owner: userIdHashFromToken('account-a-test-token'),
      revision: 1,
      expired: true,
    ));
    verifyNever(() => f.instance.clearToken());
  });

  test('SDK事件晚到时B已建立，不清B归属或触发旧导航', () async {
    await f.signInA();
    f.expire();
    f.saveB();
    expect(await f.auth.completeAuthentication(token: f.token), isTrue);
    await _flush();
    expect(f.state, AuthState.authenticated);
    expect(f.notices, 0);
    // complete本身先清A；旧expired事件不能再追加一次清理。
    expect(f.cleanedOwners, [userIdHashFromToken('account-a-test-token')]);
    expect(f.service.endings, hasLength(1));
    expect(f.service.endings.single.expired, isFalse);
  });

  test('B登录等待旧Profile清理，停用所需Ref保留到清理完成', () async {
    await f.signInA();
    f.cleanup = Completer<void>();
    f.expire();
    await _flush();
    expect(f.state, AuthState.unauthenticated);
    expect(f.subscriptionDisposed, isFalse);
    f.saveB();
    final attempt = f.auth.startAuthenticating();
    var completed = false;
    final newSession = f.auth
        .completeAuthentication(token: f.token, attempt: attempt)
        .then((value) {
          completed = true;
          return value;
        });
    await _flush();
    expect(completed, isFalse);
    expect(f.state, AuthState.authenticating);
    f.cleanup!.complete();
    expect(await newSession, isTrue);
    expect(f.subscriptionDisposed, isTrue);
    expect(f.state, AuthState.authenticated);
    expect(f.token, 'account-b-test-token');
  });

  test('主动退出合并重复调用，只清旧revision且无过期提示', () async {
    await f.signInA();
    f.cleanup = Completer<void>();
    final first = f.auth.logout();
    final second = f.auth.logout();
    expect(identical(first, second), isTrue);
    expect(f.state, AuthState.unauthenticated);
    f.cleanup!.complete();
    await Future.wait([first, second]);
    expect(f.service.endings.single.expired, isFalse);
    expect(f.service.endings.single.revision, 1);
    expect(f.cleanedOwners, hasLength(1));
    expect(f.notices, 0);
  });

  test('异步清理失败仍共享同一结束链，完成后允许新会话清理', () async {
    await f.signInA();
    f.cleanup = Completer<void>();
    final first = f.auth.logout();
    final joined = f.auth.logout();
    expect(identical(first, joined), isTrue);
    f.cleanup!.completeError(StateError('controlled late cleanup failure'));
    await Future.wait([first, joined]);
    await _flush();
    expect(f.state, AuthState.unauthenticated);
    f.cleanup = null;
    f.saveB();
    expect(await f.auth.completeAuthentication(), isTrue);
    final second = f.auth.logout();
    expect(identical(second, first), isFalse);
    await second;
    expect(f.service.endings, hasLength(2));
    expect(f.cleanedOwners, hasLength(2));
  });

  test('清理失败不复活登录，仍尝试凭据缓存清理', () async {
    await f.signInA();
    when(
      () => f.subscriptions.clearForSessionOwner(any()),
    ).thenThrow(StateError('controlled profile failure'));
    f.expire();
    await _flush();
    await f.auth.waitForSessionCleanup();
    expect(f.state, AuthState.unauthenticated);
    expect(f.notices, 1);
    expect(f.container.read(logoutCleanupWarningProvider), isFalse);
    expect(f.service.endings, hasLength(1));
  });

  test('清理中容器dispose，晚到完成不访问已释放Ref', () async {
    await f.signInA();
    f.cleanup = Completer<void>();
    final ending = f.auth.logout();
    f.container.dispose();
    f.cleanup!.complete();
    await expectLater(ending, completes);
  });

  test('SDK主动signedOut统一本地清理，不显示认证过期提示', () async {
    await f.signInA();
    f.expire(reason: sdk.AuthSessionChangeReason.signedOut);
    await _flush();
    await f.auth.waitForSessionCleanup();
    expect(f.state, AuthState.unauthenticated);
    expect(f.notices, 0);
    expect(f.service.endings.single.expired, isTrue); // Token已清，不二次删除。
  });

  test('旧登录token与SDK当前B不匹配，不能绑A归属或建立登录态', () async {
    f.saveB();
    expect(
      await f.auth.completeAuthentication(token: 'account-a-test-token'),
      isFalse,
    );
    expect(f.state, AuthState.unauthenticated);
    expect(f.cleanedOwners, isEmpty);
  });

  test('旧登录失败回写不能把已建立B切为游客', () async {
    final oldAttempt = f.auth.startAuthenticating();
    final newAttempt = f.auth.startAuthenticating();
    f.saveB();
    expect(
      await f.auth.completeAuthentication(token: f.token, attempt: newAttempt),
      isTrue,
    );
    f.auth.failAuthentication(oldAttempt);
    expect(f.state, AuthState.authenticated);
    expect(
      await f.auth.completeAuthentication(
        token: 'account-a-test-token',
        attempt: oldAttempt,
      ),
      isFalse,
    );
    expect(f.state, AuthState.authenticated);
  });

  test('A仍有归属但正处于authenticating，A失效也必须清旧资源', () async {
    await f.signInA();
    final attempt = f.auth.startAuthenticating();
    f.expire();
    await _flush();
    await f.auth.waitForSessionCleanup();
    expect(f.state, AuthState.unauthenticated);
    expect(f.cleanedOwners, [userIdHashFromToken('account-a-test-token')]);
    expect(f.notices, 1);
    f.auth.failAuthentication(attempt);
    expect(f.state, AuthState.unauthenticated);
  });
}
