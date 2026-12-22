import 'dart:async';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'xb_center_toast.dart';

Widget xbTextInput({
  required TextEditingController? controller,
  required InputDecoration decoration,
  FocusNode? focusNode,
  bool enabled = true,
  bool autocorrect = true,
  bool obscureText = false,
  TextInputType? keyboardType,
  TextInputAction? textInputAction,
  Iterable<String>? autofillHints,
  ValueChanged<String>? onChanged,
  ValueChanged<String>? onSubmitted,
  int? minLines,
  int? maxLines = 1,
  int? maxLength,
  TextAlignVertical? textAlignVertical,
  TextStyle? style,
}) {
  final windows = defaultTargetPlatform == TargetPlatform.windows;
  final field = TextField(
    contextMenuBuilder: windows ? _menu : const TextField().contextMenuBuilder,
    controller: controller,
    decoration: decoration,
    focusNode: focusNode,
    enabled: enabled,
    autocorrect: autocorrect,
    obscureText: obscureText,
    keyboardType: keyboardType,
    textInputAction: textInputAction,
    autofillHints: autofillHints,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    minLines: minLines,
    maxLines: maxLines,
    maxLength: maxLength,
    textAlignVertical: textAlignVertical,
    style: style,
  );
  if (!windows) return field;
  return Actions(
    actions: {
      CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
        onInvoke: (intent) => _keyboard(
          intent.collapseSelection
              ? ContextMenuButtonKind.cut
              : ContextMenuButtonKind.copy,
          intent.cause,
        ),
      ),
      PasteTextIntent: CallbackAction<PasteTextIntent>(
        onInvoke: (intent) =>
            _keyboard(ContextMenuButtonKind.paste, intent.cause),
      ),
    },
    child: field,
  );
}

Object? _keyboard(ContextMenuButtonKind kind, SelectionChangedCause cause) {
  final state = FocusManager.instance.primaryFocus?.context
      ?.findAncestorStateOfType<EditableTextState>();
  if (state != null) unawaited(_edit(state, kind, cause));
  return null;
}

Widget _menu(BuildContext context, EditableTextState state) {
  return AdaptiveTextSelectionToolbar.buttonItems(
    anchors: state.contextMenuAnchors,
    buttonItems: [
      for (final item in state.contextMenuButtonItems)
        if (item.onPressed != null &&
            (item.kind == ContextMenuButtonKind.copy ||
                item.kind == ContextMenuButtonKind.cut ||
                item.kind == ContextMenuButtonKind.paste))
          item.copyWith(
            onPressed: () =>
                _edit(state, item.kind, SelectionChangedCause.toolbar),
          )
        else
          item,
    ],
  );
}

// Keep only a ticket, never the clipboard contents, outside the operation.
final _pending = Expando<Object>();

Future<void> _edit(
  EditableTextState state,
  ContextMenuButtonKind kind,
  SelectionChangedCause cause,
) async {
  if (!state.mounted) return;
  final field = state.widget;
  final controller = field.controller;
  final focus = field.focusNode;
  final before = controller.value;
  final range = before.selection;
  final paste = kind == ContextMenuButtonKind.paste;
  final copy = kind == ContextMenuButtonKind.copy;
  if (!focus.hasFocus ||
      !field.selectionEnabled ||
      !range.isValid ||
      (!copy && field.readOnly) ||
      (!paste && (field.obscureText || range.isCollapsed))) {
    return;
  }
  if (cause == SelectionChangedCause.toolbar) state.hideToolbar();
  final ticket = _pending[state] = Object();
  void invalidate() {
    if (_pending[state] == ticket) _pending[state] = null;
  }

  bool current() =>
      state.mounted &&
      _pending[state] == ticket &&
      identical(state.widget.controller, controller) &&
      identical(state.widget.focusNode, focus) &&
      focus.hasFocus &&
      controller.value == before &&
      state.widget.obscureText == field.obscureText &&
      state.widget.selectionEnabled &&
      (copy || !state.widget.readOnly);

  controller.addListener(invalidate);
  focus.addListener(invalidate);
  try {
    final String replacement;
    if (paste) {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data?.text == null) return;
      replacement = data!.text!;
    } else {
      await Clipboard.setData(
        ClipboardData(text: range.textInside(before.text)),
      );
      if (copy) return;
      replacement = '';
    }
    if (!current()) return;
    // Keep Flutter's input formatters, max length, onChanged and undo stack.
    final value = before.copyWith(
      selection: TextSelection.collapsed(offset: range.end),
    );
    state.userUpdateTextEditingValue(value.replaced(range, replacement), cause);
  } on PlatformException {
    if (state.mounted && current()) {
      XbCenterToast.show(state.context, '暂时无法访问剪贴板，请重试');
    }
  } finally {
    controller.removeListener(invalidate);
    focus.removeListener(invalidate);
    invalidate();
  }
}
