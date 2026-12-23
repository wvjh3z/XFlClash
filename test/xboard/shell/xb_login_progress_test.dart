import 'dart:async';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart'
    show Delay, Group, Proxy, PatchClashConfig, ProxiesTabState;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/models/xb_notice.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/notice_provider.dart';
import 'package:fl_clash/xboard/providers/subscription_sync_status.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import 'package:fl_clash/xboard/shell/sheets/login_sheet.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_connect_orb.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_line_card.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/nodes_tab.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_node_group.dart';
import 'package:fl_clash/xboard/shell/widgets/xb_login_progress.dart';
import 'package:fl_clash/xboard/shell/xboard_app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import '../../_fixtures/fake_token_storage.dart';
import '_net_detection_stub.dart';

class _Service extends Mock implements XboardService {}

class _Sync extends Mock implements XboardSubscriptionService {}

class _Restart extends CoreAction {
  int calls = 0;
  final done = Completer<bool>();

  @override
  Future<bool> restartCore() {
    calls++;
    ref.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    return done.future;
  }
}

class _NodeActions extends ProxiesAction {
  final selections = <String>[];
  final tests = <String>[];

  @override
  void build() {}

  @override
  void changeProxyDebounce(String groupName, String proxyName, {bool fastReadback = false}) {
    selections.add(proxyName);
  }

  @override
  Future<Delay?> fixedProxyDelayTest(Proxy proxy, String? testUrl, {required bool Function() isCurrent}) async {
    tests.add(proxy.name);
    return Delay(name: proxy.name, url: testUrl ?? '', value: 80);
  }
}

class _Setup extends SetupAction {
  bool applied = true;
  final starts = <bool>[];
  _Setup(this.reusedProfiles);

  @override
  final Stream<int> reusedProfiles;

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    starts.add(running);
    return true;
  }

  @override
  Future<bool> profileApplied(int profileId) async => applied;
}

const group = Group(
  type: GroupType.Selector,
  name: '线路',
  now: '测试线路',
  all: [Proxy(name: '测试线路', type: 'ss')],
);
const account = XbDomainSubscription(
  email: 'a@example.invalid',
  uuid: 'fixture',
  planId: 1,
  planName: '标准套餐',
  totalBytes: 100 * 1024 * 1024 * 1024,
  usedBytes: 32 * 1024 * 1024 * 1024,
);

