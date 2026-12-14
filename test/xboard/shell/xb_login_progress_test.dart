import 'dart:async';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart'
    show Group, Proxy, PatchClashConfig, ProxiesTabState;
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
import 'package:fl_clash/xboard/shell/sheets/login_sheet.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_line_card.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/nodes_tab.dart';
import 'package:fl_clash/xboard/shell/xboard_app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import '_net_detection_stub.dart';

class _Service extends Mock implements XboardService {}

class _Sync extends Mock implements XboardSubscriptionService {}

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
        'cached',
        'fast',
        'logout',
        'denied',
        'offline',
        'waiting',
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
              isStartProvider.overrideWith((_) => false),
              suspendProvider.overrideWith((_) => false),
              groupsProvider.overrideWithBuild(
                (_, _) => scenario == 'cached' ? [group] : <Group>[],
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
          c.read(bootstrapReadyProvider.notifier).set(true);
          c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
          void outcome(XbSyncOutcome result) => c
              .read(subscriptionSyncStatusProvider.notifier)
              .publish(result, auth.sessionRevision);
          void routes() => c.read(groupsProvider.notifier).value = [group];
          try {
            await t.pumpWidget(
              UncontrolledProviderScope(
                container: c,
                child: MaterialApp(
                  theme: ThemeData(
                    brightness: brand == 'brand_a'
                        ? Brightness.light
                        : Brightness.dark,
                  ),
                  home: const XboardAppShell(),
                ),
              ),
            );
            await t.pump();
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
            expect(
              inDialog(scenario == 'plan-first' ? '正在同步套餐' : '正在获取线路'),
              findsOneWidget,
            );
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
              await t.pump();
              await t.pump();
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
              outcome(XbSyncOutcome.waitingForCore);
              c.read(groupsProvider.notifier).value = [
                const Group(
                  type: GroupType.Selector,
                  name: 'placeholder',
                  all: [Proxy(name: 'DIRECT', type: 'Direct')],
                ),
              ];
              await t.pump();
              expect(find.text('等待内核'), findsOneWidget);
              expect(find.text('已就绪'), findsNothing);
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
            expect(find.text('已就绪'), findsNothing);
            if (scenario == 'rule-entry' || scenario == 'global-entry') {
              Future<void> stillWaiting(List<Group> groups) async {
                c.read(groupsProvider.notifier).value = groups;
                await t.pump();
                await t.pump();
                expect(find.text('已就绪'), findsNothing);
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
            await t.pump();
            await t.pump();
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
