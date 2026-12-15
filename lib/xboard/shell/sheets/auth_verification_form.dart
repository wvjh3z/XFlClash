import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/xb_domain_error.dart';
import '../../models/xb_result.dart';
import '../../providers/email_suffixes_provider.dart';
import '../../providers/xboard_connectivity_provider.dart';
import '../../providers/xboard_providers.dart';
import '../../util/email_address.dart';
import '../../util/error_text.dart';
import '../../widgets/xb_cooldown_guard.dart';
import '../../widgets/xb_submit_guard.dart';
import 'auth_network_hint.dart';
import 'sheet_scaffold.dart';

/// Registration and password recovery share one mail request per sheet.
mixin AuthVerificationForm<T extends ConsumerStatefulWidget>
    on ConsumerState<T>, XbSubmitGuard<T>, XbCooldownGuard<T> {
  final _prefix = TextEditingController();
  String? _suffix;
  List<String>? _lockedSuffixes;
  PopupRoute<dynamic>? _suffixMenu;
  int _mailRequest = 0;
  String? _mailRecipient;
  String? _registeredPrefix;
  String? _banner;
  bool _offerProbe = false;

  String? get formBanner => _banner;
  bool get showNetworkHint => _offerProbe && !submitting && _banner != null;
  Widget get networkHint => AuthNetworkHint(
    suffixMenu: () => _suffixMenu,
    currentEmail: () => currentEmail,
  );

  @override
  void initState() {
    super.initState();
    _prefix.addListener(_clearStaleMailFeedback);
  }

  @override
  void dispose() {
    _prefix.dispose();
    super.dispose();
  }

  Widget emailAccountField(List<String> suffixes) {
    ref.listen(emailSuffixesProvider, (_, _) => _clearStaleMailFeedback());
    return XbEmailAccountField(
      prefixController: _prefix,
      suffixes: _lockedSuffixes ?? suffixes,
      selectedSuffix: _suffix,
      enabled: _lockedSuffixes == null,
      onSuffixMenuOpened: _trackSuffixMenu,
      onSuffixChanged: (value) {
        if (_lockedSuffixes != null) return;
        setState(() => _suffix = value);
        _clearStaleMailFeedback();
      },
    );
  }

  void _clearStaleMailFeedback() {
    if (_mailRecipient == null || _mailRecipient == currentEmail) return;
    // Failed login rebuilds the service. Losing the whitelist does not undo
    // registration, but a user edit or a different effective address does.
    if (_registeredPrefix == _prefix.text && xbEmailSuffixes(_suffixes).isEmpty) {
      return;
    }
    showFormMessage(null);
  }

  Future<void> _trackSuffixMenu() async {
    // DropdownButtonFormField calls onTap synchronously after pushing the menu
    // and registering onChanged. Inspect just that top route; never pop it.
    final form = ModalRoute.of(context);
    Navigator.of(context).popUntil((route) {
      if (route is PopupRoute && route != form) _suffixMenu = route;
      return true;
    });
    final menu = _suffixMenu;
    if (menu == null) return;
    await menu.popped;
    if (identical(_suffixMenu, menu)) _suffixMenu = null;
  }

  // The dropdown applies a selection before our popped listener resumes.
  // A different covering route must still fail the caller's current check.
  Future<void> waitForSuffixMenu() async {
    final menu = _suffixMenu;
    if (menu != null && menu.isCurrent) await menu.popped;
  }

  // The whitelist may have arrived or replaced the selected suffix in flight.
  List<String> get _suffixes =>
      _lockedSuffixes ??
      ref.read(emailSuffixesProvider).asData?.value ??
      const <String>[];
  String? get currentEmail => xbComposeEmail(_prefix.text, _suffixes, _suffix);

  // Session establishment reloads the whitelist. Pin the choices displayed
  // and used for comparison until the login and credential save both finish.
  Future<void> withLockedEmail(Future<void> Function() login) async {
    setState(() => _lockedSuffixes = _suffixes);
    try {
      await login();
    } finally {
      if (mounted) {
        setState(() => _lockedSuffixes = null);
        _clearStaleMailFeedback();
      }
    }
  }

  void showFormMessage(
    String? message, {
    bool offerProbe = false,
    String? mailRecipient,
    bool registrationConfirmed = false,
  }) {
    setState(() {
      _banner = message;
      _offerProbe = offerProbe;
      _mailRecipient = mailRecipient;
      _registeredPrefix = registrationConfirmed ? _prefix.text : null;
    });
  }

  void showFormError(
    XbDomainError error,
    String fallback, {
    String? mailRecipient,
  }) {
    showFormMessage(
      resolveErrorText(error, fallback: fallback),
      mailRecipient: mailRecipient,
      offerProbe:
          error is XbNetwork || error is XbServer || error is XbUnconfirmed,
    );
  }

  String? validatedEmail() {
    if (submitting || !ref.read(bootstrapReadyProvider)) return null;
    if (ref.read(interfaceUnavailableProvider)) {
      showFormMessage('未检测到网络连接，本次请求尚未发送。', offerProbe: true);
      return null;
    }
    final email = currentEmail;
    if (email == null) showFormMessage(xbEmailValidationMessage(_suffixes));
    return email;
  }

  /// Local validation alone does not supersede an in-flight mail request.
  void beginFormSubmission() {
    _mailRequest++;
    showFormMessage(null);
  }

  Future<void> sendCode() async {
    if (cooling) return;
    final email = validatedEmail();
    if (email == null) return;
    final current = authFormCurrent(context, ref);
    if (!current()) return;
    final request = ++_mailRequest;
    showFormMessage(null);
    startCooldown();
    final error = await _send(email);
    if (error == null || !mounted || request != _mailRequest) return;
    await waitForSuffixMenu();
    if (!mounted || request != _mailRequest || !current()) return;

    // The request owns the cooldown; only its recipient owns the feedback.
    if (error is! XbUnconfirmed &&
        error is! XbRateLimit &&
        !(error is XbBusiness &&
            error.kind == XbBusinessKind.emailVerifyCodeRateLimit)) {
      resetCooldown();
    }
    if (email == currentEmail) {
      showFormError(error, '发送失败，请重试', mailRecipient: email);
    }
  }

  Future<XbDomainError?> _send(String email) async {
    const unconfirmed = XbUnconfirmed(
      'sendEmailVerifyCode',
      '验证码发送结果尚未确认，请先检查邮箱。如问题持续，请向客服反馈此问题。',
    );
    final service = ref.read(xboardServiceProvider);
    try {
      return switch (await service.sendEmailVerifyCode(email)) {
        XbSuccess(data: true) => null,
        XbFailure(:final error) => error,
        _ => unconfirmed,
      };
    } catch (_) {
      // An adapter that throws instead of returning XbResult cannot prove rejection.
      return unconfirmed;
    }
  }
}
