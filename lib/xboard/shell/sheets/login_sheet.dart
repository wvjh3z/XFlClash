/// 形态 A 登录底部 sheet（spec `xboard-form-a-ui-revamp` / W5.1 / R5.1·R5.2·R5.3·R5.10）。
///
/// **渐进登录（R5.3）**：底部 sheet（不全屏拦截），游客可先浏览各页面再按需登录。
/// **gate（R5.2）**：`bootstrapReadyProvider` 未就绪时按钮禁用 +「准备中」（避免未就绪调反腐层抛 StateError）。
/// **复用形态 B（R5.10，◇）**：认证调 `xboardServiceProvider.login` + `authStateProvider` 编排
/// + token 存储，全链路零重写（自有代码不经 adapter）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:fl_clash/xboard/widgets/xb_text_input.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import '../../providers/network_recovery_provider.dart';
import '../../providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/util/error_text.dart';
import 'package:fl_clash/xboard/widgets/xb_submit_guard.dart';

import 'auth_network_hint.dart';
import 'forgot_pwd_sheet.dart';
import 'register_sheet.dart';
import '../../widgets/xb_ui_kit.dart' show XbGradientAction;
import 'sheet_scaffold.dart';

/// 弹出登录 sheet。
Future<void> showLoginSheet(BuildContext context) {
  return showXbAuthSheet(context, (_) => const LoginSheet());
}

/// 登录 sheet。
class LoginSheet extends ConsumerStatefulWidget {
  const LoginSheet({super.key});

  @override
  ConsumerState<LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends ConsumerState<LoginSheet>
    with XbSubmitGuard<LoginSheet> {
  final _emailCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  bool _obscure = true;
  String? _banner;
  bool _canRecheck = false;
  AuthProbeState _probe = AuthProbeState.error;
  bool get _checking => _probe == AuthProbeState.checking;
  int _checkGeneration = 0;
  Completer<void>? _checkCancelled;

  @override
  void initState() {
    super.initState();
    _emailCtrl.addListener(_invalidateCheck);
    _pwCtrl.addListener(_invalidateCheck);
  }

  void _invalidateCheck() {
    _checkGeneration++;
    _checkCancelled?.complete();
    _checkCancelled = null;
    if (mounted && _canRecheck) {
      setState(() {
        _probe = AuthProbeState.error;
        _banner = '账号或连接状态已变化，请重新检测线路。';
      });
    }
  }

  Future<void> _recheck() async {
    if (_checking ||
        submitting ||
        !_canRecheck ||
        !ref.read(bootstrapReadyProvider) ||
        ref.read(authStateProvider) == AuthState.authenticated) {
      return;
    }
    // A popped route stays mounted during its reverse animation. Reject it
    // synchronously, including navigation to registration/password recovery.
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent || !route.isActive) return;
    final race = ref.read(injectedRaceControllerProvider);
    final service = ref.read(xboardServiceProvider);
    final auth = ref.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final generation = ++_checkGeneration;
    bool current() =>
        mounted &&
        route.isCurrent &&
        route.isActive &&
        generation == _checkGeneration &&
        auth.sessionRevision == revision &&
        identical(ref.read(authStateProvider.notifier), auth) &&
        ref.read(bootstrapReadyProvider) &&
        ref.read(authStateProvider) != AuthState.authenticated &&
        identical(ref.read(xboardServiceProvider), service) &&
        identical(ref.read(injectedRaceControllerProvider), race);
    setState(() {
      _probe = AuthProbeState.checking;
      _banner = null;
    });
    bool? found;
    final cancelled = _checkCancelled = Completer<void>();
    try {
      found = race == null ? false : await race.recheckApi(
        current: current,
        cancelled: cancelled.future,
      );
    } catch (_) {
      found = false;
    } finally {
      if (identical(cancelled, _checkCancelled)) _checkCancelled = null;
    }
    if (!mounted || generation != _checkGeneration) return;
    if (!current()) {
      _invalidateCheck();
      return;
    }
    setState(() {
      _probe = switch (found) {
        true => AuthProbeState.ready,
        false => AuthProbeState.failed,
        null => AuthProbeState.error,
      };
      _banner = found == null ? '连接状态已变化，请重新检测线路。' : null;
    });
  }

