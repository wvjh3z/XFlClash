import 'package:fl_clash/xboard/config/desktop_shortcuts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('focused editor can consume Escape before the app fallback', (
    t,
  ) async {
    var cancelled = false;
    await t.pumpWidget(
      MaterialApp(
        builder: (_, child) => XbDesktopKeyboard(child: child!),
        home: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              cancelled = true;
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: const SizedBox(),
        ),
      ),
    );
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(cancelled, isTrue);
  });
  testWidgets(
    'Escape leaves the dialog open; selection and clipboard editing still work',
    (t) async {
      final controller = TextEditingController(text: 'abc');
      addTearDown(controller.dispose);
      String? clipboard;
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData')
          clipboard = call.arguments['text'] as String?;
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await t.pumpWidget(
        MaterialApp(
          builder: (_, child) => XbDesktopKeyboard(child: child!),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) =>
                      AlertDialog(content: TextField(controller: controller)),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byType(TextField));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      Future<void> chord(LogicalKeyboardKey key, {bool shift = false}) async {
        final modifier =
            Theme.of(t.element(find.byType(TextField))).platform ==
                TargetPlatform.macOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await t.sendKeyDownEvent(modifier);
        if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await t.sendKeyEvent(key);
        if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await t.sendKeyUpEvent(modifier);
        await t.pump();
      }

      await chord(LogicalKeyboardKey.keyA);
      await chord(LogicalKeyboardKey.keyC);
      expect(clipboard, 'abc');
      await t.pump(const Duration(milliseconds: 600));
      await chord(LogicalKeyboardKey.keyX);
      expect(controller.text, isEmpty);
      await t.pump(const Duration(milliseconds: 600));
      await chord(LogicalKeyboardKey.keyZ);
      expect(controller.text, 'abc');
      await chord(LogicalKeyboardKey.keyZ, shift: true);
      expect(controller.text, isEmpty);
      await chord(LogicalKeyboardKey.keyV);
      expect(controller.text, 'abc');
      await chord(LogicalKeyboardKey.keyW);
      expect(find.byType(AlertDialog), findsOneWidget);
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );
}
