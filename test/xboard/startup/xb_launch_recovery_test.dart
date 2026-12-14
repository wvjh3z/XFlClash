import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/window.dart' show window;
import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';

import '../../helpers/fake_desktop_window.dart';

class _RejectingWindow extends FakeDesktopWindow {
  int attempts = 0;

  @override
  Future<void> ensureInitialized() async {
    attempts++;
    throw StateError('binding unavailable');
  }
}

class _StalledWindow extends FakeDesktopWindow {
  _StalledWindow(this.stage);
  final String stage;
  final started = Completer<void>();
  final resume = Completer<void>();

  Future<void> stall(String name) async {
    if (name != stage) return;
    started.complete();
    await resume.future;
  }

  @override
  Future<void> setPreventClose(bool value) => stall('chrome');

  @override
  Future<Rect> getBounds() async {
    await stall('bounds');
    return Rect.zero;
  }

  @override
  Future<Offset> getCursorPosition() async {
    await stall('cursor');
    return Offset.zero;
  }
}

class _DelayedWindow extends FakeDesktopWindow {
  _DelayedWindow({this.hideOnBind = false});

  final bool hideOnBind;
  bool visible = false;
  final binding = Completer<void>();
  final showing = Completer<void>();
  final focusing = Completer<void>();
  int binds = 0;
  int shows = 0;
  int focuses = 0;

  @override
  Future<void> ensureInitialized() async {
    binds++;
    await binding.future;
    if (hideOnBind && binds == 1) visible = false; // Win32 SW_HIDE.
  }

  @override
  Future<bool> isVisible() async => visible;

  @override
  Future<void> show() async {
    if (!binding.isCompleted) throw StateError('unbound window');
    shows++;
    await showing.future;
    visible = true;
  }

  @override
  Future<void> focus() {
    focuses++;
    return focusing.future;
  }
}

