import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xboard_desktop/xboard_desktop.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('xboard/desktop');
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('startup retry distinguishes visibility from activation without Rust', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (calls.length == 1) throw PlatformException(code: 'not_ready');
      return calls.length > 2;
    });
    expect(await XboardDesktop.showStartupWindow(), isFalse);
    expect(await XboardDesktop.showStartupWindow(), isFalse);
    expect(await XboardDesktop.showStartupWindow(activate: true), isTrue);
    expect(calls.map((call) => call.method), everyElement('showStartupWindow'));
    expect(calls.map((call) => call.arguments), [false, false, true]);
  });

  test('missing plugin is retryable for startup, not success for chat', () async {
    expect(await XboardDesktop.showStartupWindow(), isFalse);
    await expectLater(XboardDesktop.focusBorrowedWindow(12), throwsA(isA<MissingPluginException>()));
  });

  test('chat requires a positive handle and a positive native result', () async {
    final handles = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'focusBorrowedWindow');
      handles.add(call.arguments as int);
      return handles.length == 1;
    });
    for (final handle in [0, -1]) {
      await expectLater(XboardDesktop.focusBorrowedWindow(handle), throwsArgumentError);
    }
    await XboardDesktop.focusBorrowedWindow(0x100000001);
    await expectLater(XboardDesktop.focusBorrowedWindow(7), throwsA(isA<PlatformException>()));
    expect(handles, [0x100000001, 7]);
  });
}
