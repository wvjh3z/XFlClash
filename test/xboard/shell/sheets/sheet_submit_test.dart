/// W5 补测 — 登录/注册/忘记密码 sheet 的提交路径（校验 / 成功 / 失败），提覆盖。
///
/// 组件测试：常规场景替换反腐层，注册二步登录另走生产服务和可控 SDK。
library;

import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/email_suffixes_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/shell/sheets/auth_network_hint.dart';
import 'package:fl_clash/xboard/shell/sheets/forgot_pwd_sheet.dart';
import 'package:fl_clash/xboard/shell/sheets/login_sheet.dart';
import 'package:fl_clash/xboard/shell/sheets/register_sheet.dart';
import '../../../_fixtures/fake_xboard_sdk.dart';

class _MockService extends Mock implements XboardService {}

class _FakeReady extends BootstrapReady {
  @override
  bool build() => true;
}

void main() {
  late _MockService service;
  late ProviderContainer container;
  late List<String> suffixes;

  setUp(() {
    service = _MockService();
    suffixes = const ['gmail.com'];
    container = ProviderContainer(
      overrides: [
        xboardServiceProvider.overrideWithValue(service),
        bootstrapReadyProvider.overrideWith(() => _FakeReady()),
        emailSuffixesProvider.overrideWith((ref) async => suffixes),
      ],
    );
  });

  tearDown(() => container.dispose());

  /// 直接挂 sheet 内容 widget（不走 showModalBottomSheet，便于断言）。
  Future<void> pump(WidgetTester t, Widget sheet, {ProviderContainer? scope}) async {
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope ?? container,
        child: MaterialApp(home: Scaffold(body: sheet)),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> expectBusy(WidgetTester t, String label) async {
    await t.pump();
    final button = find.widgetWithText(FilledButton, label);
    expect(t.widget<FilledButton>(button).onPressed, isNull);
    expect(find.descendant(of: button, matching: find.byType(CircularProgressIndicator)), findsNothing);
  }

  group('LoginSheet 提交', () {
    testWidgets('空字段 → banner「请输入邮箱和密码」，不调反腐层', (t) async {
      await pump(t, const LoginSheet());
      await t.tap(find.widgetWithText(FilledButton, '登录'));
      await t.pumpAndSettle();
      expect(find.text('请输入邮箱和密码'), findsOneWidget);
      verifyNever(() => service.login(any(), any()));
    });

    testWidgets('成功 → markAuthenticated', (t) async {
      final reply = Completer<XbResult<String>>();
      when(() => service.login(any(), any()))
          .thenAnswer((_) => reply.future);
      await pump(t, const LoginSheet());
      await t.enterText(find.byType(TextField).first, 'a@b.com');
      await t.enterText(find.byType(TextField).last, 'pw');
      await t.tap(find.widgetWithText(FilledButton, '登录'));
      await expectBusy(t, '正在登录…');
      reply.complete(XbResult.success('token'));
      await t.pumpAndSettle();
      expect(container.read(authStateProvider), AuthState.authenticated);
    });

    testWidgets('失败 → banner 显示错误，回未登录', (t) async {
      // 登录失败实际是 HTTP 400 → BusinessError.generic（非 401）；
      // resolveErrorText 透传后端 message（中文原样保留）。
      when(() => service.login(any(), any())).thenAnswer((_) async =>
          XbResult.failure(
              XbDomainError.business(XbBusinessKind.generic, '邮箱或密码错误', null)));
      await pump(t, const LoginSheet());
      await t.enterText(find.byType(TextField).first, 'a@b.com');
      await t.enterText(find.byType(TextField).last, 'wrong');
      await t.tap(find.widgetWithText(FilledButton, '登录'));
      await t.pumpAndSettle();
      expect(container.read(authStateProvider), AuthState.unauthenticated);
      expect(find.textContaining('邮箱或密码错误'), findsOneWidget);
    });
  });

  for (final register in [true, false]) {
    final label = register ? '注册' : '重置密码';
    final send = find.widgetWithText(OutlinedButton, '获取验证码');
    final submit = find.widgetWithText(FilledButton, label);

    Future<Completer<XbResult<bool>>> sendCode(WidgetTester t) async {
      final reply = Completer<XbResult<bool>>();
      when(() => service.sendEmailVerifyCode(any())).thenAnswer(
        (_) => reply.future,
      );
      await t.enterText(find.byType(TextField).first, 'alice');
      await t.tap(send);
      await t.pump();
      expect(find.text('60s'), findsOneWidget);
      return reply;
    }

    const rejected = XbFailure<bool>(
      XbBusiness(XbBusinessKind.generic, '原邮箱被拒绝', null),
    );
    const outcomes = <(String, XbResult<bool>, bool)>[
      ('业务拒绝', rejected, true),
      ('成功', XbSuccess(true), false),
      ('旧适配器 false', XbSuccess(false), false),
      (
        '未确认',
        XbFailure(XbUnconfirmed('sendEmailVerifyCode', '请检查邮箱')),
        false,
      ),
      ('限流', XbFailure(XbRateLimit(sdk.RateLimitKind.generic, null, '')), false),
      (
        '业务限流',
        XbFailure(
          XbBusiness(XbBusinessKind.emailVerifyCodeRateLimit, '', null),
        ),
        false,
      ),
    ];

    final picker = find.byType(DropdownButtonFormField<String>);
    final otherSuffix = find.text('@example.test').hitTestable();

    Future<void> startRequest(
      WidgetTester t, {
      required bool mail,
      ProviderContainer? scope,
    }) async {
      suffixes = const ['gmail.com', 'example.test'];
      await pump(t, const SizedBox.shrink(), scope: scope);
      final open = register ? showRegisterSheet : showForgotPwdSheet;
      unawaited(open(t.element(find.byType(Scaffold))));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'alice');
      if (!mail) {
        await t.enterText(find.byType(TextField).at(1), '123456');
        await t.enterText(find.byType(TextField).last, 'password');
      }
      final action = mail ? send : submit;
      await t.ensureVisible(action);
      await t.pump();
      await t.tap(action);
      await t.pump();
    }

    Future<void> openPicker(WidgetTester t) async {
      await t.ensureVisible(picker);
      await t.pump();
      await t.tap(picker);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(otherSuffix, findsOneWidget);
    }

    Future<void> closePicker(WidgetTester t, {required bool change}) async {
      if (change) {
        await t.tap(otherSuffix);
      } else {
        await t.binding.handlePopRoute();
      }
      await t.pumpAndSettle();
    }

    Completer<XbResult<bool>> submitReply() {
      final reply = Completer<XbResult<bool>>();
      if (register) {
        when(
          () => service.register('alice@gmail.com', 'password', emailCode: '123456'),
        ).thenAnswer((_) => reply.future);
      } else {
        when(
          () => service.forgotPassword('alice@gmail.com', '123456', 'password'),
        ).thenAnswer((_) => reply.future);
      }
      return reply;
    }

    for (final change in [false, true]) {
      final action = change ? '选择新后缀' : '取消';
      for (final (scenario, result, retry) in outcomes) {
        testWidgets('$label 后缀菜单中发码返回$scenario，$action', (t) async {
          final reply = Completer<XbResult<bool>>();
          when(() => service.sendEmailVerifyCode('alice@gmail.com'))
              .thenAnswer((_) => reply.future);
          await startRequest(t, mail: true);
          await openPicker(t);
          reply.complete(result);
          await t.pump();
          expect(otherSuffix, findsOneWidget);
          await closePicker(t, change: change);
          expect(find.text('原邮箱被拒绝'), retry && !change ? findsOneWidget : findsNothing);
          if (retry) {
            expect(t.widget<OutlinedButton>(send).onPressed, isNotNull);
          } else {
            expect(send, findsNothing);
            expect(t.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed, isNull);
          }
          if (change) {
            expect(otherSuffix, findsOneWidget);
            expect(find.byType(AuthNetworkHint), findsNothing);
          }
          verify(() => service.sendEmailVerifyCode(any())).called(1);
          await t.pumpWidget(const SizedBox.shrink());
        });
      }

      testWidgets('$label 后缀菜单中提交成功，$action', (t) async {
        final reply = submitReply();
        when(() => service.login('alice@gmail.com', 'password'))
            .thenAnswer((_) async => const XbFailure(XbServer(500, 'fixture')));
        await startRequest(t, mail: false);
        await openPicker(t);
        reply.complete(const XbSuccess(true));
        await t.pump();
        expect(otherSuffix, findsOneWidget);
        await closePicker(t, change: change);
        if (register) {
          verify(() => service.register(any(), any(), emailCode: any(named: 'emailCode'))).called(1);
          expect(container.read(authStateProvider), AuthState.unauthenticated);
          expect(find.text('注册成功，请手动登录'), change ? findsNothing : findsOneWidget);
          if (change) {
            verifyNever(() => service.login(any(), any()));
          } else {
            verify(() => service.login('alice@gmail.com', 'password')).called(1);
          }
        } else {
          verify(() => service.forgotPassword(any(), any(), any())).called(1);
          expect(find.text('密码已重置，请用新密码登录'), change ? findsNothing : findsOneWidget);
          expect(find.byType(ForgotPwdSheet), change ? findsOneWidget : findsNothing);
        }
        if (change) expect(otherSuffix, findsOneWidget);
      });

      if (!register) {
        for (final (error, message, probe) in const [
          (
            XbBusiness(XbBusinessKind.generic, '重置验证码不正确', null),
            '重置验证码不正确',
            false,
          ),
          (
            XbUnconfirmed('forgotPassword', '请先用新密码登录确认'),
            '请先用新密码登录确认',
            true,
          ),
        ]) {
          testWidgets('重置密码后缀菜单中返回$message，$action', (t) async {
            final reply = submitReply();
            await startRequest(t, mail: false);
            await openPicker(t);
            reply.complete(XbFailure(error));
            await t.pump();
            expect(otherSuffix, findsOneWidget);
            await closePicker(t, change: change);
            expect(find.byType(ForgotPwdSheet), findsOneWidget);
            expect(find.text(message), change ? findsNothing : findsOneWidget);
            expect(
              find.byType(AuthNetworkHint),
              probe && !change ? findsOneWidget : findsNothing,
            );
            expect(find.textContaining('密码已重置'), findsNothing);
            expect(t.widget<FilledButton>(submit).onPressed, isNotNull);
            verify(() => service.forgotPassword(any(), any(), any())).called(1);
          });
        }
      }
    }

    for (final changeSuffix in [false, true]) {
      testWidgets('$label 发码拒绝已显示，修改${changeSuffix ? '后缀' : '前缀'}清除旧提示', (t) async {
        when(() => service.sendEmailVerifyCode('alice@gmail.com'))
            .thenAnswer((_) async => const XbFailure(XbServer(400, '原邮箱被拒绝')));
        await startRequest(t, mail: true);
        await t.pumpAndSettle();
        expect(find.text('原邮箱被拒绝'), findsOneWidget);
        expect(find.byType(AuthNetworkHint), findsOneWidget);
        if (changeSuffix) {
          await openPicker(t);
          await closePicker(t, change: false);
          expect(find.text('原邮箱被拒绝'), findsOneWidget);
          await openPicker(t);
          await closePicker(t, change: true);
        } else {
          await t.enterText(find.byType(TextField).first, 'bob');
          await t.pump();
        }
        expect(find.text('原邮箱被拒绝'), findsNothing);
        expect(find.byType(AuthNetworkHint), findsNothing);
        expect(t.widget<OutlinedButton>(send).onPressed, isNotNull);
        verify(() => service.sendEmailVerifyCode(any())).called(1);
      });
    }

    for (final scenario in [
      '成功', '失败', '先换后缀', '后换后缀', '换号', '切网', '其他弹窗', '弹窗接替菜单',
    ]) {
      testWidgets('$label 后缀菜单遮挡时重新检测：$scenario', (t) async {
        const url = 'https://fixture.test';
        final probe = Completer<bool>();
        final selected = <String>[];
        var calls = 0;
        final race = EndpointRaceController(
          probe: (_) {
            calls++;
            return probe.future;
          },
          onApiSwitch: selected.add,
        )..seedEndpoints([const BootstrapEndpoint(url: url)], []);
        addTearDown(race.dispose);
        container.read(injectedRaceControllerProvider.notifier).set(race);
        when(() => service.sendEmailVerifyCode('alice@gmail.com')).thenAnswer(
          (_) async => const XbFailure(XbServer(500, '原邮箱发送失败')),
        );
        await startRequest(t, mail: true);
        await t.pumpAndSettle();
        final check = find.text('重新检测');
        await t.ensureVisible(check);
        await t.pump();
        await t.tap(check);
        await t.pump();
        expect(find.text('正在检测服务线路'), findsOneWidget);
        await openPicker(t);
        if (scenario == '先换后缀') {
          await closePicker(t, change: true);
        } else if (scenario == '换号') {
          container.read(authStateProvider.notifier).markAuthenticated();
        } else if (scenario == '其他弹窗') {
          unawaited(showLoginSheet(t.element(picker)));
        }
        probe.complete(scenario != '失败');
        await t.pump();
        if (scenario == '切网') {
          race.networkChanged(rerace: false);
        } else if (scenario == '弹窗接替菜单') {
          Navigator.of(t.element(picker)).pop();
          unawaited(showLoginSheet(t.element(picker)));
        }
        if (scenario == '其他弹窗' || scenario == '弹窗接替菜单') {
          await t.pump(const Duration(milliseconds: 400));
          expect(find.byType(LoginSheet), findsOneWidget);
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
        }
        if (scenario != '弹窗接替菜单' && scenario != '先换后缀') {
          expect(otherSuffix, findsOneWidget);
          await closePicker(t, change: scenario == '后换后缀');
        }
        expect(find.text('正在检测服务线路'), findsNothing);
        expect(find.text('已找到可用线路'), scenario == '成功' ? findsOneWidget : findsNothing);
        expect(find.text('暂未找到可用线路'), scenario == '失败' ? findsOneWidget : findsNothing);
        if (scenario == '成功') expect(selected, [url]);
        if (const ['失败', '换号', '先换后缀', '其他弹窗'].contains(scenario)) {
          expect(selected, isEmpty);
        }
        if (scenario == '先换后缀' || scenario == '后换后缀') {
          expect(otherSuffix, findsOneWidget);
          expect(find.byType(AuthNetworkHint), findsNothing);
        }
        expect(calls, 1);
        verify(() => service.sendEmailVerifyCode(any())).called(1);
        verifyNever(() => service.login(any(), any()));
        verifyNever(() => service.register(any(), any(), emailCode: any(named: 'emailCode')));
        verifyNever(() => service.forgotPassword(any(), any(), any()));
      });
    }

    testWidgets('$label 白名单更换后清除原邮箱未确认提示，保留冷却', (t) async {
      await pump(t, register ? const RegisterSheet() : const ForgotPwdSheet());
      final reply = await sendCode(t);
      reply.complete(
        const XbFailure(XbUnconfirmed('sendEmailVerifyCode', '请检查原邮箱')),
      );
      await t.pump();
      expect(find.text('请检查原邮箱'), findsOneWidget);
      expect(find.byType(AuthNetworkHint), findsOneWidget);
      suffixes = const ['new.test'];
      container.invalidate(emailSuffixesProvider);
      await t.pumpAndSettle();
      expect(find.text('@new.test'), findsOneWidget);
      expect(find.text('请检查原邮箱'), findsNothing);
      expect(find.byType(AuthNetworkHint), findsNothing);
      expect(send, findsNothing);
      expect(t.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed, isNull);
      verify(() => service.sendEmailVerifyCode(any())).called(1);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$label 提交成功等待菜单关闭期间换号，忽略旧回包', (t) async {
      final reply = submitReply();
      await startRequest(t, mail: false);
      await openPicker(t);
      reply.complete(const XbSuccess(true));
      await t.pump();
      container.read(authStateProvider.notifier).markAuthenticated();
      await closePicker(t, change: false);
      expect(container.read(authStateProvider), AuthState.authenticated);
      expect(picker, findsOneWidget);
      expect(find.textContaining('密码已重置'), findsNothing);
      verifyNever(() => service.login(any(), any()));
    });

    for (final replaceMenu in [false, true]) {
      testWidgets('$label 其他弹窗覆盖时忽略旧提交，替换菜单=$replaceMenu', (t) async {
        final reply = submitReply();
        await startRequest(t, mail: false);
        if (replaceMenu) {
          await openPicker(t);
          reply.complete(const XbSuccess(true));
          await t.pump();
          Navigator.of(t.element(picker)).pop();
        }
        // Push before the dropdown completion can resume.
        unawaited(showLoginSheet(t.element(picker)));
        if (!replaceMenu) reply.complete(const XbSuccess(true));
        await t.pumpAndSettle();
        expect(find.byType(LoginSheet), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(picker, findsOneWidget);
        expect(find.textContaining('密码已重置'), findsNothing);
        verifyNever(() => service.login(any(), any()));
      });
    }

    if (register) {
      Future<void> expectLockedEmail(WidgetTester t) async {
        final email = t.widget<TextField>(find.byType(TextField).first);
        expect(email.enabled, isFalse);
        expect(email.controller!.text, 'alice');
        expect(t.widget<DropdownButtonFormField<String>>(picker).onChanged, isNull);
        await t.ensureVisible(picker);
        await t.pump();
        await t.tap(picker, warnIfMissed: false);
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(otherSuffix, findsNothing);
        expect(find.text('@gmail.com'), findsOneWidget);
      }

      for (final success in [true, false]) {
        testWidgets('取消后缀菜单后仅二步登录期间锁定邮箱 success=$success', (t) async {
          final reply = submitReply();
          final login = Completer<XbResult<String>>();
          when(() => service.login('alice@gmail.com', 'password'))
              .thenAnswer((_) => login.future);
          await startRequest(t, mail: false);
          await openPicker(t);
          reply.complete(const XbSuccess(true));
          await t.pump();
          verifyNever(() => service.login(any(), any()));
          await closePicker(t, change: false);
          verify(() => service.login('alice@gmail.com', 'password')).called(1);
          await expectLockedEmail(t);
          login.complete(success
              ? const XbSuccess('fixture')
              : const XbFailure(XbServer(500, 'fixture')));
          await t.pumpAndSettle();
          expect(find.byType(RegisterSheet), success ? findsNothing : findsOneWidget);
          expect(find.text('注册成功，请手动登录'), success ? findsNothing : findsOneWidget);
          expect(container.read(authStateProvider),
              success ? AuthState.authenticated : AuthState.unauthenticated);
          if (!success) {
            await t.enterText(find.byType(TextField).first, 'another');
            await t.pump();
            expect(find.text('注册成功，请手动登录'), findsNothing);
          }
        });
      }

      for (final (success, emptyReload) in const [
        (true, false), (false, false), (false, true),
      ]) {
        testWidgets('生产 loginForRequest 锁定原邮箱 success=$success 后缀重载为空=$emptyReload', (t) async {
          final instance = FakeXBoardSDK();
          final api = FakeAuthApi();
          final config = FakeConfigApi();
          var loads = 0;
          when(() => instance.config).thenReturn(config);
          when(config.getConfig).thenAnswer((_) async {
            loads++;
            return sdk.ConfigModel(
              emailWhitelistSuffix: loads > 1 && emptyReload ? const [] : suffixes,
            );
          });
          final login = Completer<sdk.SdkResult<String>>();
          final save = Completer<void>();
          var snapshot = const sdk.AuthSessionSnapshot(
            revision: 0,
            state: sdk.AuthState.unauthenticated,
          );
          String? token;
          when(() => instance.auth).thenReturn(api);
          when(() => instance.authSession).thenAnswer((_) => snapshot);
          when(instance.getToken).thenAnswer((_) async => token);
          when(() => api.registerResult(
            'alice@gmail.com', 'password', emailCode: '123456', inviteCode: null,
          )).thenAnswer((_) async => sdk.SdkResult.success(true));
          when(() => api.loginResult(any(), any())).thenAnswer((_) => login.future);
          when(() => instance.saveTokenIfSession(any(), any())).thenAnswer((call) async {
            await save.future;
            if (call.positionalArguments[1] != snapshot.revision) return null;
            token = call.positionalArguments[0] as String;
            snapshot = const sdk.AuthSessionSnapshot(
              revision: 1,
              state: sdk.AuthState.authenticated,
            );
            return snapshot;
          });
          final scope = ProviderContainer(overrides: [
            bootstrapReadyProvider.overrideWith(() => _FakeReady()),
          ]);
          addTearDown(scope.dispose);
          scope.read(xboardSdkProvider.notifier).set(instance);
          await startRequest(t, mail: false, scope: scope);
          await t.pump();
          verify(() => api.loginResult('alice@gmail.com', 'password')).called(1);
          await expectLockedEmail(t);
          if (success) {
            login.complete(sdk.SdkResult.success('fixture'));
            await t.pump();
            verify(() => instance.saveTokenIfSession('fixture', 0)).called(1);
            await expectLockedEmail(t);
            save.complete();
          } else {
            login.completeError(StateError('controlled login failure'));
          }
          await t.pumpAndSettle();
          if (success) {
            expect(token, 'fixture');
            expect(scope.read(authStateProvider), AuthState.authenticated);
            expect(find.byType(RegisterSheet), findsNothing);
          } else {
            verifyNever(() => instance.saveTokenIfSession(any(), any()));
            expect(scope.read(authStateProvider), AuthState.unauthenticated);
            expect(loads, greaterThan(1));
            expect(picker, emptyReload ? findsNothing : findsOneWidget);
            expect(find.text('注册成功，请手动登录'), findsOneWidget);
            if (emptyReload) {
              await t.enterText(find.byType(TextField).first, 'bob');
              await t.pump();
              expect(find.text('bob'), findsOneWidget);
            } else {
              await openPicker(t);
              await closePicker(t, change: true);
              expect(otherSuffix, findsOneWidget);
            }
            expect(find.text('注册成功，请手动登录'), findsNothing);
          }
          verify(() => api.registerResult(
            'alice@gmail.com', 'password', emailCode: '123456', inviteCode: null,
          )).called(1);
          verifyNever(() => api.loginResult(any(), any()));
          await t.pumpWidget(const SizedBox.shrink());
        });
      }
    }

    for (final (scenario, result, retry) in outcomes) {
      testWidgets('$label 改邮箱后发码返回$scenario：独立处理冷却，保留新邮箱反馈', (t) async {
        await pump(
          t,
          register ? const RegisterSheet() : const ForgotPwdSheet(),
        );
        final reply = await sendCode(t);
        await t.enterText(find.byType(TextField).first, 'bob');
        await t.tap(submit);
        await t.pump();
        expect(find.textContaining('请完整填写'), findsOneWidget);
        reply.complete(result);
        await t.pump(Duration.zero);
        expect(find.textContaining('请完整填写'), findsOneWidget);
        expect(find.byType(AuthNetworkHint), findsNothing);
        if (retry) {
          expect(t.widget<OutlinedButton>(send).onPressed, isNotNull);
          when(
            () => service.sendEmailVerifyCode('bob@gmail.com'),
          ).thenAnswer((_) async => const XbSuccess(true));
          await t.tap(send);
          await t.pump();
          verify(() => service.sendEmailVerifyCode('bob@gmail.com')).called(1);
        }
        expect(find.text('60s'), findsOneWidget);
        verify(() => service.sendEmailVerifyCode('alice@gmail.com')).called(1);
        await t.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('$label 发码异常时提示核对并保留冷却', (t) async {
      await pump(t, register ? const RegisterSheet() : const ForgotPwdSheet());
      final reply = await sendCode(t);
      reply.completeError(TimeoutException('fixture'));
      await t.pump(Duration.zero);
      expect(find.textContaining('验证码发送结果尚未确认'), findsOneWidget);
      expect(find.byType(AuthNetworkHint), findsOneWidget);
      expect(find.text('60s'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$label 后缀列表改变时，按当前有效邮箱过滤旧反馈', (t) async {
      await pump(t, register ? const RegisterSheet() : const ForgotPwdSheet());
      final reply = await sendCode(t);
      suffixes = const ['new.test'];
      container.invalidate(emailSuffixesProvider);
      await t.pumpAndSettle();
      expect(find.text('@new.test'), findsOneWidget);
      reply.complete(rejected);
      await t.pump(Duration.zero);
      expect(find.text('原邮箱被拒绝'), findsNothing);
      expect(t.widget<OutlinedButton>(send).onPressed, isNotNull);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$label 旧发码拒绝不能解除下一轮冷却或覆盖反馈', (t) async {
      await pump(t, register ? const RegisterSheet() : const ForgotPwdSheet());
      final first = await sendCode(t);
      await t.pump(const Duration(seconds: 60));
      final second = await sendCode(t);
      second.complete(
        const XbFailure(XbUnconfirmed('sendEmailVerifyCode', '请检查邮箱')),
      );
      await t.pump(Duration.zero);
      first.complete(rejected);
      await t.pump(Duration.zero);
      expect(find.text('请检查邮箱'), findsOneWidget);
      expect(find.text('60s'), findsOneWidget);
      verify(() => service.sendEmailVerifyCode('alice@gmail.com')).called(2);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$label 身份变化后忽略旧发码拒绝', (t) async {
      await pump(t, register ? const RegisterSheet() : const ForgotPwdSheet());
      final reply = await sendCode(t);
      container.read(authStateProvider.notifier).markAuthenticated();
      reply.complete(rejected);
      await t.pump(Duration.zero);
      expect(find.text('原邮箱被拒绝'), findsNothing);
      expect(find.text('60s'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    });

    for (final (error, message, retry) in const [
      (XbServer(400, '发送被拒绝'), '发送被拒绝', true),
      (XbRateLimit(sdk.RateLimitKind.generic, null, ''), '请求过于频繁，请稍后重试', false),
      (
        XbBusiness(XbBusinessKind.emailVerifyCodeRateLimit, '', null),
        '请稍后再试',
        false,
      ),
      (XbUnconfirmed('sendEmailVerifyCode', '请检查邮箱'), '请检查邮箱', false),
    ]) {
      testWidgets('$label 本地校验失败后仍处理在途发码：$message', (t) async {
        await pump(t, register ? const RegisterSheet() : const ForgotPwdSheet());
        final reply = await sendCode(t);
        await t.tap(submit);
        await t.pump();
        expect(find.textContaining('请完整填写'), findsOneWidget);
        reply.complete(XbFailure(error));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.text(message), findsOneWidget);
        expect(find.textContaining('请完整填写'), findsNothing);
        if (retry) {
          expect(t.widget<OutlinedButton>(send).onPressed, isNotNull);
        } else {
          final cooling = find.widgetWithText(OutlinedButton, '59s');
          expect(t.widget<OutlinedButton>(cooling).onPressed, isNull);
        }
        verify(() => service.sendEmailVerifyCode('alice@gmail.com')).called(1);
        await t.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('$label 真正提交后，迟到的发码拒绝不覆盖提交结果', (t) async {
      const failure = XbFailure<bool>(
        XbBusiness(XbBusinessKind.generic, '验证码不正确', null),
      );
      if (register) {
        when(
          () => service.register('alice@gmail.com', 'password', emailCode: '123456'),
        ).thenAnswer((_) async => failure);
      } else {
        when(
          () => service.forgotPassword('alice@gmail.com', '123456', 'password'),
        ).thenAnswer((_) async => failure);
      }
      await pump(t, register ? const RegisterSheet() : const ForgotPwdSheet());
      final reply = await sendCode(t);
      await t.enterText(find.byType(TextField).at(1), '123456');
      await t.enterText(find.byType(TextField).last, 'password');
      await t.tap(submit);
      await t.pumpAndSettle();
      expect(find.text('验证码不正确'), findsOneWidget);
      reply.complete(const XbFailure(XbServer(400, '发送被拒绝')));
      await t.pump();
      expect(find.text('验证码不正确'), findsOneWidget);
      expect(find.text('发送被拒绝'), findsNothing);
      expect(send, findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$label 弹层退出动画期间忽略迟到的发码拒绝', (t) async {
      await pump(t, const SizedBox.shrink());
      final open = register ? showRegisterSheet : showForgotPwdSheet;
      unawaited(open(t.element(find.byType(Scaffold))));
      await t.pumpAndSettle();
      final reply = await sendCode(t);
      await t.binding.handlePopRoute();
      await t.pump();
      reply.complete(const XbFailure(XbServer(400, '发送被拒绝')));
      await t.pump();
      expect(find.text('60s', skipOffstage: false), findsOneWidget);
      expect(find.text('发送被拒绝', skipOffstage: false), findsNothing);
      await t.pumpAndSettle();
      expect(find.byType(TextField, skipOffstage: false), findsNothing);
    });
  }

  group('RegisterSheet 提交', () {
    testWidgets('不完整 → banner，不调 register', (t) async {
      await pump(t, const RegisterSheet());
      await t.tap(find.widgetWithText(FilledButton, '注册'));
      await t.pumpAndSettle();
      expect(find.textContaining('请输入有效邮箱'), findsOneWidget);
      verifyNever(() => service.register(any(), any(),
          emailCode: any(named: 'emailCode'), inviteCode: any(named: 'inviteCode')));
    });

    testWidgets('成功注册 → 二步登录 → markAuthenticated（后缀拼接 @gmail.com）', (t) async {
      final reply = Completer<XbResult<bool>>();
      when(() => service.register(any(), any(),
              emailCode: any(named: 'emailCode'),
              inviteCode: any(named: 'inviteCode')))
          .thenAnswer((_) => reply.future);
      when(() => service.login(any(), any()))
          .thenAnswer((_) async => XbResult.success('token'));
      await pump(t, const RegisterSheet());
      // 字段：邮箱前缀 / 验证码 / 密码（顺序）。
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), 'alice'); // 邮箱前缀
      await t.enterText(fields.at(1), '123456'); // 验证码
      await t.enterText(fields.at(2), 'pw123456'); // 密码
      await t.tap(find.widgetWithText(FilledButton, '注册'));
      await expectBusy(t, '正在注册…');
      reply.complete(XbResult.success(true));
      await t.pumpAndSettle();
      // 拼接白名单后缀 → alice@gmail.com 注册。
      verify(() => service.register('alice@gmail.com', 'pw123456',
          emailCode: '123456', inviteCode: null)).called(1);
      expect(container.read(authStateProvider), AuthState.authenticated);
    });

    testWidgets('获取验证码 → 调 sendEmailVerifyCode + 冷却倒计时', (t) async {
      when(() => service.sendEmailVerifyCode(any()))
          .thenAnswer((_) async => XbResult.success(true));
      await pump(t, const RegisterSheet());
      await t.enterText(find.byType(TextField).first, 'alice');
      await t.tap(find.widgetWithText(OutlinedButton, '获取验证码'));
      await t.pump();
      verify(() => service.sendEmailVerifyCode('alice@gmail.com')).called(1);
      // 冷却后按钮显示秒数（60s）。
      await t.pump(const Duration(seconds: 1));
      expect(find.textContaining('s'), findsWidgets);
    });
  });

  group('ForgotPwdSheet 提交', () {
    testWidgets('成功重置 → pop + snackbar', (t) async {
      final reply = Completer<XbResult<bool>>();
      when(() => service.forgotPassword(any(), any(), any()))
          .thenAnswer((_) => reply.future);
      await pump(t, const ForgotPwdSheet());
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), 'alice');
      await t.enterText(fields.at(1), '123456');
      await t.enterText(fields.at(2), 'newpw123');
      await t.tap(find.widgetWithText(FilledButton, '重置密码'));
      await expectBusy(t, '正在重置密码…');
      reply.complete(XbResult.success(true));
      await t.pumpAndSettle();
      verify(() => service.forgotPassword('alice@gmail.com', '123456', 'newpw123'))
          .called(1);
    });

    testWidgets('不完整 → banner，不调 forgotPassword', (t) async {
      await pump(t, const ForgotPwdSheet());
      await t.tap(find.widgetWithText(FilledButton, '重置密码'));
      await t.pumpAndSettle();
      expect(find.textContaining('请输入有效邮箱'), findsOneWidget);
      verifyNever(() => service.forgotPassword(any(), any(), any()));
    });
  });
}
