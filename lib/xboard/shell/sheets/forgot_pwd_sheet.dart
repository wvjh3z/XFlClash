/// 形态 A 忘记密码底部 sheet（spec `xboard-form-a-ui-revamp` / W5.3 / R5.9）。
///
/// 字段：邮箱账号(同款前缀 + 后缀下拉，复用 R5.6 白名单约束) → 验证码 → 新密码。
/// 认证 ◇ 复用形态 B 反腐层 `forgotPassword`（R5.10）。
library;

import 'package:material_ui/material_ui.dart';
import 'package:fl_clash/xboard/widgets/xb_text_input.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/models/xb_result.dart';
import 'auth_network_hint.dart';
import 'auth_verification_form.dart';
import 'package:fl_clash/xboard/providers/email_suffixes_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/widgets/xb_cooldown_guard.dart';
import 'package:fl_clash/xboard/widgets/xb_submit_guard.dart';

import '../../widgets/xb_ui_kit.dart' show XbGradientAction;
import 'login_sheet.dart' show showLoginSheet;
import 'sheet_scaffold.dart';

/// 弹出忘记密码 sheet。
Future<void> showForgotPwdSheet(BuildContext context) {
  return showXbAuthSheet(context, (_) => const ForgotPwdSheet());
}

/// 忘记密码 sheet。
class ForgotPwdSheet extends ConsumerStatefulWidget {
  const ForgotPwdSheet({super.key});

  @override
  ConsumerState<ForgotPwdSheet> createState() => _ForgotPwdSheetState();
}

class _ForgotPwdSheetState extends ConsumerState<ForgotPwdSheet>
    with
        XbSubmitGuard<ForgotPwdSheet>,
        XbCooldownGuard<ForgotPwdSheet>,
        AuthVerificationForm<ForgotPwdSheet> {
  final _codeCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _codeCtrl.dispose();
    _pwCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = validatedEmail();
    if (email == null) return;
    final code = _codeCtrl.text.trim();
    final pw = _pwCtrl.text;
    if (code.isEmpty || pw.isEmpty) {
      showFormMessage('请完整填写邮箱、验证码和新密码');
      return;
    }
    if (pw.length < 8) {
      showFormMessage('密码至少需要 8 位');
      return;
    }
    beginFormSubmission();
    final current = authFormCurrent(context, ref);
    await runSubmit(() async {
      final result = await ref
          .read(xboardServiceProvider)
          .forgotPassword(email, code, pw);
      await waitForSuffixMenu();
      if (!mounted || !current() || email != currentEmail) return;
      switch (result) {
        case XbSuccess(data: true):
          // 先抓根 messenger 引用再 pop（pop 后本 sheet context 失效，直接用会丢 toast）。
          final messenger = ScaffoldMessenger.of(context);
          Navigator.of(context).pop();
          messenger.showSnackBar(
            const SnackBar(content: Text('密码已重置，请用新密码登录')),
          );
        case XbSuccess():
          showFormMessage('操作结果尚未确认，请先核对结果。如问题持续，请向客服反馈此问题。');
        case XbFailure(:final error):
          showFormError(error, '重置失败，请重试');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ready = ref.watch(bootstrapReadyProvider);
    final suffixState = ref.watch(emailSuffixesProvider);
    final suffixes = suffixState.asData?.value ?? const <String>[];

    return XbSheetScaffold(
      title: '重置密码',
      subtitle: '通过注册邮箱验证身份并设置新密码',
      banner: formBanner,
      footer: XbAuthLinks(
        prompt: '想起来了？',
        links: [
          (
            '返回登录',
            submitting
                ? null
                : () => switchXbAuthSheet(context, showLoginSheet),
          ),
        ],
      ),
      children: [
        if (showNetworkHint) networkHint,
        emailAccountField(suffixes),
        if (suffixState.hasError || ref.watch(suffixLookupFailedProvider))
          const XbEmailSuffixHint('邮箱后缀暂未加载，请输入完整邮箱；网络恢复后会重新获取。'),
        if (suffixes.isNotEmpty) const XbEmailSuffixHint('请选择注册时使用的邮箱后缀'),
        const SizedBox(height: 12),
        XbVerifyCodeField(
          controller: _codeCtrl,
          cooldownSeconds: cooldownSeconds,
          onSend: ready && !submitting ? sendCode : null,
        ),
        const SizedBox(height: 12),
        xbTextInput(
          controller: _pwCtrl,
          obscureText: _obscure,
          decoration: InputDecoration(
            labelText: '设置新密码',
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
            onPressed: (!ready || submitting) ? null : _submit,
            busyLabel: submitting ? '正在重置密码…' : null,
            child: Text(ready ? '重置密码' : '准备中…'),
          ),
        ),
      ],
    );
  }
}
