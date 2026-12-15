import 'dart:async';
import 'dart:io';

import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';

import '../../helpers/fake_desktop_window.dart';

class _BindingWindow extends FakeDesktopWindow {
  final binding = Completer<void>();
  bool visible = false;

  @override
  Future<void> ensureInitialized() => binding.future;

  @override
  Future<bool> isVisible() async => visible;
}

void main() {
  const signals = MethodChannel('xboard/desktop/startup');
  const windows = MethodChannel('xboard/desktop');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  Future<void> send(String event) => messenger.handlePlatformMessage(
    signals.name,
    signals.codec.encodeMethodCall(MethodCall(event)),
    (_) {},
  );

  group('native startup signals', () {
    late _BindingWindow desktop;
    late Completer<void> rust;
    late XbLaunchSession session;
    late List<String> operations;
    late List<bool> reveals;
    late int exits;
    late int requests;

    void start({
      String? pending,
      Future<void>? registration,
      Future<void>? cancellation,
      bool? waitForHandoff = true,
    }) {
      desktop = _BindingWindow()..install();
      rust = Completer<void>();
      operations = [];
      reveals = [];
      exits = requests = 0;
      messenger.setMockMethodCallHandler(signals, (call) async {
        operations.add(call.method);
        if (call.method == 'listen') {
          if (pending != null) await send(pending);
          if (registration != null) await registration;
          return waitForHandoff;
        }
        if (call.method == 'cancel') await cancellation;
        return null;
      });
      messenger.setMockMethodCallHandler(windows, (call) async {
        expect(call.method, 'showStartupWindow');
        reveals.add(call.arguments as bool);
        return desktop.visible = true;
      });
      session = XbLaunchSession(
        initializeRust: () => rust.future,
        onExit: () async {
          exits++;
        },
      );
      session.setSilentLaunch(true);
      session.showPlaceholder('Fixture', onActivate: () => requests++);
    }

    tearDown(() {
      messenger.setMockMethodCallHandler(signals, null);
      messenger.setMockMethodCallHandler(windows, null);
    });

    testWidgets('without a placeholder the native backlog is discarded', (
      t,
    ) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(signals, (call) async {
        calls.add(call.method);
        return null;
      });
      final unbranded = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async => fail('unbranded exit intercepted'),
      );
      await unbranded.waitForRust();
      await send('terminate');
      expect(calls, ['cancel']);
      expect(unbranded.exitRequested, isFalse);
    });

    testWidgets('legacy null reply drains the backlog and retires on bind', (
      t,
    ) async {
      start(pending: 'activate', waitForHandoff: null);
      await t.pump();
      await t.pump(const Duration(seconds: 6));
      expect(requests, 1);
      expect(reveals, [true]);
      rust.complete();
      await t.pump();
      expect(operations, ['listen']);
      await send('activate');
      await t.pump();
      expect(requests, 2);
      desktop.binding.complete();
      await t.pump();
      expect(operations, ['listen', 'cancel']);
      await send('activate');
      await send('terminate');
      await t.pump();
      expect(reveals, [true, true]);
      expect(requests, 2);
      expect(exits, 0);
      expect(desktop.methods, isNot(contains('focus')));
      desktop.emit(WindowEvent.shouldTerminate);
      await t.pump();
      expect(exits, 1);
      expect(desktop.hasListeners, isFalse);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a queued quit wins before the first binding', (t) async {
      start(pending: 'terminate');
      await t.pump();
      await t.pump();
      await send('activate');
      rust.complete();
      await t.pump();
      expect(operations, ['listen', 'cancel']);
      expect(exits, 1);
      expect(requests, 0);
      expect(reveals, isEmpty);
      expect(desktop.hasListeners, isFalse);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('GTK action replacement may follow successful binding', (
      t,
    ) async {
      start();
      await t.pump();
      rust.complete();
      desktop.binding.complete();
      desktop.visible = true;
      await t.pump();
      expect(operations, ['listen']);
      await send('activate');
      await t.pump();
      expect(requests, 1);
      await send('handoff');
      await t.pump();
      expect(operations, ['listen', 'cancel']);
      await send('activate');
      expect(requests, 1);
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(requests, 2);
      await t.pumpWidget(session.handoff(const SizedBox()));
      expect(desktop.hasListeners, isFalse);
    });

    testWidgets('a quit sent before the cancellation reply is not lost', (
      t,
    ) async {
      final cancel = Completer<void>();
      start(cancellation: cancel.future, waitForHandoff: false);
      await t.pump();
      rust.complete();
      desktop.binding.complete();
      await t.pump();
      expect(operations, ['listen', 'cancel']);
      await send('terminate');
      await send('activate');
      expect(exits, 1);
      expect(requests, 0);
      expect(desktop.hasListeners, isFalse);
      cancel.complete();
      await t.pumpWidget(const SizedBox());
      expect(operations, ['listen', 'cancel']);
    });

    testWidgets('failed Rust keeps native reopen and quit on the error page', (
      t,
    ) async {
      start();
      await t.pump();
      final failure = StateError('Rust failed');
      final failed = expectLater(session.waitForRust(), throwsA(same(failure)));
      rust.completeError(failure);
      await t.pump();
      await failed;
      session.showFailure(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      expect(reveals, isEmpty);
      await send('reopen');
      await t.pump();
      expect(reveals, [true]);
      await send('terminate');
      desktop.emit(WindowEvent.shouldTerminate);
      await send('reopen');
      await t.pump();
      expect(exits, 1);
      expect(operations, ['listen', 'cancel']);
      expect(desktop.hasListeners, isFalse);
      expect(reveals, [true]);
    });

    testWidgets('binding and geometry do not prove an activation sink exists', (
      t,
    ) async {
      start();
      await t.pump();
      rust.complete();
      desktop.binding.complete();
      desktop.visible = true;
      await t.pump();
      desktop.emit(WindowEvent.geometryChanged);
      await t.pump(const Duration(seconds: 6));
      expect(operations, ['listen']);
      expect(requests, 0);
      expect(desktop.methods, isNot(contains('focus')));
      await send('activate');
      await t.pump();
      expect(requests, 1);
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(operations, ['listen', 'cancel']);
      expect(requests, 2, reason: 'Win32 routes these to distinct owners');
      await send('activate');
      expect(requests, 2);
      await t.pumpWidget(session.handoff(const SizedBox()));
      expect(desktop.hasListeners, isFalse);
    });

    testWidgets('AppKit quit still reaches a bound silent error page', (
      t,
    ) async {
      start();
      await t.pump();
      rust.complete();
      desktop.binding.complete();
      await t.pump();
      session.showFailure(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      expect(operations, ['listen']);
      expect(reveals, isEmpty);
      await send('reopen');
      await t.pump();
      expect(reveals, [true]);
      await send('terminate');
      desktop.emit(WindowEvent.shouldTerminate);
      await t.pump();
      expect(exits, 1);
      expect(operations, ['listen', 'cancel']);
      expect(desktop.hasListeners, isFalse);
    });

    testWidgets('a delayed Rust echo of a reopen reveals only once', (t) async {
      start();
      await t.pump();
      rust.complete();
      await t.pump();
      await send('reopen');
      await t.pump(const Duration(seconds: 2));
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(requests, 1);
      expect(reveals, [true]);
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(
        requests,
        2,
        reason: 'subsequent Rust activations are independent',
      );
      expect(reveals, [true, true]);
      await t.pumpWidget(session.handoff(const SizedBox()));
      desktop.binding.complete();
      await send('terminate');
      await t.pump();
      expect(exits, 0);
      expect(operations, ['listen', 'cancel']);
      expect(desktop.hasListeners, isFalse);
    });

    testWidgets('a Rust signal retires a late AppKit echo before binding', (
      t,
    ) async {
      final cancel = Completer<void>();
      start(cancellation: cancel.future);
      await t.pump();
      rust.complete();
      await t.pump();
      desktop.emit(WindowEvent.activate);
      await t.pump();
      await send('reopen');
      cancel.complete();
      await t.pump();
      expect(operations, ['listen', 'cancel']);
      expect(reveals, [true]);
      expect(requests, 1);
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(reveals, [true, true]);
      await session.exit();
      desktop.binding.complete();
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a second reopen in flight survives observer handoff', (
      t,
    ) async {
      final cancel = Completer<void>();
      start(cancellation: cancel.future);
      await t.pump();
      rust.complete();
      await t.pump();
      await send('reopen'); // Rust's observer is not installed yet.
      await t.pump(const Duration(seconds: 1));
      desktop.emit(WindowEvent.activate); // Next notification, Rust first.
      await send('reopen');
      cancel.complete();
      await t.pump();
      expect(requests, 2);
      expect(reveals, [true, true]);
      expect(operations, ['listen', 'cancel']);
      await session.exit();
      desktop.binding.complete();
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('missing startup replies cannot hold the next session', (
      t,
    ) async {
      final listen = Completer<void>();
      final cancel = Completer<void>();
      start(
        registration: listen.future,
        cancellation: cancel.future,
        waitForHandoff: false,
      );
      await t.pump();
      rust.complete();
      desktop.binding.complete();
      desktop.visible = true;
      await t.pump();
      await send('activate');
      await t.pump();
      expect(requests, 1);
      desktop.emit(WindowEvent.activate);
      await t.pumpWidget(session.handoff(const SizedBox()));
      expect(desktop.hasListeners, isFalse);
      expect(operations, ['listen', 'cancel']);
      await send('terminate');
      expect(exits, 0);

      start();
      await t.pump();
      listen.complete();
      cancel.complete();
      await t.pump(const Duration(seconds: 3));
      await send('activate');
      await t.pump();
      expect(requests, 1);
      expect(operations, ['listen']);
      await session.exit();
      rust.complete();
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('lost cancel reply expires without retiring Rust', (t) async {
      final cancel = Completer<void>();
      start(cancellation: cancel.future);
      await t.pump();
      rust.complete();
      await t.pump();
      desktop.emit(WindowEvent.activate);
      await t.pump();
      await send('reopen');
      await t.pump(const Duration(seconds: 3));
      await send('terminate');
      expect(exits, 0);
      expect(requests, 1);
      desktop.emit(WindowEvent.activate);
      await t.pump();
      expect(requests, 2);
      expect(operations, ['listen', 'cancel']);
      await session.exit();
      cancel.complete();
      desktop.binding.complete();
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('handoff retires the bridge even if binding stalls', (t) async {
      start();
      await t.pump();
      rust.complete();
      await t.pump();
      await t.pumpWidget(session.handoff(const SizedBox()));
      await send('activate');
      await send('terminate');
      desktop.binding.complete();
      await t.pump();
      expect(operations, ['listen', 'cancel']);
      expect(desktop.hasListeners, isFalse);
      expect(reveals, isEmpty);
      expect(exits, 0);
    });
  }, skip: !(Platform.isLinux || Platform.isWindows || Platform.isMacOS));
}
