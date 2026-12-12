import 'package:fl_clash/common/system.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'xboard_config.dart';

bool get xbDesktopShortcutsDisabled =>
    XboardConfig.current.formA && system.isDesktop;

/// Let the focused control finish editing first. Override only the default
/// application-level Escape shortcut above the Navigator.
class XbDesktopKeyboard extends StatelessWidget {
  const XbDesktopKeyboard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.escape):
          DoNothingIntent(),
    },
    child: child,
  );
}
