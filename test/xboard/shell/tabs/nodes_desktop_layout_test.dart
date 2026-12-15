library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart' show ProxiesTabState, Group, Proxy;
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/app.dart' show groupsProvider;
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/nodes_tab.dart';
import '../_node_profile_stub.dart';

class _FakeAuth extends AuthStateNotifier {
  _FakeAuth(this._initial);
  final AuthState _initial;
  @override
  AuthState build() => _initial;
}

ProxiesTabState _twoNodeTab() => const ProxiesTabState(
  groups: [
    Group(
      type: GroupType.Selector,
      name: '香港',
      now: '港A',
      all: [
        Proxy(name: '港A', type: 'ss'),
        Proxy(name: '港B', type: 'vmess'),
      ],
    ),
    Group(
      type: GroupType.Selector,
      name: '日本',
      now: '日A',
      all: [Proxy(name: '日A', type: 'ss')],
    ),
  ],
  currentGroupName: '香港',
  proxyCardType: ProxyCardType.standard,
);

Future<void> pumpDesktopNodes(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1280, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final state = _twoNodeTab();
  final overrides = [
    authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
    confirmedNodeProfile,
    proxiesTabStateProvider.overrideWith((ref) => state),
    groupsProvider.overrideWithValue(state.groups),
    selectedMapProvider.overrideWith((_) => const {'香港': '港A', '日本': '日A'}),
  ];
  for (final g in state.groups) {
    overrides.add(selectedProxyNameProvider(g.name).overrideWithValue(g.now));
    overrides.add(proxyNameProvider(g.name).overrideWithValue(null));
    for (final p in g.all) {
      overrides.add(
        delayProvider(
          proxyName: p.name,
          testUrl: g.testUrl,
        ).overrideWithValue(48),
      );
    }
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: const MaterialApp(home: Scaffold(body: NodesTab())),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    '桌面：固定标题分组与独立操作 + 双列节点网格',
    (tester) async {
      await pumpDesktopNodes(tester);

      expect(find.text('节点列表'), findsOneWidget);
      expect(find.text('线路分组'), findsNothing);
      expect(
        find.byKey(const ValueKey('nodes-action-capsule')),
        findsOneWidget,
      );
      expect(find.text('测延迟'), findsOneWidget);
      expect(find.text('刷新节点'), findsOneWidget);

      // 选中「香港」组的两节点都在，双列并排。
      final aRect = tester.getRect(find.text('港A', findRichText: true));
      final bRect = tester.getRect(find.text('港B', findRichText: true));
      expect(find.text('已选'), findsNothing);
      expect(find.text('当前线路'), findsOneWidget);
      expect(find.text('12 ms'), findsNWidgets(2));
      expect(find.text('48 ms'), findsNothing);
      expect(
        (aRect.top - bRect.top).abs(),
        lessThan(20),
        reason: '两节点应在同一行（双列网格）',
      );
      expect(
        aRect.center.dx,
        lessThan(bRect.center.dx),
        reason: '港A 应在港B 左侧（双列）',
      );

      final strip = tester.getRect(find.text('香港', findRichText: true).first);
      final actions = tester.getRect(
        find.byKey(const ValueKey('nodes-action-capsule')),
      );
      expect(strip.center.dy, closeTo(actions.center.dy, 2));
      expect(strip.right, lessThan(actions.left));
      expect(strip.bottom, lessThan(aRect.top));
      await tester.binding.setSurfaceSize(const Size(620, 600));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.text('港A', findRichText: true)).dy,
        closeTo(tester.getCenter(find.text('港B', findRichText: true)).dy, 2),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );
}
