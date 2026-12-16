/// W3.3 — XbLineCard 单测（选中节点+分组 / selectedMap 链 / 全局默认 / 空态 / 点击）。
///
/// 适配器 currentSelection 数据源：`groupsProvider`(保留 core now) + `selectedMapProvider`
/// + `patchClashConfigProvider`(mode) + `currentProfileProvider`(currentGroupName)。
/// 测试用 groupsProvider/selectedMap/mode override；currentGroupName 走「首个非 GLOBAL」回退。
library;

import 'dart:async';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart'
    show Group, Proxy, PatchClashConfig, ProxiesTabState;
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/providers.dart'
    show
        selectedMapProvider,
        groupsProvider,
        currentProfileProvider,
        proxiesTabStateProvider;
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/config/xb_global_policy.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/subscription_sync_status.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_line_card.dart';
import 'package:fl_clash/xboard/shell/widgets/xb_login_progress.dart';
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart';
import '../_node_profile_stub.dart';

class _Sync extends Mock implements XboardSubscriptionService {}

Future<void> pumpCard(
  WidgetTester tester, {
  required bool isStart,
  required List<Group> groups,
  Map<String, String> selectedMap = const {},
  Mode mode = Mode.rule,
  VoidCallback? onTap,
  bool blocked = false,
  bool embedded = false,
  XboardSubscriptionService? sync,
}) async {
  final container = ProviderContainer(
    overrides: [
      if (sync == null) confirmedNodeProfile,
      isStartProvider.overrideWith((ref) => isStart),
      if (sync != null) ...[
        subscriptionServiceProvider.overrideWithValue(sync),
        userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
          email: 'fixture@example.invalid', uuid: 'fixture', planId: 1,
          totalBytes: 100, usedBytes: 80,
        )),
      ],
      groupsProvider.overrideWithValue(groups),
      proxiesTabStateProvider.overrideWith(
        (_) => ProxiesTabState(
          groups: groups,
          currentGroupName: null,
          proxyCardType: ProxyCardType.standard,
        ),
      ),
      selectedMapProvider.overrideWith((ref) => selectedMap),
      currentProfileProvider.overrideWith((ref) => null),
      patchClashConfigProvider.overrideWithBuild(
        (ref, _) => PatchClashConfig(mode: mode),
      ),
    ],
  );
  addTearDown(container.dispose);
  if (sync == null) container.read(authStateProvider.notifier).markAuthenticated();
  container.read(bootstrapReadyProvider.notifier).set(true);
  container.read(coreStatusProvider.notifier).value = isStart
      ? CoreStatus.connected
      : CoreStatus.disconnected;
  final card = XbLineCard(
    blockedWithoutNodes: blocked,
    embedded: embedded,
    onTapToNodes: onTap == null ? null : (group, node) => onTap(),
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: sync == null ? card : XbLoginProgressHost(
            child: Center(
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: SizedBox(width: 284, child: card),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// 单层 selector 组（now 由 core 填，未连接则空）。
List<Group> _singleGroup({String? now}) => [
  Group(
    type: GroupType.Selector,
    name: '智能优选',
    now: now,
    all: const [
      Proxy(name: '香港01', type: 'ss'),
      Proxy(name: '香港02', type: 'ss'),
    ],
  ),
];

void main() {
  for (final embedded in [false, true]) {
    testWidgets('折叠重试使用描边按钮，大字不截断，连点只请求一次 embedded=$embedded', (tester) async {
      final sync = _Sync();
      final pending = Completer<XbSyncOutcome>();
      when(() => sync.isSyncing).thenReturn(false);
      when(() => sync.sync(force: true)).thenAnswer((_) => pending.future);
      var navigations = 0;
      await pumpCard(tester, isStart: false, groups: const [], sync: sync,
          embedded: embedded, onTap: () => navigations++);
      final c = ProviderScope.containerOf(tester.element(find.byType(XbLineCard)));
      final auth = c.read(authStateProvider.notifier);
      await auth.completeAuthentication(token: 'fixture', attempt: auth.startAuthenticating());
      c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.failed);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('先逛逛'));
      await tester.pump();
      final button = find.widgetWithText(XbSecondaryAction, '重试');
      expect(button.hitTestable(), findsOneWidget);
      for (final label in ['未能获取线路', '无需重新登录，请重试']) {
        final text = find.text(label);
        expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse);
        expect(tester.getRect(text).right, lessThan(tester.getRect(button).left));
      }
      await tester.tap(button);
      await tester.tap(button);
      verify(() => sync.sync(force: true)).called(1);
      expect(navigations, 0);
      pending.complete(XbSyncOutcome.ok);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('无可用线路与已选线路同高，整卡进节点 embedded=$embedded', (tester) async {
      await pumpCard(
        tester,
        isStart: false,
        groups: _singleGroup(),
        embedded: embedded,
      );
      final card = find.byType(XbLineCard);
      final height = tester.getSize(card).height;
      var taps = 0;
      await pumpCard(
        tester,
        isStart: false,
        groups: const [],
        blocked: true,
        embedded: embedded,
        onTap: () => taps++,
      );
      expect(tester.getSize(card).height, height);
      expect(find.text('暂无可用线路', findRichText: true), findsOneWidget);
      expect(find.text('去节点页刷新，或查看套餐'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.wifi_off));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.chevron_right));
      expect(taps, 2);
    });
  }
  testWidgets('已连接 → 上行节点名 + 下行「当前分组：X」（now 来自 core）', (tester) async {
    await pumpCard(tester, isStart: true, groups: _singleGroup(now: '香港01'));
    expect(find.text('香港01', findRichText: true), findsOneWidget);
    expect(find.text('当前分组：智能优选', findRichText: true), findsOneWidget);
  });

  testWidgets('未连接(now 全空) → 沿 selectedMap 链下钻显示叶子节点 + 所属分组', (tester) async {
    await pumpCard(
      tester,
      isStart: false,
      selectedMap: const {'智能优选': '香港', '香港': '🇭🇰 香港 BGP 02'},
      groups: const [
        Group(
          type: GroupType.Selector,
          name: '智能优选',
          all: [
            Proxy(name: '香港', type: 'Selector'),
            Proxy(name: '日本', type: 'Selector'),
          ],
        ),
        Group(
          type: GroupType.Selector,
          name: '香港',
          all: [Proxy(name: '🇭🇰 香港 BGP 02', type: 'ss')],
        ),
      ],
    );
    expect(find.text('🇭🇰 香港 BGP 02', findRichText: true), findsOneWidget);
    expect(find.text('当前分组：香港', findRichText: true), findsOneWidget);
  });

  testWidgets('未连接 + selectedMap 无该组 → 回退首个真实节点（不再显示「未选择」）', (tester) async {
    // 用户从未手选、core 未运行：仍应显示该组首个真实节点（跳过 DIRECT 等内置）。
    await pumpCard(
      tester,
      isStart: false,
      groups: const [
        Group(
          type: GroupType.Selector,
          name: '智能优选',
          all: [
            Proxy(name: 'DIRECT', type: 'Direct'),
            Proxy(name: '香港01', type: 'ss'),
          ],
        ),
      ],
    );
    expect(find.text('香港01', findRichText: true), findsOneWidget);
    expect(find.text('当前分组：智能优选', findRichText: true), findsOneWidget);
    expect(find.text('未选择线路', findRichText: true), findsNothing);
  });

  for (final (name, type) in [('DIRECT', 'Direct'), ('REJECT', 'Reject')]) {
    testWidgets('已连接 GLOBAL 的 $name 回读不被首个代理候选替代', (tester) async {
      await pumpCard(
        tester,
        isStart: true,
        mode: Mode.global,
        groups: [
          Group(
            type: GroupType.Selector,
            name: 'GLOBAL',
            now: name,
            all: [Proxy(name: name, type: type), const Proxy(name: '香港01', type: 'ss')],
          ),
        ],
      );
      expect(find.text(name, findRichText: true), findsOneWidget);
      expect(find.text('香港01', findRichText: true), findsNothing);
    });
  }

  for (final now in [null, '', '已删除']) {
    testWidgets('已连接 GLOBAL 不用保存值或候选代替无效回读 $now', (tester) async {
      await pumpCard(
        tester,
        isStart: true,
        mode: Mode.global,
        selectedMap: const {'GLOBAL': '日本 02'},
        groups: [
          Group(name: 'GLOBAL', type: GroupType.Selector, now: now, all: const [
            Proxy(name: '香港 01', type: 'ss'),
            Proxy(name: '日本 02', type: 'ss'),
          ]),
        ],
      );
      expect(find.text('香港 01', findRichText: true), findsNothing);
      expect(find.text('日本 02', findRichText: true), findsNothing);
      expect(find.text('未选择线路', findRichText: true), findsOneWidget);
    });
  }

  for (final started in [false, true]) {
    testWidgets('自动空组直接提示无线路，started=$started', (tester) async {
      await pumpCard(tester, isStart: started, mode: Mode.global, groups: [
        Group(name: 'GLOBAL', type: GroupType.Selector, hidden: true, icon: xbGlobalIcon,
          now: 'REJECT', all: const [Proxy(name: 'REJECT', type: 'Reject')]),
      ]);
      expect(find.text('暂无可用线路', findRichText: true), findsOneWidget);
      expect(find.text('连接后自动优选', findRichText: true), findsNothing);
    });

    testWidgets('空白回读和保存值不显示为线路，started=$started', (tester) async {
      await pumpCard(tester, isStart: started, mode: Mode.global,
        selectedMap: const {'GLOBAL': '   '}, groups: const [
          Group(name: 'GLOBAL', type: GroupType.Selector, now: '   ',
            all: [Proxy(name: '   ', type: 'ss'), Proxy(name: 'A', type: 'ss')]),
        ]);
      expect(find.text('   ', findRichText: true), findsNothing);
      expect(find.text(started ? '未选择线路' : 'A', findRichText: true), findsOneWidget);
    });
  }

  testWidgets('全局模式首次 → 入口取 GLOBAL 组 + 回退默认节点', (tester) async {
    await pumpCard(
      tester,
      isStart: false,
      mode: Mode.global,
      groups: const [
        // 业务组在前，但 global 模式入口应取 GLOBAL。
        Group(
          type: GroupType.Selector,
          name: '智能优选',
          all: [Proxy(name: '香港01', type: 'ss')],
        ),
        Group(
          type: GroupType.Selector,
          name: 'GLOBAL',
          all: [
            Proxy(name: '🇯🇵 东京 01', type: 'ss'),
            Proxy(name: '香港01', type: 'ss'),
          ],
        ),
      ],
    );
    // GLOBAL 组首个真实节点。
    expect(find.text('🇯🇵 东京 01', findRichText: true), findsOneWidget);
    expect(find.text('当前分组：GLOBAL', findRichText: true), findsOneWidget);
  });

  testWidgets('无任何分组 → 占位「未选择线路」', (tester) async {
    await pumpCard(tester, isStart: false, groups: const []);
    expect(find.text('未选择线路', findRichText: true), findsOneWidget);
    expect(find.text('连接后自动优选', findRichText: true), findsOneWidget);
  });

  testWidgets('点击 → 触发切节点 Tab 回调', (tester) async {
    var tapped = false;
    await pumpCard(
      tester,
      isStart: true,
      groups: _singleGroup(now: '香港01'),
      onTap: () => tapped = true,
    );
    await tester.tap(find.byType(XbLineCard));
    expect(tapped, isTrue);
  });

  testWidgets('点击回调带出选中节点的分组+节点名（供节点页定位）', (tester) async {
    String? gotGroup;
    String? gotNode;
    final container = ProviderContainer(
      overrides: [
        confirmedNodeProfile,
        isStartProvider.overrideWith((ref) => true),
        groupsProvider.overrideWithValue(const [
          Group(
            type: GroupType.Selector,
            name: '香港',
            now: '🇭🇰 香港 BGP 02',
            all: [Proxy(name: '🇭🇰 香港 BGP 02', type: 'ss')],
          ),
        ]),
        selectedMapProvider.overrideWith(
          (ref) => const {'香港': '🇭🇰 香港 BGP 02'},
        ),
        currentProfileProvider.overrideWith((ref) => null),
        patchClashConfigProvider.overrideWithBuild(
          (ref, _) => const PatchClashConfig(mode: Mode.rule),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(authStateProvider.notifier).markAuthenticated();
    container.read(bootstrapReadyProvider.notifier).set(true);
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: XbLineCard(
              onTapToNodes: (g, n) {
                gotGroup = g;
                gotNode = n;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(XbLineCard));
    expect(gotGroup, '香港');
    expect(gotNode, '🇭🇰 香港 BGP 02');
    container.read(authStateProvider.notifier).markUnauthenticated();
    await tester.tap(find.byType(XbLineCard));
    expect(gotGroup, isNull);
    expect(gotNode, isNull);
  });
}
