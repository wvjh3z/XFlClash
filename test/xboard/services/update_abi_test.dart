import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'package:fl_clash/xboard/util/android_update_abi.dart';
import 'package:fl_clash/xboard/util/unix_update_abi.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a process started after the ABI deadline is also reaped', () async {
    final child = await Process.start('/bin/sleep', ['30']);
    addTearDown(() => child.kill(ProcessSignal.sigkill));
    final started = Completer<Process>();
    final result = await probeUnixUpdateAbi(
      () => started.future,
      timeout: Duration.zero,
    );
    expect(result, resolveUnixUpdateAbi('', Abi.current()));
    started.complete(child);
    expect(await child.exitCode.timeout(const Duration(seconds: 2)), -9);
  }, skip: !Platform.isLinux && !Platform.isMacOS);

  test('a stalled Unix probe is reaped, not just ignored', () async {
    final child = await Process.start('/bin/sleep', ['30']);
    addTearDown(() => child.kill(ProcessSignal.sigkill));
    final result = await probeUnixUpdateAbi(
      () async => child,
      timeout: const Duration(milliseconds: 100),
    );
    expect(result, resolveUnixUpdateAbi('', Abi.current()));
    expect(await child.exitCode.timeout(const Duration(seconds: 2)), -9);
  }, skip: !Platform.isLinux && !Platform.isMacOS);

  test('Unix checks and package validation share one host probe', () async {
    final first = unixUpdateAbi();
    expect(unixUpdateAbi(), same(first));
    await first;
    expect(unixUpdateAbi(), same(first));
  });
  test('host architecture wins, failed probes preserve the running ABI', () {
    expect(resolveUnixUpdateAbi('aarch64\n', Abi.linuxX64), 'arm64');
    expect(resolveUnixUpdateAbi(' ARM64 ', Abi.macosX64), 'arm64');
    expect(resolveUnixUpdateAbi('x86_64', Abi.linuxArm64), 'x64');
    expect(resolveUnixUpdateAbi('', Abi.linuxArm64), 'arm64');
    expect(resolveUnixUpdateAbi('unknown', Abi.macosArm64), 'arm64');
    expect(resolveUnixUpdateAbi('', Abi.linuxX64), 'x64');
  });
  for (final entry in {
    Abi.androidArm: 'armeabi-v7a',
    Abi.androidArm64: 'arm64-v8a',
    Abi.androidX64: 'x86_64',
    Abi.androidIA32: 'x86',
  }.entries) {
    test('running Android ABI ${entry.key} requests ${entry.value}', () {
      expect(androidUpdateAbi(entry.key), entry.value);
    });
  }
  test('a non-Android ABI never silently selects an ARM64 APK', () {
    expect(() => androidUpdateAbi(Abi.linuxX64), throwsUnsupportedError);
    expect(() => androidUpdateAbi(Abi.windowsX64), throwsUnsupportedError);
  });
}
