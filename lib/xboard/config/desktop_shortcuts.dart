import 'package:fl_clash/pages/editor.dart' show EditorShortcutsDisabled;
import 'package:fl_clash/ui/scaffold/scaffold.dart'
    show ScaffoldFindShortcutScope;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Disable page find, editor commands and the app's Escape fallback above the
/// Navigator, leaving focused controls free to handle editing shortcuts.
class XbDesktopKeyboard extends StatelessWidget {
  const XbDesktopKeyboard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.escape): DoNothingIntent(),
    },
    child: ScaffoldFindShortcutScope(
      enabled: false,
      child: EditorShortcutsDisabled(child: child),
    ),
  );
}
