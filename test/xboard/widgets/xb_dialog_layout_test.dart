import 'dart:async';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart';
import 'package:fl_clash/xboard/widgets/xb_update_dialog.dart';
import 'package:fl_clash/xboard/widgets/xb_welcome_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../../_fixtures/fake_connectivity.dart';

Future<BuildContext> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  double scale,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final links = FakeConnectivity();
  addTearDown(links.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [xboardConnectivityClientProvider.overrideWithValue(links)],
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
        home: const Scaffold(),
      ),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

Future<void> _reachActions(WidgetTester tester, List<String> labels) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  if (find.text(labels.last).hitTestable().evaluate().isEmpty) {
    // Drag beside the changelog so its own scroll view does not consume it.
    final viewport = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Scrollable),
    ).first;
    await tester.dragFrom(
      tester.getRect(viewport).centerLeft + const Offset(10, 0),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
  }
  for (final label in labels) {
    expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
  }
  expect(tester.takeException(), isNull);
}

void main() {
  tearDown(XboardConfig.resetForTest);
  for (final size in [const Size(640, 320), const Size(320, 640)]) {
    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        final scenario = '$size $brightness ${scale}x';
        testWidgets('首启 $scenario', (tester) async {
          XboardConfig.bind(
            const XboardConfig(
              subscribeUserAgent: 'fixture',
              devApiEndpoint: '',
              devSubscriptionEndpoint: '',
              debug: true,
              kIsTest: true,
              appName: '测试品牌',
            ),
          );
          final context = await _mount(tester, size, brightness, scale);
          final decision = XbWelcomeDialog.show(context);
          await _reachActions(tester, ['退出', '同意并开始']);
          expect(find.text('欢迎使用测试品牌'), findsOneWidget);
          expect(
            find.image(const AssetImage('assets/images/icon.png')),
            findsOneWidget,
          );
          final primary = tester.getSize(find.byType(XbGradientAction));
          final secondary = tester.getSize(find.byType(XbSecondaryAction));
          expect(primary.width / secondary.width, closeTo(1.6, 0.01));
          final agree = brightness == Brightness.light;
          await tester.tap(find.text(agree ? '同意并开始' : '退出'));
          await tester.pumpAndSettle();
          expect(await decision, agree);
        });

        for (final force in [false, true]) {
          testWidgets('更新 force=$force $scenario', (tester) async {
            final context = await _mount(tester, size, brightness, scale);
            unawaited(
              showXbUpdateDialog(
                context,
                AppUpdateModel(
                  versionCode: 99,
                  versionName: '0.0.2',
                  region: 'unknown',
                  downloads: const [],
                  sha256: '',
                  changelog: '1. 新增版本更新检查功能\n2. 首页右上角更新提示\n3. 优化连接稳定性',
                  force: force,
                ),
              ),
            );
            await _reachActions(tester, [if (!force) '以后再说', '立即更新']);
            if (force) {
              expect(find.text('以后再说'), findsNothing);
            } else {
              await tester.tap(find.text('以后再说'));
              await tester.pumpAndSettle();
              expect(find.byType(AlertDialog), findsNothing);
            }
          });
        }
      }
    }
  }
}
