import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../../config/xboard_config.dart';
import '../../../widgets/xb_theme.dart';
import '../../../widgets/xb_ui_kit.dart' show XbGradientAction;

/// Both home layouts open the same informational dialog; it never sets a mode.
Future<void> showModeInfoDialog(BuildContext context) => xbShowDialog<void>(
  context: context,
  brandColor: Color(XboardConfig.current.brandColor),
  builder: (context) {
    final tokens = XbTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      backgroundColor: dark ? tokens.card : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(XbTokens.rLg),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                '代理模式说明',
                style: TextStyle(
                  color: tokens.on,
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '两种模式的区别，是哪些访问会经过代理。',
              style: TextStyle(color: tokens.onv, fontSize: 14, height: 1.5),
            ),
            const SizedBox(height: 19),
            const _ModeExplanation(smart: true),
            Divider(height: 35, thickness: 1, color: tokens.hair),
            const _ModeExplanation(smart: false),
            const SizedBox(height: 22),
            XbGradientAction(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      ),
    );
  },
);

class _ModeExplanation extends StatelessWidget {
  const _ModeExplanation({required this.smart});
  final bool smart;

  @override
  Widget build(BuildContext context) {
    final tokens = XbTokens.of(context);
    final ink = smart ? const Color(0xff286759) : const Color(0xff496587);
    final tint = smart ? const Color(0xffeaf4ef) : const Color(0xffedf2f8);
    final paths = smart
        ? '<circle cx="5" cy="15" r="2"/><path d="M7 15h4c5 0 4-7 9-7h4m-3-3 3 3-3 3M11 15c5 0 4 7 9 7h4m-3-3 3 3-3 3"/>'
        : '<path d="M4 8h5c4 0 4 7 9 7h8m-4-4 4 4-4 4M4 22h5c4 0 4-7 9-7M4 15h5"/>';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 39,
          height: 39,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tint,
            borderRadius: BorderRadius.circular(XbTokens.rSm),
          ),
          child: SvgPicture.string(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 30 30" fill="none" stroke="black" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">$paths</svg>',
            width: 28,
            height: 28,
            excludeFromSemantics: true,
            colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 7,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    smart ? '智能模式' : '全局模式',
                    style: TextStyle(
                      color: tokens.on,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (smart)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: tint,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '日常推荐',
                        style: TextStyle(
                          color: ink,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                smart
                    ? '按规则自动分流：国内网站和 App 通常直连，需要代理的访问才走节点。'
                    : '客户端接管的流量全部走代理节点。访问国内网站和 App 也会绕路，速度变得很慢。',
                style: TextStyle(color: tokens.onv, fontSize: 14, height: 1.65),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
