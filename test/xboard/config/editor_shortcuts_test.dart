import 'package:code_forge/code_forge.dart';
import 'package:fl_clash/pages/editor.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/xboard/config/desktop_shortcuts.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/glyph_finders.dart';
import '../../helpers/test_app.dart';
import '../../plugins/code_forge/support.dart'
    show initEditorNative, mockClipboard, sendDeltas, settle, textDelta;

Future<CodeForge> _open(
  WidgetTester tester,
  List<String> saves,
  Widget Function(Widget) wrap,
) async {
  const size = Size(1200, 900);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    TestApp(
      overrides: [viewSizeProvider.overrideWithBuild((_, _) => size)],
      homeBuilder: wrap,
      child: EditorPage(
        title: 'Editor',
        titleEditable: true,
        content: 'first\nsecond',
        onSave: (_, title, _) => saves.add(title),
      ),
    ),
  );
  await settle(tester);
  await tester.enterText(find.byType(TextField).first, 'Renamed');
  await tester.pump();
  return tester.widget<CodeForge>(find.byType(CodeForge));
}

Future<void> _chord(
  WidgetTester tester,
  LogicalKeyboardKey key,
  LogicalKeyboardKey modifier, [
  LogicalKeyboardKey? extra,
]) async {
  await tester.sendKeyDownEvent(modifier);
  if (extra != null) await tester.sendKeyDownEvent(extra);
  await tester.sendKeyEvent(key);
  if (extra != null) await tester.sendKeyUpEvent(extra);
  await tester.sendKeyUpEvent(modifier);
  await settle(tester, 2);
}

