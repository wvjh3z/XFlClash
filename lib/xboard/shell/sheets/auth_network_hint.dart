import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_state_provider.dart';
import '../../providers/xboard_providers.dart';
import '../../widgets/xb_components.dart' show XbSpinner;
import '../../widgets/xb_theme.dart';

/// Scope mail, password recovery and configuration probes to their form.
bool Function() authFormCurrent(
  BuildContext context,
  WidgetRef ref, {
  PopupRoute<dynamic>? Function()? suffixMenu,
}) {
  final route = ModalRoute.of(context);
  final auth = ref.read(authStateProvider.notifier);
  final revision = auth.sessionRevision;
  final service = ref.read(xboardServiceProvider);
  return () =>
      context.mounted &&
      route?.isActive == true &&
      (route?.isCurrent == true || suffixMenu?.call()?.isCurrent == true) &&
      identical(ref.read(authStateProvider.notifier), auth) &&
      auth.sessionRevision == revision &&
      identical(ref.read(xboardServiceProvider), service);
}

enum AuthProbeState { error, checking, ready, failed }

class AuthProbeFeedback extends StatelessWidget {
  const AuthProbeFeedback({
    super.key,
    required this.state,
    required this.onCheck,
    this.login = false,
    this.detail,
  });
  final AuthProbeState state;
  final VoidCallback? onCheck;
  final bool login;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final (title, message, icon, color) = switch (state) {
      AuthProbeState.error => (
        login ? '暂时连不上登录服务' : '检测服务线路',
        login ? '检查网络，或重新检测登录线路。' : '仅检测连接，不会重复提交。',
        Icons.cloud_off,
        scheme.error,
      ),
      AuthProbeState.checking => (
        login ? '正在检测登录线路' : '正在检测服务线路',
        '检测期间无需重新填写账号。',
        Icons.sync,
        scheme.primary,
      ),
      AuthProbeState.ready => (
        '已找到可用线路',
        login ? '请点击下方「登录」继续。' : '请先核对上次操作结果。',
        Icons.check_circle,
        t.onOk,
      ),
      AuthProbeState.failed => (
        '暂未找到可用线路',
        '请稍后重试，或联系在线客服。',
        Icons.wifi_off,
        scheme.error,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border.symmetric(horizontal: BorderSide(color: t.line)),
        ),
        child: Row(
          children: [
            if (state == AuthProbeState.checking)
              XbSpinner(size: 18, color: color)
            else
              Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(color: t.on, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    detail ?? message,
                    style: TextStyle(color: t.onv, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (state != AuthProbeState.checking)
              TextButton(
                onPressed: onCheck,
                child: Text(state == AuthProbeState.failed ? '再试一次' : '重新检测'),
              ),
          ],
        ),
      ),
    );
  }
}

/// This action probes guest config only; it never repeats the form submission.
class AuthNetworkHint extends ConsumerStatefulWidget {
  const AuthNetworkHint({super.key, this.suffixMenu, this.currentEmail});
  final PopupRoute<dynamic>? Function()? suffixMenu;
  final String? Function()? currentEmail;

  @override
  ConsumerState<AuthNetworkHint> createState() => _AuthNetworkHintState();
}

class _AuthNetworkHintState extends ConsumerState<AuthNetworkHint> {
  AuthProbeState _state = AuthProbeState.error;
  int _generation = 0;
  Completer<void>? _checkCancelled;

  void _invalidate() {
    _generation++;
    _checkCancelled?.complete();
    _checkCancelled = null;
    setState(() => _state = AuthProbeState.error);
  }

  @override
  void dispose() {
    _checkCancelled?.complete();
    super.dispose();
  }

  Future<void> _check() async {
    if (_state == AuthProbeState.checking || !ref.read(bootstrapReadyProvider)) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return;
    final race = ref.read(injectedRaceControllerProvider);
    final network = race?.networkGeneration;
    final email = widget.currentEmail?.call();
    final formCurrent = authFormCurrent(
      context,
      ref,
      suffixMenu: widget.suffixMenu,
    );
    final generation = ++_generation;
    bool current() =>
        mounted &&
        generation == _generation &&
        formCurrent() &&
        widget.currentEmail?.call() == email &&
        ref.read(bootstrapReadyProvider) &&
        identical(ref.read(injectedRaceControllerProvider), race) &&
        race?.networkGeneration == network;
    if (!current()) return;
    setState(() => _state = AuthProbeState.checking);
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
    if (!mounted || generation != _generation) return;
    // The controller validates the winner synchronously under our own menu.
    // Publish feedback only after the selection has reached the original form.
    final menu = widget.suffixMenu?.call();
    if (menu != null && menu.isCurrent) {
      await menu.popped;
      if (!mounted || generation != _generation) return;
    }
    setState(
      () => _state = route?.isCurrent != true || !current() || found == null
          ? AuthProbeState.error
          : found == true
          ? AuthProbeState.ready
          : AuthProbeState.failed,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authStateProvider, (_, _) => _invalidate());
    ref.listen(xboardServiceProvider, (_, _) => _invalidate());
    ref.listen(injectedRaceControllerProvider, (_, _) => _invalidate());
    ref.listen(bootstrapReadyProvider, (_, _) => _invalidate());
    return AuthProbeFeedback(
      state: _state,
      onCheck: ref.watch(bootstrapReadyProvider) ? _check : null,
    );
  }
}
