import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

enum UpdatePackage { apk, windowsSetup, appImageX64, appImageArm64 }

const _squashFsSuperblockSize = 96;

/// Reject wrong containers before handoff. This is not a signature check.
/// Read bounded regions only; never extract or run downloaded content.
Future<bool> matchesUpdatePackage(File file, UpdatePackage target) async {
  final input = await file.open();
  try {
    final size = await input.length();
    final bytes = await input.read(64);
    if (bytes.length < 64) return false;
    final header = ByteData.sublistView(bytes);
    switch (target) {
      case UpdatePackage.apk:
        if (header.getUint32(0) != 0x504b0304) return false;
        return await _hasAndroidManifest(input, size);
      case UpdatePackage.windowsSetup:
        // The Inno Setup bootstrapper may be x86 even for an AMD64 bundle.
        if (header.getUint16(0) != 0x4d5a) return false;
        final offset = header.getUint32(60, Endian.little);
        if (offset < 64 || offset > size - 26) return false;
        await input.setPosition(offset);
        final pe = ByteData.sublistView(await input.read(26));
        if (pe.lengthInBytes != 26 || pe.getUint32(0) != 0x50450000) {
          return false;
        }
        final sections = pe.getUint16(6, Endian.little);
        final optional = pe.getUint16(20, Endian.little);
        final flags = pe.getUint16(22, Endian.little);
        final magic = pe.getUint16(24, Endian.little);
        return sections > 0 &&
            sections <= 96 &&
            optional >= 2 &&
            offset + 24 + optional + sections * 40 <= size &&
            (flags & 0x2002) == 2 &&
            (magic == 0x10b || magic == 0x20b);
      case UpdatePackage.appImageX64:
      case UpdatePackage.appImageArm64:
        // Same 64-bit type-2 ELF/SquashFS boundary as the release checker.
        if (header.getUint32(0) != 0x7f454c46 ||
            bytes[4] != 2 ||
            bytes[5] != 1 ||
            bytes[6] != 1 ||
            bytes[8] != 0x41 ||
            bytes[9] != 0x49 ||
            bytes[10] != 2 ||
            header.getUint16(52, Endian.little) != 64 ||
            header.getUint16(58, Endian.little) != 64) {
          return false;
        }
        final machine = header.getUint16(18, Endian.little);
        if (machine != (target == UpdatePackage.appImageArm64 ? 183 : 62)) {
          return false;
        }
        final offset = header.getUint64(40, Endian.little);
        final count = header.getUint16(60, Endian.little);
        if (count == 0 ||
            offset < 64 ||
            offset > size - count * 64 - _squashFsSuperblockSize) {
          return false;
        }
        final payload = offset + count * 64;
        await input.setPosition(payload);
        final block = await input.read(_squashFsSuperblockSize);
        return _hasSquashFsBounds(ByteData.sublistView(block), size - payload);
    }
  } finally {
    await input.close();
  }
}

bool _hasSquashFsBounds(ByteData block, int available) {
  if (block.lengthInBytes != _squashFsSuperblockSize ||
      block.getUint32(0, Endian.little) != 0x73717368 || // hsqs
      block.getUint16(28, Endian.little) != 4 ||
      block.getUint16(30, Endian.little) != 0) {
    return false;
  }
  // SquashFS 4.0 offsets and bytes_used are relative to the superblock.
  // Alignment padding after bytes_used is optional. Compare by subtraction
  // so a corrupt 64-bit length cannot wrap when added to the ELF size.
  final used = block.getUint64(40, Endian.little);
  if (used <= _squashFsSuperblockSize || used > available) return false;
  final inodeTable = block.getUint64(64, Endian.little);
  final directoryTable = block.getUint64(72, Endian.little);
  final idTable = block.getUint64(48, Endian.little);
  // The mandatory ID table index contains at least one 64-bit pointer.
  return inodeTable >= _squashFsSuperblockSize &&
      inodeTable < directoryTable &&
      directoryTable < idTable &&
      idTable <= used - 8;
}

// APKs use a single-disk ZIP central directory. The signing block may precede
// it, and the ZIP comment may be up to 65535 bytes long.
Future<bool> _hasAndroidManifest(RandomAccessFile input, int size) async {
  final tailStart = size - min<int>(size, 65535 + 22);
  await input.setPosition(tailStart);
  final tail = ByteData.sublistView(await input.read(size - tailStart));
  for (var i = tail.lengthInBytes - 22; i >= 0; i--) {
    if (tail.getUint32(i) != 0x504b0506 ||
        i + 22 + tail.getUint16(i + 20, Endian.little) != tail.lengthInBytes) {
      continue;
    }
    final end = tailStart + i;
    final length = tail.getUint32(i + 12, Endian.little);
    var cursor = tail.getUint32(i + 16, Endian.little);
    final entries = tail.getUint16(i + 10, Endian.little);
    if (tail.getUint32(i + 4) != 0 ||
        entries == 0 ||
        entries != tail.getUint16(i + 8, Endian.little) ||
        cursor < 30 ||
        cursor + length != end ||
        length < entries * 46) {
      continue;
    }
    const name = 'AndroidManifest.xml';
    var buffer = ByteData(0);
    var start = cursor;
    for (var entry = 0; entry < entries; entry++) {
      if (cursor + 46 > end) return false;
      if (cursor + 46 + name.length > start + buffer.lengthInBytes) {
        start = cursor;
        await input.setPosition(start);
        buffer = ByteData.sublistView(
          await input.read(min<int>(65536, end - start)),
        );
      }
      final pos = cursor - start;
      if (pos + 46 > buffer.lengthInBytes ||
          buffer.getUint32(pos) != 0x504b0102) {
        return false;
      }
      final nameSize = buffer.getUint16(pos + 28, Endian.little);
      cursor +=
          46 +
          nameSize +
          buffer.getUint16(pos + 30, Endian.little) +
          buffer.getUint16(pos + 32, Endian.little);
      if (cursor > end) return false;
      if (nameSize == name.length &&
          pos + 46 + nameSize <= buffer.lengthInBytes &&
          String.fromCharCodes(
                buffer.buffer.asUint8List(
                  buffer.offsetInBytes + pos + 46,
                  nameSize,
                ),
              ) ==
              name) {
        return buffer.getUint32(pos + 24, Endian.little) > 0;
      }
    }
    return false;
  }
  return false;
}