void main() {
  const channel = MethodChannel('xboard/desktop');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  // Install inside testWidgets so replies and retry timers share its clock.
  List<bool> recordFallback({int succeedAt = 1, _DelayedWindow? target}) {
    final nativeCalls = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'showStartupWindow') throw MissingPluginException();
      nativeCalls.add(call.arguments as bool);
      if (nativeCalls.length < succeedAt) return false;
      target?.visible = true;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    return nativeCalls;
  }

  group('startup window recovery', () {
    testWidgets('a late binding rescues a failed native error reveal', (
      t,
    ) async {
      final desktop = _DelayedWindow()..install();
      desktop.showing.complete();
      desktop.focusing.complete();
      final calls = recordFallback(succeedAt: 99);
      final session = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async {},
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      await t.pump();
      session.showFailure(const SizedBox());
      await t.pump();
      expect(calls, [false]);
      desktop.binding.complete();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await session.exit();
      expect(desktop.visible, isTrue);
      expect(desktop.shows, 1);
      expect(desktop.focuses, 1);
    });

    for (final stage in ['chrome', 'bounds', 'cursor']) {
      for (final exit in [true, false]) {
        testWidgets('late $stage cannot mutate error window, exit=$exit', (
          t,
        ) async {
          final desktop = _StalledWindow(stage)..install();
          recordFallback();
          final session = XbLaunchSession(
            initializeRust: () async {},
            onExit: () async {},
          );
          session.showPlaceholder('Fixture');
          await t.pump();
          await t.pump();
          session.showFailure(const SizedBox());
          await t.pump();
          expect(desktop.started.isCompleted, isTrue);
          if (exit) {
            await session.exit();
          } else {
            await t.pump(const Duration(seconds: 2));
          }
          final before = desktop.calls.length;
          desktop.resume.complete();
          await t.pump();
          await session.exit();
          final lateCalls = desktop.calls.skip(before).map((c) => c.method);
          if (stage == 'bounds') {
            // The final position guard can mask a missing early cancellation.
            expect(lateCalls, isNot(contains('getDisplays')));
          }
          expect(
            lateCalls,
            isNot(
              contains(anyOf('setTitleBarStyle', 'setBounds', 'show', 'focus')),
            ),
          );
        });
      }
    }

    testWidgets(
      'Rust failure: error page retries once without restarting Rust',
      (t) async {
        final desktop = FakeDesktopWindow().install();
        var starts = 0;
        final session = XbLaunchSession(
          initializeRust: () async {
            starts++;
            throw StateError('Rust failed');
          },
          onExit: () async {},
        );
        session.showPlaceholder('Fixture');
        await t.pump();
        await t.pump();
        await expectLater(session.waitForRust(), throwsStateError);
        final nativeCalls = recordFallback(succeedAt: 2);
        const failure = SizedBox(key: ValueKey('error'));
        session.showFailure(failure);
        await t.pump();
        await t.pump();
        expect(find.byKey(failure.key!), findsOneWidget);
        expect(nativeCalls, [false]);
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(minutes: 1));
        expect(nativeCalls, [false, false]);
        expect(starts, 1);
        expect(desktop.methods, isEmpty);
      },
    );

    for (final exit in [false, true]) {
      testWidgets('error fallback is bounded, exit=$exit', (t) async {
        FakeDesktopWindow().install();
        final session = XbLaunchSession(
          initializeRust: () => Completer<void>().future,
          onExit: () async {},
        );
        final nativeCalls = recordFallback(succeedAt: 99);
        session.showPlaceholder('Fixture');
        await t.pump();
        await t.pump();
        session.showFailure(const SizedBox());
        await t.pump();
        if (exit) await session.exit();
        for (final delay in [1, 2, 4, 8, 60]) {
          await t.pump(Duration(seconds: delay));
        }
        expect(nativeCalls, hasLength(exit ? 1 : 5));
      });
    }

    testWidgets('a lost native reply cannot block error window recovery', (
      t,
    ) async {
      FakeDesktopWindow().install();
      final first = Completer<bool>();
      var attempts = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        if (++attempts == 1) return first.future;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final session = XbLaunchSession(
        initializeRust: () => Completer<void>().future,
        onExit: () async {},
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      await t.pump();
      session.showFailure(const SizedBox());
      await t.pump(const Duration(seconds: 2));
      expect(attempts, 1);
      await t.pump(const Duration(seconds: 1));
      expect(attempts, 2);
      first.complete(false);
      await t.pump(const Duration(seconds: 30));
      expect(attempts, 2);
    });

    testWidgets(
      'rejected binding alone uses fallback without restarting Rust',
      (t) async {
        final desktop = _RejectingWindow()..install();
        final nativeCalls = recordFallback();
        var starts = 0;
        final session = XbLaunchSession(
          initializeRust: () async {
            starts++;
          },
          onExit: () async {},
        );
        session.showPlaceholder('Fixture');
        await t.pump();
        await t.pump();
        await session.waitForRust();
        await t.pump(const Duration(seconds: 5));
        await t.pump(const Duration(seconds: 1));
        expect(desktop.attempts, greaterThan(1));
        expect(nativeCalls, [false]);
        desktop.emit(WindowEvent.activate);
        await t.pump();
        expect(nativeCalls, [false, true]);
        expect(starts, 1);
        await t.pumpWidget(const SizedBox());
      },
    );

    testWidgets('activation bypasses a stalled binding after native reveal', (
      t,
    ) async {
      final desktop = _DelayedWindow()..install();
      final nativeCalls = recordFallback();
      final rust = Completer<void>();
      final session = XbLaunchSession(
        initializeRust: () => rust.future,
        onExit: () async {},
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      await t.pump();
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 2));
      expect(nativeCalls, [false]);
      rust.complete();
      await t.pump();
      expect(desktop.binds, 1);
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(nativeCalls, [false, true]);
      await t.pump(const Duration(seconds: 30));
      expect(nativeCalls, [false, true], reason: 'no repeated activation');
      expect(desktop.binds, 1);
      await t.pumpWidget(session.handoff(const SizedBox()));
      desktop.binding.complete();
      await t.pump();
      expect(desktop.shows, 0);
    });

    testWidgets('early silent setting covers slow database and window setup', (
      t,
    ) async {
      final desktop = FakeDesktopWindow().install();
      final nativeCalls = recordFallback();
      final session = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async {},
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      session.setSilentLaunch(true);
      await t.pump(const Duration(seconds: 9));
      expect(desktop.methods, isNot(contains('show')));
      expect(nativeCalls, isEmpty);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets(
      'failure at HTTP setup after Rust and live settings stays silent',
      (t) async {
        final desktop = FakeDesktopWindow().install();
        final nativeCalls = recordFallback();
        var exits = 0;
        final session = XbLaunchSession(
          initializeRust: () async {},
          onExit: () async {
            exits++;
          },
        );
        session.showPlaceholder('Fixture');
        await t.pump();
        await t.pump();
        await session.waitForRust();
        session.setSilentLaunch(false);
        unawaited(session.prepareHandoff(isSilent: () => true));
        session.showFailure(const SizedBox());
        await t.pump();
        await t.pump(const Duration(seconds: 30));
        expect(desktop.methods, isNot(contains('show')));
        expect(desktop.methods, isNot(contains('focus')));
        expect(nativeCalls, isEmpty);
        desktop.emit(WindowEvent.activate);
        await t.pump();
        expect(nativeCalls, [true]);
        desktop.emit(WindowEvent.shouldTerminate);
        desktop.emit(WindowEvent.close);
        desktop.emit(WindowEvent.activate);
        await t.pump();
        expect(exits, 1);
        expect(nativeCalls, [true]);
      },
    );

    testWidgets(
      'a late binding which keeps the error visible does not steal focus again',
      (t) async {
        final desktop = _DelayedWindow()..install();
        final nativeCalls = recordFallback(target: desktop);
        final session = XbLaunchSession(
          initializeRust: () async {},
          onExit: () async {},
        );
        session.showPlaceholder('Fixture');
        await t.pump();
        await t.pump();
        await session.waitForRust();
        session.showFailure(const SizedBox());
        await t.pump(const Duration(seconds: 2));
        expect(nativeCalls, [false]);
        expect(desktop.visible, isTrue);
        desktop.binding.complete();
        await t.pump();
        expect(desktop.shows, 0);
        expect(desktop.focuses, 0);
        expect(nativeCalls, [false]);
      },
    );

    for (final silent in [false, true]) {
      testWidgets(
        'first Win32 binding restores ${silent ? "user activation" : "error page"}',
        (t) async {
          final desktop = _DelayedWindow(hideOnBind: true)..install();
          desktop.showing.complete();
          desktop.focusing.complete();
          final calls = recordFallback(target: desktop);
          final session = XbLaunchSession(
            initializeRust: () async {},
            onExit: () async {},
          );
          session.showPlaceholder('Fixture');
          await t.pump();
          await t.pump();
          session.setSilentLaunch(silent);
          if (silent) {
            await t.pump(const Duration(seconds: 6));
            expect(calls, isEmpty);
            desktop.emit(WindowEvent.activate);
          } else {
            session.showFailure(const SizedBox());
          }
          await t.pump();
          await t.pump(const Duration(seconds: 2));
          expect(desktop.visible, isTrue);
          expect(calls, [silent]);
          desktop.binding.complete();
          await t.pump();
          await t.pump(const Duration(seconds: 30));
          expect(desktop.visible, isTrue);
          expect(desktop.shows, 1);
          expect(desktop.binds, 1);
          expect(calls, [silent]);
          await session.exit();
          await t.pumpWidget(const SizedBox());
        },
      );
    }

    testWidgets('a ready Rust library is not a bound window', (t) async {
      final desktop = _DelayedWindow()..install();
      final calls = recordFallback(target: desktop);
      final session = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async {},
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      await t.pump();
      await session.waitForRust();
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 2));
      expect(calls, [false]);
      expect(desktop.visible, isTrue);
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(calls, [false, true]);
      expect(desktop.shows, 0);
      await session.exit();
      desktop.binding.complete();
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('error before Rust keeps reopen and quit until exit', (
      t,
    ) async {
      final desktop = _DelayedWindow()..install();
      final calls = recordFallback(target: desktop);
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
      session.showFailure(const SizedBox());
      await t.pump();
      expect(calls, [false]);
      rust.complete();
      desktop.binding.complete();
      await t.pump();
      expect(desktop.binds, 1);
      expect(desktop.listeners, hasLength(1));
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(calls, [false, true]);
      desktop.emit(WindowEvent.shouldTerminate);
      desktop.emit(WindowEvent.close);
      await t.pump();
      expect(exits, 1);
      expect(desktop.hasListeners, isFalse);
    });

    testWidgets('successful manual reopen retires the scheduled error retry', (
      t,
    ) async {
      final desktop = _DelayedWindow()..install();
      desktop.binding.complete();
      final calls = recordFallback(succeedAt: 2, target: desktop);
      final session = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async {},
      );
      session.showPlaceholder('Fixture');
      await t.pump();
      await t.pump();
      session.showFailure(const SizedBox());
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(calls, [false]);
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(calls, [false, true]);
      desktop.visible = false; // The user hid it again.
      desktop.showing.completeError(StateError('stale show'));
      await t.pump(const Duration(seconds: 30));
      expect(calls, [false, true]);
      expect(desktop.visible, isFalse);
      expect(desktop.focuses, 0);
      await session.exit();
    });

    for (final lateError in [false, true]) {
      testWidgets(
        'lost show reply releases activation and queue, late error=$lateError',
        (t) async {
          final desktop = _DelayedWindow()..install();
          desktop.binding.complete();
          final calls = recordFallback(target: desktop);
          final session = XbLaunchSession(
            initializeRust: () async {},
            onExit: () async {},
          );
          session.showPlaceholder('Fixture');
          await t.pump();
          await t.pump();
          await t.pump(const Duration(seconds: 5));
          expect(desktop.shows, 1);
          await t.pump(const Duration(seconds: 2));
          expect(calls, [false]);
          desktop.emit(WindowEvent.activate);
          await t.pump();
          await t.pump(const Duration(seconds: 2));
          expect(calls, [false, true]);
          await window!.hide();
          expect(desktop.methods, contains('hide'));
          await t.pumpWidget(session.handoff(const SizedBox()));
          if (lateError) {
            desktop.showing.completeError(StateError('old show failed'));
          } else {
            desktop.showing.complete();
          }
          await t.pump();
          expect(desktop.focuses, 0);
          expect(window!.shown.value, isFalse);
        },
      );
    }

    for (final stage in ['queue', 'show', 'focus']) {
      testWidgets('handoff during $stage suppresses remaining window effects', (
        t,
      ) async {
        final desktop = _DelayedWindow()..install();
        desktop.binding.complete();
        final session = XbLaunchSession(
          initializeRust: () async {},
          onExit: () async {},
        );
        session.showPlaceholder('Fixture');
        await t.pump();
        await t.pump();
        final blocker = stage == 'queue' ? window!.show() : null;
        desktop.emit(WindowEvent.activate);
        await t.pump();
        expect(desktop.shows, 1);
        if (stage == 'focus') {
          desktop.showing.complete();
          await t.pump();
          expect(desktop.focuses, 1);
        }
        await t.pumpWidget(session.handoff(const SizedBox()));
        if (!desktop.showing.isCompleted) desktop.showing.complete();
        desktop.focusing.complete();
        await t.pump();
        await blocker;
        expect(desktop.hasListeners, isFalse);
        expect(desktop.shows, 1);
        expect(desktop.focuses, stage == 'show' ? 0 : 1);
        expect(
          desktop.methods.where((m) => m == 'setSkipTaskbar'),
          hasLength(stage == 'queue' ? 1 : 0),
        );
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 2));
      });
    }
  }, skip: !(Platform.isLinux || Platform.isWindows || Platform.isMacOS));
}