  @override
  void dispose() {
    _checkGeneration++;
    _checkCancelled?.complete();
    _emailCtrl.removeListener(_invalidateCheck);
    _pwCtrl.removeListener(_invalidateCheck);
    _emailCtrl.dispose();
    _pwCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_checking || submitting || !ref.read(bootstrapReadyProvider)) return;
    _checkGeneration++;
    _probe = AuthProbeState.error;
    if (ref.read(interfaceUnavailableProvider)) {
      setState(() {
        _canRecheck = true;
        _banner = '未检测到网络连接，请连接网络后重新登录。';
      });
      return;
    }
    _canRecheck = false;
    final email = _emailCtrl.text.trim();
    final pw = _pwCtrl.text;
    if (email.isEmpty || pw.isEmpty) {
      setState(() => _banner = '请输入邮箱和密码');
      return;
    }
    setState(() => _banner = null);
    final route = ModalRoute.of(context);
    await runSubmit(() async {
      final auth = ref.read(authStateProvider.notifier);
      final attempt = auth.startAuthenticating();
      await auth.waitForSessionCleanup();
      if (!mounted || route?.isCurrent != true || route?.isActive != true) {
        auth.failAuthentication(attempt);
        return;
      }
      if (!auth.isAuthenticationCurrent(attempt)) return;
      final service = ref.read(xboardServiceProvider);
      final scoped = service is XboardAuthenticationRequestControl
          ? service as XboardAuthenticationRequestControl
          : null;
      final request = scoped != null
          ? scoped.loginForRequest(
              email,
              pw,
              isActive: () => auth.isAuthenticationCurrent(attempt),
              establish: (token) =>
                  auth.completeAuthentication(token: token, attempt: attempt),
            )
          : service.login(email, pw);
      final result = await request.timeout(
        const Duration(seconds: 15),
        onTimeout: () =>
            const XbFailure<String>(XbNetwork(XbNetworkKind.timeout, '登录请求超时')),
      );
      // The service may already have saved a new SDK revision. Complete the
      // owned attempt even if this sheet was closed while login was in flight.
      switch (result) {
        case XbSuccess(:final data):
          final established = scoped != null
              ? true
              : await auth.completeAuthentication(
                  token: data,
                  attempt: attempt,
                );
          if (established) {
            if (mounted &&
                route?.isCurrent == true &&
                route?.isActive == true) {
              route?.navigator?.pop();
            }
          } else {
            if (auth.isAuthenticationCurrent(attempt)) {
              auth.failAuthentication(attempt);
              if (mounted && route?.isCurrent == true) {
                setState(() => _banner = '登录信息保存失败或已过期，请重试');
              }
            }
          }
        case XbFailure(:final error):
          if (!auth.isAuthenticationCurrent(attempt)) return;
          auth.failAuthentication(attempt);
          if (!mounted || route?.isCurrent != true) return;
          setState(() {
            _canRecheck =
                error is XbNetwork || error is XbServer || error is XbSecurity;
            _banner = _canRecheck
                ? null
                : resolveErrorText(error, fallback: '登录失败，请重试');
          });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // R5.2 gate：bootstrap 未就绪 → 登录禁用。
    final ready = ref.watch(bootstrapReadyProvider);
    ref.listen(networkRecoveryProvider, (_, _) {
      if (_canRecheck &&
          !_checking &&
          !submitting &&
          ModalRoute.isCurrentOf(context) != false) {
        setState(() {
          _probe = AuthProbeState.ready;
          _banner = '网络已恢复，请重新登录。';
        });
      }
    });
    ref.listen(authStateProvider, (_, _) => _invalidateCheck());
    ref.listen(authStateProvider.notifier, (_, _) => _invalidateCheck());
    ref.listen(xboardServiceProvider, (_, _) => _invalidateCheck());
    ref.listen(injectedRaceControllerProvider, (_, _) => _invalidateCheck());
    ref.listen(bootstrapReadyProvider, (_, _) => _invalidateCheck());

    return XbSheetScaffold(
      title: '登录 ${XboardConfig.current.appName}',
      subtitle: '登录后同步你的专属节点',
      banner: _canRecheck ? null : _banner,
      footer: XbAuthLinks(
        prompt: '还没有账号？',
        links: [
          (
            '立即注册',
            submitting
                ? null
                : () => switchXbAuthSheet(context, showRegisterSheet),
          ),
          (
            '忘记密码？',
            submitting
                ? null
                : () => switchXbAuthSheet(context, showForgotPwdSheet),
          ),
        ],
      ),
      children: [
        if (ref.watch(interfaceUnavailableProvider) && !_canRecheck)
          const Text('未检测到网络连接，请检查网络设置。'),
        if (_canRecheck)
          AuthProbeFeedback(
            state: _probe,
            login: true,
            detail: _banner,
            onCheck: (!ready || submitting) ? null : _recheck,
          ),
        xbTextInput(
          controller: _emailCtrl,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(labelText: '邮箱地址'),
        ),
        const SizedBox(height: 12),
        xbTextInput(
          controller: _pwCtrl,
          obscureText: _obscure,
          autofillHints: const [AutofillHints.password],
          decoration: InputDecoration(
            labelText: '密码',
            suffixIcon: IconButton(
              icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: XbGradientAction(
            height: 50,
            onPressed: (!ready || submitting || _checking) ? null : _submit,
            busyLabel: submitting ? '正在登录…' : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(ready ? '登录' : '准备中…'),
                if (_probe == AuthProbeState.ready) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.arrow_forward, size: 18),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
