import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fl_clash/xboard/services/xb_update_package.dart';
import 'package:test/test.dart';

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
        final image = Uint8List(224)
          ..setAll(0, [0x7f, 69, 76, 70, 2, 1, 1, 0, 65, 73, 2])
          ..[18] = machine
          ..[40] = 64
          ..[52] = 64
          ..[58] = 64
          ..[60] = 1
          ..setAll(128, 'hsqs'.codeUnits);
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
}