void main() {
  for (final brand in ['brand_a', 'brand_b']) {
    for (final desktop in [false, true]) {
      for (final scenario in [
        'login',
        'plan-first',
        'ready-switch',
        'retry-switch',
        'fold',
        'retry',
        'restore',
        'cold-previous',
        'cold-current',
        'cold-manual',
        'cold-nodes-previous',
        'cold-nodes-current',
        'cold-nodes-manual',
        'cold-nodes-switch',
        'cold-nodes-error',
        'cold-nodes-pending-selection',
        'cold-unapplied',
        'cold-covered',
        'cold-covered-root',
        'cold-hidden',
        'cold-read-error',
        'cold-pending-selection',
        'cold-pending-session',
        'cold-sdk-stale',
        'cold-pending-sdk',
        'cold-pending-denial',
        'cold-pending-stop',
        'cold-stop',
        'interactive-pending-sdk',
        'cached',
        'previous-account',
        'previous-reuse',
        'previous-folded',
        'manual',
        'fast',
        'logout',
        'denied',
        'offline',
        'waiting',
        'core-unavailable',
        'storage-full',
        if (desktop) ...[
          'windows-restart',
          'windows-restart-after-failure',
          'windows-restart-folded',
          'windows-restart-direct',
          'windows-restart-direct-folded',
        ],
        'failed-then-disconnected',
        'idle-then-disconnected',
        'back',
        'nested-back',
        'nested-cancel',
        'notice',
        'exhausted',
        'missing-plan',
        'zero-total',
        'long-running',
        'tabs',
        'rule-entry',
        'global-entry',
        'target-reset',
      ]) {
        testWidgets('$brand desktop=$desktop login progress: $scenario', (
          t,
        ) async {
          final oldError = ErrorWidget.builder;
          final lineReady = find.descendant(
            of: find.byType(XbLineCard),
            matching: find.text('已就绪'),
          );
          final restart = _Restart();
          final windowsRestart = scenario.startsWith('windows-restart');
          if (windowsRestart) {
            debugDefaultTargetPlatformOverride = TargetPlatform.windows;
            addTearDown(() => debugDefaultTargetPlatformOverride = null);
          }
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = desktop
              ? const Size(1180, 780)
              : const Size(350, 800);
          addTearDown(t.view.reset);
          XboardConfig.bind(
            XboardConfig(
              subscribeUserAgent: 'test',
              devApiEndpoint: '',
              devSubscriptionEndpoint: '',
              debug: false,
              kIsTest: true,
              formA: true,
              flavorId: brand,
            ),
          );
          addTearDown(XboardConfig.resetForTest);
          final service = _Service();
          when(service.getInviteInfo).thenAnswer(
            (_) async => const XbSuccess(
              XbInviteInfo(
                code: null,
                registeredCount: 0,
                pendingYuan: 0,
                totalYuan: 0,
                commissionRate: 10,
                commissionBalanceYuan: 0,
                accountBalanceYuan: 0,
              ),
            ),
          );
          final sync = _Sync();
          final reused = StreamController<int>.broadcast();
          addTearDown(() => reused.close());
          final setup = _Setup(reused.stream);
          final actions = _NodeActions();
          final coldNodes = scenario.startsWith('cold-nodes-');
          final switching = scenario.startsWith('previous-');
          final cold = scenario.startsWith('cold-');
          final pending = scenario.contains('-pending-')
              ? Completer<LoginProfileKind>() : null;
          final selected = switch (scenario) {
            'cold-previous' || 'cold-stop' || 'cold-nodes-previous' => 1,
            'cold-manual' || 'manual' || 'cold-nodes-manual' => 3,
            _ => switching ? 1 : 2,
          };
          var started = scenario == 'cold-stop';
          setup.applied = scenario != 'cold-unapplied' && scenario != 'cold-hidden' &&
              !scenario.startsWith('cold-covered');
          var reads = 0;
          when(() => sync.loginProfileKind(any(), any(), any())).thenAnswer((call) async {
            reads++;
            if (scenario == 'cold-read-error' || scenario == 'cold-nodes-error') {
              throw StateError('index unavailable');
            }
            if (pending != null && call.positionalArguments[1] == selected) {
              return pending.future;
            }
            return switch (call.positionalArguments[1]) {
              2 => LoginProfileKind.subscription,
              3 => LoginProfileKind.manual,
              _ => LoginProfileKind.unconfirmed,
            };
          });
          final profile = Completer<XbDomainSubscription>();
          final retry = Completer<XbSyncOutcome>();
          var requests = 0;
          when(() => service.login(any(), any())).thenAnswer(
            (_) => Future<XbResult<String>>.value(const XbSuccess('fixture')),
          );
          when(() => sync.isSyncing).thenReturn(false);
          when(() => sync.sync(force: true)).thenAnswer((_) {
            requests++;
            return retry.future;
          });
          final c = ProviderContainer(
            overrides: [
              xboardServiceProvider.overrideWithValue(service),
              if (windowsRestart) coreActionProvider.overrideWith(() => restart),
              isMobileViewProvider.overrideWith((_) => !desktop),
              subscriptionServiceProvider.overrideWithValue(sync),
              userProfileProvider.overrideWith((_) => profile.future),
              noticeStateProvider.overrideWith(
                (_) async => scenario == 'notice'
                    ? XbNoticeState(
                        userIdHash: 'fixture',
                        unreadIds: {1},
                        notices: [
                          XbNotice(
                            id: 1,
                            title: '测试公告',
                            content: '测试正文',
                            createdAt: DateTime(2026),
                            updatedAt: 1,
                          ),
                        ],
                      )
                    : XbNoticeState.empty,
              ),
              isStartProvider.overrideWith((_) => started),
              suspendProvider.overrideWith((_) => scenario.endsWith('-stop')),
              setupActionProvider.overrideWith(() => setup),
              if (coldNodes) proxiesActionProvider.overrideWith(() => actions),
              currentProfileIdProvider.overrideWithBuild((_, _) => selected),
              groupsProvider.overrideWithBuild(
                (_, _) => cold || switching || scenario == 'cached' || scenario == 'manual'
                    ? [group] : <Group>[],
              ),
              proxiesTabStateProvider.overrideWith(
                (ref) => ProxiesTabState(
                  groups: ref.watch(groupsProvider),
                  currentGroupName: null,
                  proxyCardType: ProxyCardType.standard,
                ),
              ),
              patchClashConfigProvider.overrideWithBuild(
                (_, _) => PatchClashConfig(
                  mode: scenario == 'global-entry' ? Mode.global : Mode.rule,
                ),
              ),
              selectedMapProvider.overrideWith((_) => const <String, String>{}),
              currentProfileProvider.overrideWith((_) => null),
              netDetectionOverride(),
            ],
          );
          final auth = c.read(authStateProvider.notifier);
          if (switching || cold) c.listen(currentProfileIdProvider, (_, _) {});
          c.read(bootstrapReadyProvider.notifier).set(true);
          c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
          void outcome(XbSyncOutcome result) => c
              .read(subscriptionSyncStatusProvider.notifier)
              .publish(result, auth.sessionRevision);
          void routes() => c.read(groupsProvider.notifier).value = [group];
          Future<void> settleRoutes() async {
            // Resolve the ownership check, render the route and then publish
            // the post-frame ready badge without advancing its expiry timer.
            await t.pump();
            await t.pump();
            await t.pump();
          }

          Future<void> unmountShell() async {
            // Keep the container's Flutter scheduler mounted until the last
            // consumer is gone. Disposing both together cancels its pending
            // autoDispose microtask, even when no consumer remains.
            await t.pumpWidget(UncontrolledProviderScope(container: c, child: const SizedBox()));
            await t.pump(Duration.zero);
            expect(c.exists(loginProfileKindProvider), isFalse);
            expect(reused.hasListener, isFalse);
            final before = reads;
            reused.add(selected);
            routes();
            await t.pump();
            expect(reads, before);
          }

          Future<void> checkNodes({required bool showList}) async {
            await t.tap(find.text('节点').last);
            await t.pump();
            await t.pump(const Duration(milliseconds: 450));
            await t.pump(const Duration(milliseconds: 800));
            expect(find.byType(XbNodeGroup), showList ? findsWidgets : findsNothing);
            expect(find.byKey(const ValueKey('login-nodes-progress')),
                showList || cold ? findsNothing : findsOneWidget);
            expect(requests, 0);
          }

          try {
            final useSdk = coldNodes || scenario.endsWith('-sdk') ||
                ['cold-sdk-stale', 'cold-current', 'cold-manual', 'cold-stop'].contains(scenario);
            final instance = useSdk ? sdk.XBoardSDK.instance : null;
            if (instance != null) {
              addTearDown(instance.dispose);
              // Keep storage readiness in this widget test's own clock.
              await instance.initialize('https://fixture.invalid', customStorage: FakeTokenStorage());
              await instance.saveToken('fixture');
              c.read(xboardSdkProvider.notifier).set(instance);
              auth.bindSdkSessions(instance);
            }
            Future<void> resave() async {
              final revision = auth.sessionRevision;
              final owner = auth.displayCacheOwner;
              final previous = instance!.authSession.revision;
              await instance.saveToken('fixture');
              expect(instance.authSession.revision, greaterThan(previous));
              expect(c.read(authStateProvider), AuthState.authenticated);
              expect(auth.sessionRevision, revision);
              expect(auth.displayCacheOwner, owner);
            }

            // Production restores before the shell (and its login listener) mounts.
            if (cold) {
              expect(await auth.completeAuthentication(token: 'fixture'), isTrue);
              expect(auth.interactiveSessionRevision, isNull);
              c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.loading);
            }
            final visible = ValueNotifier(true);
            addTearDown(visible.dispose);
            await t.pumpWidget(
              UncontrolledProviderScope(
                container: c,
                child: MaterialApp(
                  theme: ThemeData(
                    brightness: brand == 'brand_a'
                        ? Brightness.light
                        : Brightness.dark,
                  ),
                  home: scenario == 'cold-hidden'
                      ? ValueListenableBuilder<bool>(
                          valueListenable: visible,
                          builder: (_, enabled, child) => TickerMode(enabled: enabled, child: child!),
                          child: const XboardAppShell(),
                        )
                      : const XboardAppShell(),
                ),
              ),
            );
            await t.pump();
            if (cold) {
              await t.pump(const Duration(seconds: 1));
              expect(find.text('收起，后台继续'), findsNothing);
              // Restored groups alone cannot authorize either layout to show
              // the previous account's name, group or connection claim.
              final allowed = setup.applied && selected != 1 && pending == null &&
                  scenario != 'cold-read-error' && scenario != 'cold-nodes-error';
              Finder cardText(String text) => find.descendant(
                of: find.byType(XbLineCard),
                matching: find.text(text, findRichText: true),
              );
              expect(find.byType(XbLineCard), findsOneWidget);
              expect(cardText('测试线路'), allowed ? findsOneWidget : findsNothing);
              expect(cardText('正在后台更新，当前线路可连接'), allowed ? findsOneWidget : findsNothing);
              outcome(XbSyncOutcome.failed);
              await t.pump();
              expect(cardText('测试线路'), allowed ? findsOneWidget : findsNothing);
              expect(cardText('当前分组：线路'), allowed ? findsOneWidget : findsNothing);
              expect(cardText('正在后台更新，当前线路可连接'), findsNothing);
              expect(reads, setup.applied ? 1 : 0);
              expect(reused.hasListener, !setup.applied,
                  reason: 'only an unapplied profile is waiting for Core reuse');
              expect(setup.starts, isEmpty);
              final revision = auth.sessionRevision;
              final owner = auth.displayCacheOwner!;
              if (scenario.startsWith('cold-covered') || scenario == 'cold-hidden') {
                final covered = scenario.startsWith('cold-covered');
                final nav = Navigator.of(t.element(find.byType(XbLineCard)),
                    rootNavigator: scenario == 'cold-covered-root');
                if (covered) {
                  unawaited(nav.push<void>(PageRouteBuilder<void>(
                    opaque: false,
                    transitionDuration: Duration.zero,
                    reverseTransitionDuration: Duration.zero,
                    pageBuilder: (_, _, _) => const SizedBox(),
                  )));
                } else {
                  visible.value = false;
                }
                await settleRoutes();
                expect(reused.hasListener, isFalse);
                if (covered) expect(c.exists(loginProfileKindProvider), isFalse);
                setup.applied = true;
                reused.add(selected);
                routes();
                outcome(XbSyncOutcome.ok);
                await t.pump(const Duration(seconds: 5));
                expect(reads, 0, reason: 'no background ownership reads');
                expect(reused.hasListener, isFalse);
                if (covered) {
                  nav.pop();
                } else {
                  visible.value = true;
                }
                await settleRoutes();
                expect(cardText('测试线路'), findsOneWidget);
                expect(reads, 1);
                expect(reused.hasListener, isFalse);
                await unmountShell();
                return;
              }
              if (allowed) {
                reused.add(selected);
                routes();
                await settleRoutes();
                expect(reads, 1, reason: 'the ready route needs no further ownership reads');
                expect(reused.hasListener, isFalse);
              }
              if (coldNodes) {
                await checkNodes(showList: allowed);
                final row = find.descendant(
                  of: find.byType(NodesTab),
                  matching: find.text('测试线路', findRichText: true),
                );
                final single = find.bySemanticsLabel('测试线路 · 测延迟');
                final batch = find.byKey(const ValueKey('node-delay-press-surface'));
                expect(row, allowed ? findsOneWidget : findsNothing);
                expect(single, allowed ? findsOneWidget : findsNothing);
                expect(batch, allowed ? findsOneWidget : findsNothing);
                verify(() => sync.loginProfileKind(revision, selected, owner)).called(1);
                if (!allowed) {
                  if (pending != null) {
                    c.read(currentProfileIdProvider.notifier).value = 1;
                    pending.complete(LoginProfileKind.subscription);
                  }
                  routes();
                  await settleRoutes();
                  expect(find.byType(XbNodeGroup), findsNothing);
                  expect(reads, pending == null ? 1 : 2);
                  expect(actions.selections, isEmpty);
                  expect(actions.tests, isEmpty);
                  return;
                }
                final changing = scenario == 'cold-nodes-switch';
                if (changing) {
                  // Tap the previous frame before Flutter can remove its controls.
                  c.read(currentProfileIdProvider.notifier).value = 1;
                }
                await t.tap(row);
                await t.tap(single);
                if (changing) await t.tap(batch);
                await settleRoutes();
                expect(actions.selections, changing ? isEmpty : ['测试线路']);
                expect(actions.tests, changing ? isEmpty : ['测试线路']);
                expect(reads, 1, reason: 'row actions reuse the ownership check');
                if (changing) {
                  expect(find.byType(XbNodeGroup), findsNothing);
                  routes();
                  await settleRoutes();
                  expect(find.byType(XbNodeGroup), findsNothing);
                  verify(() => sync.loginProfileKind(revision, 1, owner)).called(1);
                  c.read(currentProfileIdProvider.notifier).value = 3;
                  reused.add(3);
                  await settleRoutes();
                  expect(find.byType(XbNodeGroup), findsWidgets);
                  verify(() => sync.loginProfileKind(revision, 3, owner)).called(1);
                }
                expect(requests, 0);
                expect(setup.starts, isEmpty);
                return;
              }
              if (scenario == 'cold-sdk-stale' || scenario == 'cold-stop') {
                await resave();
              }
              final displayReads = reads;
              await t.tap(find.byType(XbConnectOrb));
              await t.pump();
              final stopOrStale = scenario == 'cold-stop' || scenario == 'cold-sdk-stale';
              expect(reads, displayReads + (stopOrStale ? 0 : 1),
                  reason: 'start requires fresh proof; stopping never does');
              verify(() => sync.loginProfileKind(revision, selected, owner)).called(reads);
              if (pending != null) {
                expect(setup.starts, isEmpty);
                switch (scenario) {
                  case 'cold-pending-selection':
                    c.read(currentProfileIdProvider.notifier).value = 1;
                  case 'cold-pending-session':
                    auth.markUnauthenticated();
                    await auth.completeAuthentication(token: 'other');
                  case 'cold-pending-sdk':
                    await resave();
                  case 'cold-pending-denial':
                    outcome(XbSyncOutcome.trafficExhausted);
                  case 'cold-pending-stop':
                    started = true;
                    c.invalidate(isStartProvider);
                    await t.tap(find.byType(XbConnectOrb));
                    expect(setup.starts, [false]);
                    started = false;
                    c.invalidate(isStartProvider);
                }
                pending.complete(LoginProfileKind.subscription);
                await t.pump();
              }
              expect(setup.starts, switch (scenario) {
                'cold-current' || 'cold-manual' => [true],
                'cold-stop' || 'cold-pending-stop' => [false],
                _ => <bool>[],
              });
              expect(requests, 0);
              await unmountShell();
              return;
            }
            if (switching) {
              await auth.completeAuthentication(token: 'old');
              await t.pump();
              auth.markUnauthenticated();
              await t.pump();
            }
            if (scenario == 'login') {
              unawaited(showLoginSheet(t.element(find.byType(XboardAppShell))));
              await t.pumpAndSettle();
              await t.enterText(
                find.byType(TextField).first,
                'test@example.invalid',
              );
              await t.enterText(find.byType(TextField).last, 'example');
              await t.tap(find.text('登录').last);
              await t.pump();
            } else if (scenario == 'restore') {
              await auth.completeAuthentication(token: 'fixture');
            } else {
              final attempt = auth.startAuthenticating();
              expect(
                await auth.completeAuthentication(
                  token: 'fixture',
                  attempt: attempt,
                ),
                isTrue,
              );
            }
            if (scenario != 'plan-first') {
              c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.loading);
            }
            await t.pump();
            expect(find.text('收起，后台继续'), findsNothing);
            if (scenario == 'nested-back' || scenario == 'nested-cancel') {
              // Enter a detail page during the 350ms delay before the overlay.
              final nested = t.state<NavigatorState>(
                find.descendant(
                  of: find.byType(XboardAppShell),
                  matching: find.byType(Navigator),
                ).first,
              );
              final cancel = scenario == 'nested-cancel';
              final pops = <bool>[];
              unawaited(
                nested.push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => PopScope<void>(
                      canPop: !cancel,
                      onPopInvokedWithResult: (popped, _) => pops.add(popped),
                      child: const Scaffold(body: Text('nested-detail')),
                    ),
                  ),
                ),
              );
              await t.pump();
              await t.pump(const Duration(milliseconds: 600));
              await t.pump();
              expect(find.text('nested-detail'), findsOneWidget);
              expect(find.text('收起，后台继续'), findsOneWidget);

              Future<void> back() async {
                await t.binding.handlePopRoute();
                // maybePop resolves asynchronously before the reverse animation.
                await t.pump();
                await t.pump();
                await t.pump(const Duration(milliseconds: 500));
                await t.pump();
              }

              await back();
              expect(find.text('收起，后台继续'), findsNothing);
              expect(find.text('nested-detail'), findsOneWidget);
              expect(nested.canPop(), isTrue);
              expect(pops, isEmpty);
              await back();
              expect(pops, [!cancel]);
              expect(nested.canPop(), cancel);
              expect(
                find.text('nested-detail'),
                cancel ? findsOneWidget : findsNothing,
              );
              expect(find.byType(XboardAppShell), findsOneWidget);
              return;
            }
            if (scenario == 'fast') routes();
            await t.pump(const Duration(milliseconds: 200));
            await t.pump(const Duration(milliseconds: 400));
            await t.pump();
            if (['cached', 'restore', 'fast'].contains(scenario)) {
              expect(find.text('收起，后台继续'), findsNothing);
              expect(find.text('已就绪'), findsNothing);
              if (scenario != 'restore') {
                expect(find.text('测试线路', findRichText: true), findsWidgets);
                expect(find.text('正在后台更新，当前线路可连接'), findsWidgets);
              }
              return;
            }
            final dialog = find.byType(Dialog);
            Finder inDialog(String text) =>
                find.descendant(of: dialog, matching: find.text(text));
            expect(inDialog('代理内核'), findsOneWidget);
            expect(inDialog('已就绪'), findsOneWidget);
            expect(t.getTopLeft(inDialog('套餐信息')).dy,
                lessThan(t.getTopLeft(inDialog('代理内核')).dy));
            expect(t.getTopLeft(inDialog('代理内核')).dy,
                lessThan(t.getTopLeft(inDialog('可用线路')).dy));
            expect(lineReady, findsNothing);
            expect(
              inDialog(scenario == 'plan-first' ? '正在同步套餐' : '正在获取线路'),
              findsOneWidget,
            );
            if (scenario == 'interactive-pending-sdk') {
              routes();
              await t.pump();
              expect(reads, 1);
              await resave();
              pending!.complete(LoginProfileKind.subscription);
              await settleRoutes();
              expect(c.read(loginProfileKindProvider), LoginProfileKind.unconfirmed);
              expect(lineReady, findsNothing);
              return;
            }
            if (switching) {
              expect(find.text('正在后台更新，当前线路可连接'), findsNothing);
              if (scenario == 'previous-folded') {
                await t.tap(find.text('收起，后台继续'));
                await t.pump();
                await t.tap(find.byType(XbConnectOrb));
                await t.pump();
                expect(setup.starts, isEmpty);
                expect(find.text('已就绪'), findsNothing);
                await checkNodes(showList: false);
                return;
              }
              outcome(XbSyncOutcome.ok);
              await t.pump();
              await t.pump();
              expect(inDialog('正在应用线路配置'), findsOneWidget);
              c.read(currentProfileIdProvider.notifier).value = 2;
              await t.pump();
              await t.pump();
              expect(inDialog('正在应用线路配置'), findsOneWidget);
              setup.applied = false;
              routes();
              await t.pump();
              await t.pump();
              expect(inDialog('正在应用线路配置'), findsOneWidget);
              expect(lineReady, findsNothing);
              final before = reads;
              await t.pump(const Duration(seconds: 1));
              expect(reads, before);
              setup.applied = true;
              if (scenario == 'previous-reuse') {
                reused.add(1);
                await t.pump();
                expect(reads, before);
                reused.add(2);
              } else {
                routes();
              }
              await settleRoutes();
              expect(find.text('收起，后台继续'), findsNothing);
              expect(find.text('已就绪'), findsOneWidget);
              await t.pump();
              expect(reused.hasListener, isFalse);
              final completedReads = reads;
              if (scenario == 'previous-account') {
                c.read(currentProfileIdProvider.notifier).value = 1;
                // Dispatch the previous frame's enabled callback before rebuilding.
                await t.tap(find.byType(XbConnectOrb));
                await settleRoutes();
                expect(setup.starts, isEmpty);
                expect(reads, completedReads + 1);
                await t.pump(const Duration(seconds: 3));
                await t.tap(find.byType(XbConnectOrb));
                await t.pump();
                expect(setup.starts, isEmpty);
                expect(reads, completedReads + 2);
                expect(find.text('测试线路', findRichText: true), findsNothing);
                await unmountShell();
                return;
              }
              c.read(currentProfileIdProvider.notifier).value = 3;
              routes();
              await settleRoutes();
              expect(reads, completedReads + 1);
              expect(c.read(currentProfileIdProvider), 3);
              expect(find.text('已就绪'), findsNothing);
              expect(find.text('测试线路', findRichText: true), findsOneWidget);
              expect(c.read(loginProfileKindProvider), LoginProfileKind.manual);
              expect(reused.hasListener, isFalse);
              await t.tap(find.byType(XbConnectOrb));
              await t.pump();
              expect(setup.starts, [true]);
              expect(reads, completedReads + 2);
              await t.pump(const Duration(seconds: 3));
              await t.pump();
              expect(c.exists(loginSelectionProvider), isFalse);
              return;
            }
            if (scenario == 'manual') {
              await t.tap(find.text('收起，后台继续'));
              await t.pump();
              final before = reads;
              await t.tap(find.byType(XbConnectOrb));
              await t.pump();
              expect(setup.starts, [true]);
              expect(reads, before + 1);
              expect(find.text('已就绪'), findsNothing);
              await checkNodes(showList: true);
              return;
            }
            if (scenario == 'plan-first') {
              expect(inDialog('等待中'), findsOneWidget);
              c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.loading);
            }
            expect(find.text('同步中'), findsWidgets);
            expect(find.byType(LoginSheet), findsNothing);
            profile.complete(switch (scenario) {
              'exhausted' => account.copyWith(usedBytes: account.totalBytes),
              'missing-plan' => account.copyWith(planId: null),
              'zero-total' => account.copyWith(totalBytes: 0),
              _ => account,
            });
            await t.pump();
            await t.pump();
            if (scenario == 'missing-plan' || scenario == 'zero-total') {
              expect(find.text('收起，后台继续'), findsNothing);
              expect(find.text('暂无可用套餐'), findsWidgets);
              expect(find.text('重新获取线路'), findsNothing);
              return;
            }
            if (scenario == 'exhausted') {
              expect(find.text('收起，后台继续'), findsNothing);
              expect(find.text('套餐流量已用尽'), findsWidgets);
              return;
            }
            expect(find.text('已同步'), findsOneWidget);
            expect(inDialog('套餐已同步，线路就绪后可连接。'), findsOneWidget);
            if (windowsRestart && scenario != 'windows-restart') {
              c.read(initProvider.notifier).value = true;
              outcome(XbSyncOutcome.failed);
              await t.pump();
              final folded = scenario.endsWith('-folded');
              if (folded) {
                await t.tap(inDialog('先逛逛'));
                await t.pump();
                await checkNodes(showList: false);
              }
              final panel = folded ? find.byKey(const ValueKey('login-nodes-progress')) : dialog;
              Finder inside(String text) =>
                  find.descendant(of: panel, matching: find.text(text));
              expect(inside('重新获取线路'), findsOneWidget);
              final staleRetry = t.widget<XbLoginProgress>(find.byType(XbLoginProgress)).info!.retry!;
              final direct = scenario.startsWith('windows-restart-direct');
              if (direct) {
                // TUN authorization can restart the Core outside the brand action.
                unawaited(c.read(coreActionProvider.notifier).restartCore());
                expect(c.read(xbCoreRestartProvider), isFalse);
              } else {
                c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
                await t.pump();
                await t.tap(inside('重启内核'));
              }
              await t.pump();
              expect(restart.calls, 1);
              expect(inside('重启中…'), findsOneWidget);
              expect(inside('正在重启代理内核'), findsOneWidget);
              expect(inside('重启中'), findsOneWidget);
              expect(inside('等待中'), findsOneWidget);
              expect(inside('已就绪'), findsNothing);
              expect(inside('重新获取线路'), findsNothing);
              staleRetry();
              await t.pump();
              expect(requests, 0);
              // Only brand-initiated restarts expose the entire operation.
              c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
              if (!direct) {
                await t.pump();
                staleRetry();
                await t.pump();
                expect(requests, 0);
                expect(inside('重新获取线路'), findsNothing);
              }
              restart.done.complete(true);
              await t.pump();
              await t.tap(inside('重新获取线路'));
              await t.pump();
              expect(requests, 1);
              retry.complete(XbSyncOutcome.ok);
              return;
            }
            if (scenario == 'windows-restart') {
              c.read(initProvider.notifier).value = true;
              c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
              outcome(XbSyncOutcome.waitingForCore);
              await t.pump();
              expect(inDialog('未连接'), findsOneWidget);
              expect(inDialog('等待中'), findsOneWidget);
              await t.tap(inDialog('重启内核'));
              await t.pump();
              expect(inDialog('重启中…'), findsOneWidget);
              expect(restart.calls, 1);
              expect(requests, 0);
              expect(setup.starts, isEmpty);
              await auth.logout();
              restart.done.completeError(StateError('previous session'));
              await t.pump();
              expect(find.textContaining('内核恢复未完成'), findsNothing);
              expect(find.text('重启内核'), findsNothing);
              return;
            }
            if (scenario == 'storage-full') {
              outcome(XbSyncOutcome.storageFull);
              await t.pump();
              expect(inDialog('本机存储空间不足'), findsOneWidget);
              expect(inDialog('请释放空间后重试。若仍失败，请完全退出客户端后重新打开。'), findsOneWidget);
              expect(inDialog('请检查网络连接后重试。'), findsNothing);
              await t.tap(inDialog('重新获取线路'));
              await t.pump();
              expect(requests, 1);
              retry.complete(XbSyncOutcome.ok);
              return;
            }
            if (scenario.endsWith('-then-disconnected')) {
              c.read(initProvider.notifier).value = true;
              c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
              if (scenario.startsWith('failed')) {
                outcome(XbSyncOutcome.failed);
              } else {
                outcome(XbSyncOutcome.ok);
              }
              await t.pump(const Duration(seconds: 21));
              final retryButton = inDialog('重新获取线路');
              expect(retryButton, findsOneWidget);
              c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
              // The old button can still dispatch before the next build.
              await t.tap(retryButton);
              await t.pump();
              expect(requests, 0);
              expect(inDialog('代理内核未连接'), findsOneWidget);
              expect(retryButton, findsNothing);
              c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
              await t.pump();
              await t.tap(retryButton);
              await t.pump();
              expect(requests, 1);
              retry.complete(XbSyncOutcome.ok);
              return;
            }
            if (scenario == 'core-unavailable') {
              await t.pump(const Duration(seconds: 25));
              outcome(XbSyncOutcome.coreUnavailable);
              await t.pump();
              expect(inDialog('等待校验'), findsOneWidget);
              expect(inDialog('已就绪'), findsOneWidget);
              expect(find.text('重新获取线路'), findsNothing);

              // A long-running background validation owns the request. Its
              // result starts a fresh window for automatic recovery.
              c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.loading);
              await t.pump(const Duration(seconds: 25));
              expect(find.text('重新获取线路'), findsNothing);
              outcome(XbSyncOutcome.coreUnavailable);
              await t.pump(const Duration(seconds: 19));
              expect(find.text('重新获取线路'), findsNothing);
              await t.pump(const Duration(seconds: 1));
              expect(inDialog('重新获取线路'), findsOneWidget);
              expect(inDialog('请检查网络连接后重试。'), findsNothing);
              c.read(initProvider.notifier).value = true;
              c.read(coreStatusProvider.notifier).value =
                  CoreStatus.disconnected;
              await t.pump();
              expect(inDialog('代理内核未连接'), findsOneWidget);
              expect(find.text('重新获取线路'), findsNothing);
              c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
              c.read(interfaceUnavailableProvider.notifier).set(true);
              await t.pump();
              expect(inDialog('网络已断开'), findsOneWidget);
              expect(find.text('重新获取线路'), findsNothing);
              c.read(interfaceUnavailableProvider.notifier).set(false);
              await t.pump();
              await t.tap(inDialog('先逛逛'));
              await t.pump();
              expect(find.text('重试'), findsOneWidget);
              await t.tap(find.text('节点').last);
              await t.pump();
              await t.pump(const Duration(milliseconds: 450));
              await t.pump(const Duration(minutes: 3));
              expect(requests, 0);
              final button = find.text('重新获取线路');
              expect(button.hitTestable(), findsOneWidget);
              when(() => sync.isSyncing).thenReturn(true);
              await t.tap(button);
              expect(requests, 0);
              when(() => sync.isSyncing).thenReturn(false);
              await t.tap(button);
              await t.tap(button);
              await t.pump();
              expect(requests, 1);
              expect(button, findsNothing);
              retry.complete(XbSyncOutcome.ok);
              outcome(XbSyncOutcome.ok);
              routes();
              await settleRoutes();
              expect(
                find.byKey(const ValueKey('login-nodes-progress')),
                findsNothing,
              );
              return;
            }
            if (scenario == 'tabs') {
              Future<void> switchTo(String label) async {
                await t.tap(find.text(label).last);
                await t.pump();
                await t.pump(const Duration(milliseconds: 450));
                await t.pump(const Duration(milliseconds: 800));
              }

              await t.tap(find.text('收起，后台继续'));
              await t.pump();
              await switchTo('节点');
              expect(
                find.byKey(const ValueKey('login-nodes-progress')),
                findsOneWidget,
              );
              expect(find.text('套餐信息'), findsOneWidget);
              expect(find.text('收起，后台继续'), findsNothing);
              await switchTo('我的');
              final card = find.byKey(const ValueKey('mine-account-surface'));
              final cardRect = t.getRect(card);
              final menuTop = t.getTopLeft(find.text('我的订单')).dy;
              void checkLayout() {
                expect(t.getRect(card), cardRect);
                expect(t.getTopLeft(find.text('我的订单')).dy, menuTop);
              }

              expect(
                find.descendant(
                  of: card,
                  matching: find.byKey(const ValueKey('login-mine-progress')),
                ),
                findsOneWidget,
              );
              expect(find.text('我的订单'), findsOneWidget);
              expect(requests, 0);
              outcome(XbSyncOutcome.failed);
              await t.pump();
              expect(find.text('未能获取线路'), findsOneWidget);
              checkLayout();
              await switchTo('节点');
              await t.tap(find.text('重新获取线路'));
              await t.pump();
              expect(requests, 1);
              retry.complete(XbSyncOutcome.ok);
              outcome(XbSyncOutcome.ok);
              routes();
              await settleRoutes();
              expect(
                find.byKey(const ValueKey('login-nodes-progress')),
                findsNothing,
              );
              expect(find.text('测试线路', findRichText: true), findsWidgets);
              await switchTo('我的');
              expect(
                find.byKey(const ValueKey('login-mine-progress')),
                findsNothing,
              );
              checkLayout();
              expect(
                find.descendant(of: card, matching: find.text('长期有效')),
                findsOneWidget,
              );
              expect(requests, 1);
              return;
            }
            if (scenario == 'notice') {
              expect(find.text('公告详情'), findsNothing);
              await t.tap(find.text('收起，后台继续'));
              await t.pump();
              await t.pump(const Duration(milliseconds: 400));
              expect(find.text('公告详情'), findsOneWidget);
              return;
            }
            if (scenario == 'long-running') {
              await t.pump(const Duration(seconds: 25));
              expect(find.text('仍在获取'), findsOneWidget);
              expect(find.text('重新获取线路'), findsNothing);
            }
            if (scenario == 'back') {
              await t.binding.handlePopRoute();
              await t.pump();
              expect(find.text('收起，后台继续'), findsNothing);
              expect(find.byType(XboardAppShell), findsOneWidget);
            }
            if (scenario == 'waiting') {
              c.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
              await t.pump();
              expect(inDialog('启动中'), findsOneWidget);
              expect(inDialog('获取中'), findsOneWidget);
              outcome(XbSyncOutcome.waitingForCore);
              c.read(groupsProvider.notifier).value = [
                const Group(
                  type: GroupType.Selector,
                  name: 'placeholder',
                  all: [Proxy(name: 'DIRECT', type: 'Direct')],
                ),
              ];
              await t.pump(const Duration(minutes: 3));
              expect(inDialog('正在启动代理内核'), findsOneWidget);
              expect(inDialog('启动中'), findsOneWidget);
              expect(inDialog('等待中'), findsOneWidget);
              expect(find.text('重新获取线路'), findsNothing);
              expect(find.text('已就绪'), findsNothing);
              c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
              await t.pump();
              expect(inDialog('已就绪'), findsOneWidget);
              expect(inDialog('正在启动代理内核'), findsNothing);
              expect(inDialog('等待中'), findsOneWidget);
              c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.loading);
              await t.pump();
              expect(inDialog('获取中'), findsOneWidget);
              c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.applying);
              await t.pump(const Duration(seconds: 21));
              expect(inDialog('正在应用线路配置'), findsOneWidget);
              expect(inDialog('应用中'), findsOneWidget);
              expect(inDialog('重新获取线路'), findsNothing);
              outcome(XbSyncOutcome.ok);
              await t.pump();
              expect(inDialog('应用中'), findsOneWidget);
            }
            if (scenario == 'logout') {
              auth.markUnauthenticated();
              await t.pump();
              routes();
              await t.pump();
              expect(find.text('收起，后台继续'), findsNothing);
              expect(find.text('已就绪'), findsNothing);
              return;
            }
            if (scenario == 'denied') {
              outcome(XbSyncOutcome.noSubscription);
              await t.pump();
              expect(find.text('暂无可用套餐'), findsWidgets);
              expect(find.text('重新获取线路'), findsNothing);
              return;
            }
            if (scenario == 'offline') {
              c.read(interfaceUnavailableProvider.notifier).set(true);
              await t.pump();
              expect(find.text('网络已断开'), findsWidgets);
              c.read(interfaceUnavailableProvider.notifier).set(false);
              await t.pump();
            }
            if (scenario == 'fold') {
              await t.pump(const Duration(seconds: 7));
              expect(inDialog('线路获取较慢'), findsOneWidget);
              expect(inDialog('可以先浏览其他页面，后台会继续获取。'), findsOneWidget);
              await t.tap(find.text('收起，后台继续'));
              await t.pump();
              expect(find.text('收起，后台继续'), findsNothing);
              expect(
                find.descendant(
                  of: find.byType(XbLineCard),
                  matching: find.text('线路获取较慢'),
                ),
                findsOneWidget,
              );
            }
            if (['retry', 'fold', 'retry-switch'].contains(scenario)) {
              outcome(XbSyncOutcome.failed);
              await t.pump();
              final button = find.text(scenario == 'fold' ? '重试' : '重新获取线路');
              if (scenario != 'fold') {
                expect(inDialog('未能获取线路'), findsOneWidget);
                expect(
                  t.getCenter(find.text('先逛逛')).dy,
                  closeTo(t.getCenter(button).dy, 2),
                );
              }
              await t.tap(button);
              await t.tap(button);
              expect(requests, 1);
              if (scenario == 'retry-switch') {
                auth.markUnauthenticated();
                auth.markAuthenticated();
                c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.idle);
                retry.completeError(StateError('old session'));
                await t.pump();
                expect(c.read(nodeReadPhaseProvider), NodeReadPhase.idle);
                expect(find.text('已就绪'), findsNothing);
                expect(find.text('未能获取线路'), findsNothing);
                return;
              }
              retry.complete(XbSyncOutcome.ok);
            }
            outcome(XbSyncOutcome.ok);
            await t.pump();
            expect(lineReady, findsNothing);
            if (scenario == 'rule-entry' || scenario == 'global-entry') {
              Future<void> stillWaiting(List<Group> groups) async {
                c.read(groupsProvider.notifier).value = groups;
                await t.pump();
                await t.pump();
                expect(lineReady, findsNothing);
                expect(find.text('收起，后台继续'), findsOneWidget);
              }

              if (scenario == 'rule-entry') {
                await stillWaiting([
                  group.copyWith(name: 'GLOBAL', hidden: false),
                ]);
                routes();
              } else {
                await stillWaiting([group]);
                final global = group.copyWith(name: 'GLOBAL', hidden: true);
                await stillWaiting([
                  group,
                  global.copyWith(
                    now: 'DIRECT',
                    all: const [Proxy(name: 'DIRECT', type: 'Direct')],
                  ),
                ]);
                c.read(groupsProvider.notifier).value = [
                  group,
                  global.copyWith(
                    now: '线路',
                    all: const [Proxy(name: '线路', type: 'Selector')],
                  ),
                ];
              }
            } else {
              routes();
            }
            await settleRoutes();
            expect(find.text('收起，后台继续'), findsNothing);
            expect(find.text('线路已就绪，可以连接'), findsNothing);
            expect(
              find.descendant(
                of: find.byType(XbLineCard),
                matching: find.text('已就绪'),
              ),
              findsOneWidget,
            );
            expect(find.text('测试线路', findRichText: true), findsWidgets);
            expect(c.read(isStartProvider), isFalse);
            if (scenario == 'ready-switch') {
              auth.markUnauthenticated();
              auth.markAuthenticated();
              await t.pump();
              expect(find.text('已就绪'), findsNothing);
              return;
            }
            await t.pump(const Duration(milliseconds: 1999));
            expect(find.text('已就绪'), findsOneWidget);
            await t.pump(const Duration(milliseconds: 1));
            expect(find.text('已就绪'), findsNothing);
            expect(c.read(isStartProvider), isFalse);
            await t.pump(const Duration(milliseconds: 300));
            if (scenario == 'target-reset') {
              await t.tap(find.byType(XbLineCard));
              await t.pump();
              await t.pump(const Duration(milliseconds: 450));
              NodesTab nodes() => t.widget<NodesTab>(find.byType(NodesTab));
              expect(nodes().targetGroup, '线路');
              expect(nodes().targetNode, '测试线路');
              auth.markUnauthenticated();
              auth.markAuthenticated();
              await t.pump();
              expect(nodes().targetGroup, isNull);
              expect(nodes().targetNode, isNull);
            }
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            c.dispose();
            ErrorWidget.builder = oldError;
          }
        });
      }
    }
  }
}
