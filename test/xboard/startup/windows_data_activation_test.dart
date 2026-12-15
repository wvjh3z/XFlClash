@TestOn('linux || windows')
library;

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/xboard/startup/windows_data_activation.dart';
import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:fl_clash/xboard/storage/data_directory_lock.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';

import '../../helpers/fake_desktop_window.dart';

class _Lock implements DataDirectoryLock {
  _Lock(this.result);
  final bool? result;

  @override
  bool isHeld = false;

  @override
  Future<bool> acquire() async =>
      isHeld = result ?? (throw const FileSystemException('unavailable'));

  @override
  Future<void> release() async => isHeld = false;
}

void main() {
  const signals = MethodChannel('xboard/desktop/startup');
  const windows = MethodChannel('xboard/desktop');
  const path = r'C:\Profile\App\FlClash.lock';
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late XbLaunchSession launch;
  late Completer<void> rust;
  late List<MethodCall> calls;
  late List<bool> reveals;

  Future<bool> claim(
    bool? acquired, {
    String brand = 'test.a',
    String file = path,
  }) => claimWindowsDataDirectory(
    _Lock(acquired),
    launch,
    brandId: brand,
    lockFilePath: () async => file,
  );

  Future<void> activate() => messenger.handlePlatformMessage(
    signals.name,
    signals.codec.encodeMethodCall(const MethodCall('activateWindowsOwner')),
    (_) {},
  );

  setUp(() {
    rust = Completer<void>();
    calls = [];
    reveals = [];
    launch = XbLaunchSession(
      initializeRust: () => rust.future,
      onExit: () async {},
    )..setSilentLaunch(true);
    messenger.setMockMethodCallHandler(signals, (call) async {
      calls.add(call);
      return true;
    });
    messenger.setMockMethodCallHandler(windows, (call) async {
      reveals.add(call.arguments as bool);
      return true;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(signals, null);
    messenger.setMockMethodCallHandler(windows, null);
  });

  testWidgets('unknown lock or absent identity never publishes or notifies', (
    t,
  ) async {
    await expectLater(claim(null), throwsA(isA<FileSystemException>()));
    expect(await claim(false, brand: ''), isFalse);
    expect(await claim(true, file: 'relative.lock'), isTrue);
    expect(calls, isEmpty);
  });

  testWidgets('only a missing registration retries; timeout still exits', (
    t,
  ) async {
    final pending = Completer<bool>();
    messenger.setMockMethodCallHandler(signals, (call) async {
      calls.add(call);
      return calls.length == 1 ? false : pending.future;
    });
    final duplicate = claim(false);
    await t.pump();
    expect(calls.single.method, 'activateWindowsDataOwner');
    await t.pump(const Duration(milliseconds: 50));
    expect(calls, hasLength(2));
    await t.pump(const Duration(milliseconds: 500));
    expect(await duplicate, isFalse);
    pending.complete(true);
    await t.pump(const Duration(seconds: 2));
    expect(calls, hasLength(2));
    expect(reveals, isEmpty);
  });

  testWidgets('lock ownership survives a missing native implementation', (
    t,
  ) async {
    messenger.setMockMethodCallHandler(signals, (_) async {
      throw MissingPluginException();
    });
    expect(await claim(true), isTrue);
    expect(await claim(false), isFalse);
    expect(reveals, isEmpty);
  });

  testWidgets('a lost publication reply cannot hold initialization', (t) async {
    final pending = Completer<bool>();
    messenger.setMockMethodCallHandler(signals, (call) async {
      calls.add(call);
      return pending.future;
    });
    final owner = claim(true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 501));
    expect(await owner, isTrue);
    expect(calls.single.method, 'registerWindowsDataOwner');
    pending.complete(false);
    await t.pump();
  });

  testWidgets(
    'directory activation follows handoff and ignores a released lock',
    (t) async {
      final desktop = FakeDesktopWindow().install();
      final lock = _Lock(true)..isHeld = true;
      final notify = dataOwnerActivation(WeakReference(launch), lock);
      var pending = 0;
      launch.showPlaceholder('Fixture', onActivate: () => pending++);
      await t.pump();
      notify();
      await t.pump();
      expect(pending, 1);
      expect(reveals, [true]);
      rust.complete();
      await t.pump();
      await t.pumpWidget(launch.handoff(const SizedBox()));
      await t.pump();
      desktop.calls.clear();
      notify();
      await t.pump();
      expect(desktop.methods, contains('show'));
      expect(pending, 1);
      await lock.release();
      desktop.calls.clear();
      notify();
      await t.pump();
      expect(desktop.methods, isEmpty);
    },
  );

  // Keep the process-lifetime registration in one test in this isolate.
  testWidgets('the same brand and data root reach a silent failure once', (
    t,
  ) async {
    final desktop = FakeDesktopWindow().install();
    launch.showPlaceholder('Fixture');
    await t.pump();
    var publishing = 0;
    messenger.setMockMethodCallHandler(signals, (call) async {
      calls.add(call);
      return call.method != 'registerWindowsDataOwner' || ++publishing > 1;
    });
    final owner = claim(true);
    await t.pump();
    expect(publishing, 1);
    await t.pump(const Duration(milliseconds: 50));
    expect(await owner, isTrue);
    expect(publishing, 2);
    expect(calls.last.method, 'registerWindowsDataOwner');
    final identity = calls.last.arguments;
    expect(await claim(false, brand: 'test.b'), isFalse);
    expect(calls.last.arguments, isNot(identity));
    expect(await claim(false, file: r'D:\Other\FlClash.lock'), isFalse);
    expect(calls.last.arguments, isNot(identity));
    expect(await claim(false, file: path.toLowerCase()), isFalse);
    expect(calls.last.method, 'activateWindowsDataOwner');
    expect(calls.last.arguments, identity);

    rust.complete();
    await t.pump();
    launch.showFailure(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    expect(reveals, isEmpty);
    expect(desktop.methods, isNot(contains('show')));
    await activate();
    await t.pump();
    expect(reveals, [true]);

    // Same-path Rust activation retires the early listener only.
    desktop.emit(WindowEvent.activate);
    await t.pump();
    expect(calls.last.method, 'cancel');
    await activate();
    await t.pump();
    expect(reveals, [true, true, true]);
    await launch.exit();
    await activate();
    await t.pump();
    expect(reveals, [true, true, true]);
    expect(desktop.methods, isNot(contains('show')));
  });
}
