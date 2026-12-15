@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/xboard/storage/linux_data_activation.dart';
import 'package:fl_clash/xboard/storage/data_directory_lock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final long in [false, true]) {
    test(
      'only an explicit duplicate wakes the matching Linux owner (long=$long)',
      () async {
        final root = await Directory.systemTemp.createTemp('owner-');
        addTearDown(() => root.delete(recursive: true));
        final dir = await Directory(
          '${root.path}/${'x' * (long ? 120 : 1)}',
        ).create();
        final path = '${dir.path}/FlClash.lock';
        final lock = DataDirectoryLock(lockFilePath: () async => path);
        expect(await lock.acquire(), isTrue);
        addTearDown(lock.release);
        var requests = 0;
        final owner = LinuxDataActivation(path, 'brand.a');
        final peer = LinuxDataActivation(path, 'brand.a');
        final other = LinuxDataActivation(path, 'brand.b');
        final first = Completer<void>();
        final early = peer.notify();
        final server = await owner.listen(() {
          requests++;
          if (!first.isCompleted) first.complete();
        });
        addTearDown(server.close);
        expect(await early, isTrue);
        await first.future.timeout(const Duration(seconds: 2));
        expect(await other.notify(), isFalse);
        expect(
          await LinuxDataActivation(
            '${root.path}/FlClash.lock',
            'brand.a',
          ).notify(),
          isFalse,
        );
        expect(requests, 1);
        expect(await peer.notify(), isTrue);
        expect(requests, 2);
        expect(lock.isHeld, isTrue);
      },
    );
  }
}
