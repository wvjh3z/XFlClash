import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fl_clash/xboard/services/xb_update_package.dart';
import 'package:test/test.dart';

import 'appimage_fixture.dart';

void main() {
  late Directory dir;
  late File file;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('update-container-');
    file = File('${dir.path}/fixture');
  });
  tearDown(() => dir.delete(recursive: true));

  test(
    'APK needs a nonempty root manifest and intact ZIP end record',
    () async {
      for (final (name, content, ok) in [
        ('AndroidManifest.xml', 'fixture', true),
        ('assets/AndroidManifest.xml', 'fixture', false),
        ('AndroidManifest.xml', '', false),
        ('unrelated', 'fixture', false),
      ]) {
        final zip = ZipEncoder().encode(
          Archive()
            ..addFile(ArchiveFile.string('assets/example', 'data'))
            ..addFile(ArchiveFile.string(name, content)),
        );
        await file.writeAsBytes(zip);
        expect(await matchesUpdatePackage(file, UpdatePackage.apk), ok);
        await file.writeAsBytes(zip.sublist(0, zip.length - 1));
        expect(await matchesUpdatePackage(file, UpdatePackage.apk), isFalse);
      }
    },
  );

  test(
    'Windows allows PE32 setup, rejects DLLs, wrong PE signature and invalid offset',
    () async {
      final pe = ByteData(512)
        ..setUint16(0, 0x4d5a)
        ..setUint32(60, 128, Endian.little)
        ..setUint32(128, 0x50450000)
        ..setUint16(134, 1, Endian.little)
        ..setUint16(148, 224, Endian.little)
        ..setUint16(150, 2, Endian.little)
        ..setUint16(152, 0x10b, Endian.little);
      for (final offset in [-1, 128, 151, 63, 152]) {
        final bytes = Uint8List.fromList(pe.buffer.asUint8List());
        if (offset >= 0) bytes[offset] ^= 0x20;
        await file.writeAsBytes(bytes);
        expect(
          await matchesUpdatePackage(file, UpdatePackage.windowsSetup),
          offset == -1,
        );
      }
    },
  );

  test(
    'AppImage requires the type-2 tag and SquashFS at the declared ELF boundary',
    () async {
      for (final machine in [62, 183]) {
        final image = appImageFixture(machine);
        for (final offset in [-1, 8, 40, 47, 128]) {
          final bytes = Uint8List.fromList(image);
          if (offset >= 0) bytes[offset] ^= 0x80;
          await file.writeAsBytes(bytes);
          expect(
            await matchesUpdatePackage(file, UpdatePackage.appImageX64),
            offset == -1 && machine == 62,
          );
          expect(
            await matchesUpdatePackage(file, UpdatePackage.appImageArm64),
            offset == -1 && machine == 183,
          );
        }
      }
    },
  );

  for (final (machine, target) in [
    (62, UpdatePackage.appImageX64),
    (183, UpdatePackage.appImageArm64),
  ]) {
    test('$target needs the complete declared SquashFS, not padding', () async {
      final image = appImageFixture(machine);
      for (final length in [
        appImagePayloadOffset + 95,
        appImagePayloadOffset + 96,
        image.length - 1,
        image.length,
      ]) {
        await file.writeAsBytes(image.sublist(0, length));
        expect(
          await matchesUpdatePackage(file, target),
          length == image.length,
          reason: 'file length $length',
        );
      }
      await file.writeAsBytes(appImageFixture(machine, padding: 4096 - 226));
      expect(await matchesUpdatePackage(file, target), isTrue);
    });
  }

  test('AppImage rejects invalid SquashFS version and bounds', () async {
    for (final (offset, value) in [
      (28, 3), // s_major
      (30, 1), // s_minor
      (40, 0),
      (40, 96),
      (40, 225), // Inside the last eight-byte ID table pointer.
      (40, 227), // One more than the filesystem, less than the whole file.
      (40, 0x1000000e2), // Valid low word alone.
      (40, 0x7fffffffffffffff),
      (40, 0x8000000000000000),
      (48, 226), // ID table starts past the last byte.
      (64, 95), // Inode table overlaps the superblock.
      (72, 226), // Directory table outside bytes_used.
    ]) {
      final image = appImageFixture(62);
      final sb = ByteData.sublistView(image, appImagePayloadOffset);
      if (offset >= 40) {
        sb.setUint64(offset, value, Endian.little);
      } else {
        sb.setUint16(offset, value, Endian.little);
      }
      await file.writeAsBytes(image);
      expect(
        await matchesUpdatePackage(file, UpdatePackage.appImageX64),
        isFalse,
        reason: 'SquashFS field $offset = $value',
      );
    }
  });
}
