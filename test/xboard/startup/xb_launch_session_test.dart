import 'dart:async';
import 'dart:io';

import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:fl_clash/xboard/widgets/xb_startup_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';

import '../../helpers/fake_desktop_window.dart';

class _BindingWindow extends FakeDesktopWindow {
  final bound = Completer<void>();
  int attempts = 0;

  @override
  Future<void> ensureInitialized() {
    attempts++;
    return bound.future;
  }
}

void main() {
  test(
    'Rust starts lazily and keeps the original failure for every waiter',
    () async {
      final error = StateError('Rust initialization failed');
      final stack = StackTrace.fromString('original Rust initialization stack');
      var starts = 0;
      final session = XbLaunchSession(
        initializeRust: () {
          starts++;
          Error.throwWithStackTrace(error, stack);
        },
        onExit: () async {},
      );
      expect(starts, 0);
      Future<void> checkFailure() async {
        try {
          await session.waitForRust();
          fail('expected initialization to fail');
        } on StateError catch (e, s) {
          expect(e, same(error));
          expect(s.toString(), contains(stack.toString()));
        }
      }

      await Future.wait([checkFailure(), checkFailure()]);
      expect(starts, 1);
    },
  );

  group('desktop launch', () {
    testWidgets('explicit activation can reveal a silent placeholder', (
      t,
    ) async {
      var visible = false;
      final window = FakeDesktopWindow((call) {
        if (call.method == 'show') visible = true;
        return call.method == 'isVisible' ? visible : null;
      }).install();
      final session = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async {},
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      await t.pump();
      var silent = false;
      unawaited(session.prepareHandoff(isSilent: () => silent));
      silent = true;
      await t.pump(const Duration(seconds: 6));
      expect(window.methods, isNot(contains('show')));
      window.emit(WindowEvent.activate);
      await t.pump();
      expect(window.methods, containsAllInOrder(['show', 'focus']));
      expect(visible, isTrue);
      expect(
        window.methods.where((m) => m == 'ensureInitialized'),
        hasLength(1),
      );
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('exit cancels pending reveal and late Rust initialization', (
      t,
    ) async {
      final window = FakeDesktopWindow().install();
      final rust = Completer<void>();
      var exits = 0;
      final session = XbLaunchSession(
        initializeRust: () => rust.future,
        onExit: () async {
          exits++;
        },
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      await t.pump();
      final screen = t.widget<XbStartupScreen>(find.byType(XbStartupScreen));
      screen.onSlow();
      window.emit(WindowEvent.shouldTerminate);
      window.emit(WindowEvent.shouldTerminate);
      session.showFailure(const SizedBox());
      rust.complete();
      await t.pump();
      expect(find.byType(XbStartupScreen), findsOneWidget);
      expect(window.hasListeners, isFalse);
      expect(session.exitRequested, isTrue);
      expect(exits, 1);
      expect(window.methods, isEmpty);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a late binding cannot take over the application window', (
      t,
    ) async {
      final window = _BindingWindow()..install();
      final session = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async => fail('stale placeholder requested exit'),
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      await t.pump();
      await session.waitForRust();
      expect(window.attempts, 1);
      final screen = t.widget<XbStartupScreen>(find.byType(XbStartupScreen));
      screen.onSlow();
      await t.pumpWidget(session.handoff(const SizedBox()));
      screen.onExit();
      window.bound.complete();
      await t.pump();
      expect(window.hasListeners, isFalse);
      expect(session.exitRequested, isFalse);
      expect(window.attempts, 1);
      expect(window.methods, isEmpty);
    });
  }, skip: !(Platform.isLinux || Platform.isWindows || Platform.isMacOS));
}
