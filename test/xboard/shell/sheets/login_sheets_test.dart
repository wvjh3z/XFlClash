/// W5 — 登录/注册/忘记密码 sheet 单测。
///
/// 覆盖：bootstrap gate（R5.2）/ 邮箱白名单后缀下拉 vs 空白名单单框（R5.6）/
/// 字段顺序验证码在密码上方（R5.7）/ 渐进 sheet 不全屏（R5.3）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/email_suffixes_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/shell/sheets/login_sheet.dart';
import 'package:fl_clash/xboard/shell/sheets/register_sheet.dart';
import 'package:fl_clash/xboard/shell/sheets/forgot_pwd_sheet.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;

class _MockService extends Mock implements XboardService {}

Future<void> pumpWithSheet(
  WidgetTester tester, {
  required bool ready,
  List<String> suffixes = const [],
  ThemeData? theme,
  required Future<void> Function(BuildContext) open,
}) async {
  final service = _MockService();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        xboardServiceProvider.overrideWithValue(service),
        bootstrapReadyProvider.overrideWith(() => _FakeReady(ready)),
        emailSuffixesProvider.overrideWith((ref) async => suffixes),
      ],
      child: MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => open(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

class _FakeReady extends BootstrapReady {
  _FakeReady(this._v);
  final bool _v;
  @override
  bool build() => _v;
}

void main() {
  testWidgets('重置密码期间切换账号，旧响应不能关闭表单或显示成功', (tester) async {
    await pumpWithSheet(tester, ready: true, open: showForgotPwdSheet);
    final sheet = find.byType(ForgotPwdSheet);
    final container = ProviderScope.containerOf(
      tester.element(sheet),
      listen: false,
    );
    final service = container.read(xboardServiceProvider);
    final result = Completer<XbResult<bool>>();
    when(
      () => service.forgotPassword(any(), any(), any()),
    ).thenAnswer((_) => result.future);
    await tester.enterText(find.byType(TextField).first, 'old@example.com');
    await tester.enterText(find.byType(TextField).at(1), '123456');
    await tester.enterText(find.byType(TextField).last, 'password');
    final submit = find.widgetWithText(FilledButton, '重置密码');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pump();
    verify(
      () => service.forgotPassword('old@example.com', '123456', 'password'),
    ).called(1);
    container.read(authStateProvider.notifier).markAuthenticated();
    result.complete(const XbSuccess(true));
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(find.text('密码已重置，请用新密码登录'), findsNothing);
  });

  for (final width in [599.0, 1280.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('登录、注册与重置密码共用遮罩和表单底色 $width $brightness', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.reset);
        await pumpWithSheet(
          tester,
          ready: true,
          suffixes: const ['example.com', 'test.invalid'],
          theme: ThemeData(brightness: brightness),
          open: showLoginSheet,
        );
        final tokens =
            brightness == Brightness.dark ? XbTokens.dark : XbTokens.light;
        void check(Type sheet) {
          final context = tester.element(find.byType(sheet));
          final scheme = Theme.of(context).colorScheme;
          final route = ModalRoute.of(context)!;
          expect(route.barrierColor, XbTokens.loginScrim);
          expect(route.barrierDismissible, isTrue);
          final fields = find.byType(InputDecorator);
          expect(fields, findsNWidgets(sheet == LoginSheet ? 2 : 4));
          for (final field in tester.widgetList<InputDecorator>(fields)) {
            final decoration = field.decoration;
            expect(decoration.filled, isTrue);
            expect(decoration.fillColor, tokens.actionSurface);
            expect(decoration.enabledBorder?.borderSide.color, tokens.actionEdge);
            expect(decoration.focusedBorder?.borderSide.color, scheme.primary);
            expect(decoration.errorBorder?.borderSide.color, scheme.error);
          }
          if (sheet != LoginSheet) {
            final send = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '获取验证码'));
            expect(send.style!.backgroundColor!.resolve({WidgetState.disabled}), tokens.actionSurface);
            expect(send.style!.backgroundColor!.resolve({}), isNot(tokens.sfc));
          }
        }

        check(LoginSheet);
        await tester.tap(find.text('立即注册'));
        await tester.pumpAndSettle();
        check(RegisterSheet);
        await tester.ensureVisible(find.text('返回登录'));
        await tester.tap(find.text('返回登录'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('忘记密码？'));
        await tester.pumpAndSettle();
        check(ForgotPwdSheet);
      });
    }

    testWidgets('登录弹窗 $width：注册/忘记密码切换与返回', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpWithSheet(tester, ready: true, open: showLoginSheet);
      await tester.tap(find.text('立即注册'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginSheet), findsNothing);
      expect(find.byType(RegisterSheet), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(3));
      expect(find.byType(Dialog), width >= 600 ? findsOneWidget : findsNothing);
      await tester.tap(find.text('返回登录'));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterSheet), findsNothing);
      expect(find.byType(LoginSheet), findsOneWidget);
      await tester.tap(find.text('忘记密码？'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginSheet), findsNothing);
      expect(find.byType(ForgotPwdSheet), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(3));
      expect(find.byType(Dialog), width >= 600 ? findsOneWidget : findsNothing);
      Navigator.of(tester.element(find.byType(ForgotPwdSheet))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ForgotPwdSheet), findsNothing);
      expect(find.text('open'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final open in [showForgotPwdSheet, showRegisterSheet]) {
    testWidgets('independent auth sheet $open can return to login', (
      tester,
    ) async {
      await pumpWithSheet(tester, ready: true, open: open);
      await tester.ensureVisible(find.text('返回登录'));
      await tester.tap(find.text('返回登录'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginSheet), findsOneWidget);
      Navigator.of(tester.element(find.byType(LoginSheet))).pop();
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
      expect(find.text('返回登录'), findsNothing);
    });
  }

  testWidgets('LoginSheet：bootstrap 未就绪 → 按钮「准备中…」禁用（R5.2）', (tester) async {
    await pumpWithSheet(tester, ready: false, open: showLoginSheet);
    expect(find.text('准备中…'), findsOneWidget);
    final btn = tester.widget<FilledButton>(
      find.ancestor(of: find.text('准备中…'), matching: find.byType(FilledButton)),
    );
    expect(btn.onPressed, isNull);
  });

  testWidgets('LoginSheet：bootstrap 就绪 → 按钮「登录」可用', (tester) async {
    await pumpWithSheet(tester, ready: true, open: showLoginSheet);
    expect(find.text('登录'), findsWidgets);
    expect(find.text('立即注册'), findsOneWidget);
    expect(find.text('忘记密码？'), findsOneWidget);
  });

  testWidgets('窄屏大字号下邮箱验证码与发送按钮分行', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpWithSheet(
      tester,
      ready: true,
      suffixes: const ['mail.com'],
      open: showRegisterSheet,
    );
    final code = find.widgetWithText(TextField, '邮箱验证码');
    final send = find.widgetWithText(OutlinedButton, '获取验证码');
    expect(
      tester.getBottomLeft(code).dy,
      lessThanOrEqualTo(tester.getTopLeft(send).dy),
    );
  });

  testWidgets('RegisterSheet：有白名单 → 后缀下拉（R5.6）+ 验证码在密码上方（R5.7）', (
    tester,
  ) async {
    await pumpWithSheet(
      tester,
      ready: true,
      suffixes: const ['gmail.com', 'qq.com'],
      open: showRegisterSheet,
    );
    // 后缀下拉存在。
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(find.text('@gmail.com'), findsWidgets);
    // 字段顺序：验证码 label 在密码 label 之上（y 坐标更小）。
    final codeY = tester.getTopLeft(find.text('邮箱验证码')).dy;
    final pwY = tester.getTopLeft(find.text('设置密码')).dy;
    expect(codeY, lessThan(pwY));
  });

  testWidgets('RegisterSheet：空白名单 → 单邮箱框（无后缀下拉，F208）', (tester) async {
    await pumpWithSheet(
      tester,
      ready: true,
      suffixes: const [],
      open: showRegisterSheet,
    );
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('邮箱账号'), findsOneWidget);
  });
}
