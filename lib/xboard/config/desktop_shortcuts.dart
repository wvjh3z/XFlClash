import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/ui/scaffold/scaffold.dart'
    show ScaffoldFindShortcutScope;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'xboard_config.dart';

bool get xbDesktopShortcutsDisabled =>
    XboardConfig.current.formA && system.isDesktop;

/// Disable page find and override the app's Escape fallback above the
/// Navigator, leaving focused controls free to handle editing shortcuts.
class XbDesktopKeyboard extends StatelessWidget {
  const XbDesktopKeyboard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.escape): DoNothingIntent(),
    },
    child: ScaffoldFindShortcutScope(enabled: false, child: child),
  );
}
