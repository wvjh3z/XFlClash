import 'dart:async';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fl_clash/xboard/widgets/xb_text_input.dart';

void main() {
  const selected = TextEditingValue(
    text: 'abcdef',
    selection: TextSelection(baseOffset: 4, extentOffset: 1),
  );
  late TextEditingController input;
  late List<String> operations;
  late bool denied;
  Completer<void>? gate;
  setUp(() {
    input = TextEditingController.fromValue(selected);
    operations = [];
    denied = true;
    gate = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.hasStrings') return {'value': true};
          if (call.method != 'Clipboard.setData' &&
              call.method != 'Clipboard.getData') {
            return null;
          }
          operations.add(call.method);
          if (gate != null) await gate!.future;
          if (denied) {
            throw PlatformException(code: 'Clipboard error', details: 5);
          }
          if (call.method == 'Clipboard.getData') return {'text': '12345678'};
          expect(call.arguments['text'], 'bcd');
          return null;
        });
  });
  tearDown(() {
    input.dispose();
  });

  Future<void> mount(WidgetTester t, {bool obscure = false}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: xbTextInput(
            controller: input,
            obscureText: obscure,
            maxLength: 7,
            decoration: const InputDecoration(),
          ),
        ),
      ),
    );
    await t.showKeyboard(find.byType(TextField));
    input.value = selected;
    await t.pump();
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(key);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  for (final (button, shortcut, expected) in [
    (ContextMenuButtonKind.copy, LogicalKeyboardKey.keyC, 'abcdef'),
    (ContextMenuButtonKind.cut, LogicalKeyboardKey.keyX, 'aef'),
    (ContextMenuButtonKind.paste, LogicalKeyboardKey.keyV, 'a123456'),
  ]) {
    for (final menu in [false, true]) {
      testWidgets(
        'Windows ${shortcut.keyLabel} menu=$menu preserves selection on denial, retries',
        (t) async {
          await mount(t);
          Future<void> invoke() async {
            if (!menu) return key(t, shortcut);
            final editable = t.state<EditableTextState>(
              find.byType(EditableText),
            );
            await editable.clipboardStatus.update();
            await t.pump();
            final toolbar =
                editable.widget.contextMenuBuilder!(editable.context, editable)
                    as AdaptiveTextSelectionToolbar;
            toolbar.buttonItems!
                .singleWhere((item) => item.kind == button)
                .onPressed!();
            await t.pump();
            await t.pump();
          }

          await invoke();
          expect(input.value, selected);
          expect(operations, hasLength(1));
          expect(t.takeException(), isNull);
          expect(find.textContaining('剪贴板'), findsOneWidget);
          await t.pumpAndSettle(const Duration(seconds: 1));
          denied = false;
          await invoke();
          expect(operations, hasLength(2));
          expect(input.text, expected);
          await t.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final change in ['text', 'selection', 'focus', 'dispose']) {
    for (final shortcut in [LogicalKeyboardKey.keyX, LogicalKeyboardKey.keyV]) {
      testWidgets(
        'Windows ${shortcut.keyLabel} drops late completion after $change',
        (t) async {
          await mount(t);
          denied = false;
          gate = Completer<void>();
          await key(t, shortcut);
          expect(input.value, selected);
          expect(operations, hasLength(1));
          switch (change) {
            case 'text':
              input.text = 'edited';
            case 'selection':
              input.selection = const TextSelection.collapsed(offset: 2);
            case 'focus':
              FocusManager.instance.primaryFocus!.unfocus();
            case 'dispose':
              await t.pumpWidget(const SizedBox());
          }
          await t.pump();
          final latest = input.value;
          gate!.complete();
          await t.pump();
          expect(input.value, latest);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets(
    'a delayed cut cannot delete after the selection changes and returns',
    (t) async {
      await mount(t);
      denied = false;
      gate = Completer<void>();
      await key(t, LogicalKeyboardKey.keyX);
      input.selection = const TextSelection.collapsed(offset: 0);
      input.value = selected;
      gate!.complete();
      await t.pump();
      expect(operations, ['Clipboard.setData']);
      expect(input.value, selected);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a later copy supersedes a pending cut on the same selection', (
    t,
  ) async {
    await mount(t);
    denied = false;
    final first = gate = Completer<void>();
    await key(t, LogicalKeyboardKey.keyX);
    gate = null;
    await key(t, LogicalKeyboardKey.keyC);
    first.complete();
    await t.pump();
    expect(operations, ['Clipboard.setData', 'Clipboard.setData']);
    expect(input.value, selected);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('non-Windows inputs retain the framework menu', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: xbTextInput(
            controller: input,
            decoration: const InputDecoration(),
          ),
        ),
      ),
    );
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.contextMenuBuilder, const TextField().contextMenuBuilder);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('obscured text never leaves the field', (t) async {
    await mount(t, obscure: true);
    await key(t, LogicalKeyboardKey.keyX);
    await key(t, LogicalKeyboardKey.keyC);
    expect(operations, isEmpty);
    expect(input.text, selected.text);
    await t.pumpWidget(const SizedBox());
  });
}