void main() {
  setUpAll(initEditorNative);

  testWidgets('page find policy alone does not disable editor commands', (
    tester,
  ) async {
    final saves = <String>[];
    final editor = await _open(
      tester,
      saves,
      (child) => ScaffoldFindShortcutScope(enabled: false, child: child),
    );
    const ctrl = LogicalKeyboardKey.controlLeft;
    await _chord(tester, LogicalKeyboardKey.keyS, ctrl);
    expect(saves, ['Renamed']);
    editor.controller.focusNode!.requestFocus();
    await tester.pump();
    await _chord(tester, LogicalKeyboardKey.keyF, ctrl);
    expect(editor.findController!.isActive, isTrue);
    editor.controller.focusNode!.requestFocus();
    await tester.pump();
    await _chord(tester, LogicalKeyboardKey.keyH, ctrl);
    expect(editor.findController!.isReplaceMode, isTrue);
    editor.controller.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(editor.findController!.isActive, isFalse);
  });

  testWidgets(
    'editor policy alone preserves clipboard, composition and focus lifecycle',
    (tester) async {
      final editor = await _open(
        tester,
        [],
        (child) => EditorShortcutsDisabled(child: child),
      );
      final controller = editor.controller;
      controller.focusNode!.requestFocus();
      await tester.pump();
      const ctrl = LogicalKeyboardKey.controlLeft;
      await _chord(tester, LogicalKeyboardKey.keyF, ctrl);
      expect(editor.findController!.isActive, isFalse);
      expect(controller.focusNode!.hasPrimaryFocus, isTrue);

      final clipboard = mockClipboard(tester);
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      await _chord(tester, LogicalKeyboardKey.keyC, ctrl);
      expect(clipboard.text, 'first');
      controller.selection = const TextSelection.collapsed(offset: 0);
      await _chord(tester, LogicalKeyboardKey.keyV, ctrl);
      expect(controller.text, 'firstfirst\nsecond');
      await _chord(tester, LogicalKeyboardKey.keyZ, ctrl);
      expect(controller.text, 'first\nsecond');

      controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();
      final text = controller.currentTextEditingValue.text;
      await sendDeltas(tester, [
        {
          ...textDelta(text, 'k', 0, 0),
          'composingBase': 0,
          'composingExtent': 1,
        },
      ]);
      await _chord(tester, LogicalKeyboardKey.keyH, ctrl);
      expect(controller.imeComposition?.displayText, 'k');
      expect(editor.findController!.isActive, isFalse);
      await sendDeltas(tester, [textDelta('k$text', '可', 0, 1)]);
      expect(controller.text, '可first\nsecond');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(controller.focusNode, isNull);
      expect(controller.connection, isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  testWidgets(
    'brand desktop keeps editing and mouse commands but ignores command keys',
    (tester) async {
      final saves = <String>[];
      final bubbled = <LogicalKeyboardKey>[];
      final editor = await _open(
        tester,
        saves,
        (child) => XbDesktopKeyboard(
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) bubbled.add(event.logicalKey);
              return KeyEventResult.ignored;
            },
            child: child,
          ),
        ),
      );
      final apple = defaultTargetPlatform == TargetPlatform.macOS;
      final primary = apple
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await _chord(tester, LogicalKeyboardKey.keyS, primary);
      expect(saves, isEmpty);
      await tester.tap(find.widgetWithGlyph(IconButton, AppGlyphs.check));
      await tester.pump();
      expect(saves, ['Renamed']);

      final controller = editor.controller;
      final finder = editor.findController!;
      controller.focusNode!.requestFocus();
      await tester.pump();
      bubbled.clear();
      await _chord(tester, LogicalKeyboardKey.keyF, primary);
      await _chord(
        tester,
        apple ? LogicalKeyboardKey.keyF : LogicalKeyboardKey.keyH,
        primary,
        apple ? LogicalKeyboardKey.altLeft : null,
      );
      expect(finder.isActive, isFalse);
      expect(bubbled, isNot(contains(LogicalKeyboardKey.keyF)));
      expect(bubbled, isNot(contains(LogicalKeyboardKey.keyH)));
      controller.selection = const TextSelection.collapsed(offset: 0);
      await _chord(
        tester,
        LogicalKeyboardKey.arrowDown,
        apple ? LogicalKeyboardKey.altLeft : primary,
        apple ? null : LogicalKeyboardKey.shiftLeft,
      );
      expect(controller.text, 'second\nfirst');
      await _chord(tester, LogicalKeyboardKey.keyZ, primary);
      expect(controller.text, 'first\nsecond');

      await tester.tap(find.widgetWithGlyph(IconButton, AppGlyphs.search));
      await settle(tester);
      expect(finder.isActive, isTrue);
      final panel = find.byType(FindPanel);
      final field = find.descendant(of: panel, matching: find.byType(TextField));
      await tester.enterText(field, 's');
      await tester.pump();
      expect(finder.matchCount, 2);
      final match = finder.currentMatchIndex;
      await _chord(tester, LogicalKeyboardKey.enter, LogicalKeyboardKey.shiftLeft);
      expect(finder.currentMatchIndex, match);
      Actions.invoke(tester.element(field), const DismissIntent());
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(finder.isActive, isTrue);
      await tester.tap(
        find.descendant(
          of: panel,
          matching: find.widgetWithGlyph(IconButton, AppGlyphs.swap),
        ),
      );
      await settle(tester);
      expect(finder.isReplaceMode, isTrue);
      controller.focusNode!.requestFocus();
      await tester.pump();
      await _chord(tester, LogicalKeyboardKey.keyF, primary);
      expect(finder.isReplaceMode, isTrue);
      expect(controller.focusNode!.hasPrimaryFocus, isTrue);
      bubbled.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(bubbled, isNot(contains(LogicalKeyboardKey.escape)));
      expect(finder.isActive, isTrue);
      controller.insertSnippet(const CodeForgeSnippet(r'${1:key}$0'));
      expect(controller.isSnippetActive, isTrue);
      controller.suggestionsNotifier.value = const [
        CodeForgeSuggestion(label: 'key'),
      ];
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.suggestions, isNull);
      expect(controller.isSnippetActive, isTrue);
      expect(finder.isActive, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.isSnippetActive, isFalse);
      expect(finder.isActive, isTrue);
      await tester.tap(
        find.descendant(
          of: panel,
          matching: find.widgetWithGlyph(IconButton, AppGlyphs.close),
        ),
      );
      await tester.pump();
      expect(finder.isActive, isFalse);
      expect(finder.isReplaceMode, isFalse);
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
