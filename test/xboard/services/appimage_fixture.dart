import 'dart:convert';
import 'dart:typed_data';

const appImagePayloadOffset = 128;

// Non-executable ELF stub followed by a real, unpadded SquashFS 4.0 image.
// root/AppRun contains "fixture\n" (0755). Generated with mksquashfs 4.6.1:
// mksquashfs root fixture.sqfs -all-root -root-mode 755 -all-time 0
//   -mkfs-time 0 -noappend -nopad
Uint8List appImageFixture(int machine, {int padding = 0}) {
  final payload = base64Decode(
    'aHNxcwIAAAAAAAAAAAACAAEAAAABABEAwAABAAQAAAAgAAAAAAAAAOIAAAAAAAAA2gAAAAAAAAD/'
    '/////////2gAAAAAAAAAiAAAAAAAAAC0AAAAAAAAAMwAAAAAAAAAZml4dHVyZQoeAHjaY2J4y8gA'
    'BXAGFHCAxRDyTEi0LBAzAzEAWO4CDRgAeNpjYIAARijNxMDK4FhQEFSaBwAILAJfEIBgAAAAAAAA'
    'AAgAAAEAAAAAogAAAAAAAAAOAHjaY2CAAAUoDQABEAAhvAAAAAAAAAAEgAAAAADUAAAAAAAAAA==',
  );
  return Uint8List(appImagePayloadOffset + payload.length + padding)
    ..setAll(0, [0x7f, 69, 76, 70, 2, 1, 1, 0, 65, 73, 2])
    ..[18] = machine
    ..[40] = 64
    ..[52] = 64
    ..[58] = 64
    ..[60] = 1
    ..setAll(appImagePayloadOffset, payload);
}
