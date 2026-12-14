import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/link.dart';
import 'package:fl_clash/common/protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rust_api/rust_api.dart' show RustLib, RustLibApi;

class _RustApi extends Mock implements RustLibApi {}

void main() {
  const brandScheme = String.fromEnvironment('XB_URL_SCHEME');
  test('registration and listening use the same compile-time policy', () {
    expect(externalLinksEnabled, brandScheme.isEmpty);
    expect(protocolSchemes.isNotEmpty, externalLinksEnabled);
  });
  test('an empty scheme set never writes a Linux desktop entry', () async {
    final files = <String>[];
    await IOOverrides.runZoned(
      () => protocol.registerLinux(const []),
      createFile: (path) {
        files.add(path);
        throw const FileSystemException('fixture');
      },
    );
    expect(files, isEmpty);
  });
  if (brandScheme.isNotEmpty) {
    test(
      'brand startup registration performs no system registration',
      () async {
        final api = _RustApi();
        when(
          () => api.crateApiLaunchRegisterUrlScheme(
            scheme: any(named: 'scheme'),
            executable: any(named: 'executable'),
          ),
        ).thenAnswer((_) async => true);
        RustLib.initMock(api: api);
        addTearDown(RustLib.dispose);
        await protocol.registerWindows([brandScheme, 'clash']);
        verifyZeroInteractions(api);
        expect(protocolSchemes, isEmpty);
        // registerLinux catches I/O failures. Check the attempted file access
        // outside that catch and never write to the user's applications folder.
        final files = <String>[];
        await IOOverrides.runZoned(
          () => protocol.registerLinux([brandScheme]),
          createFile: (path) {
            files.add(path);
            throw StateError('unexpected protocol registration');
          },
        );
        expect(files, isEmpty);
      },
    );
    test('brand links do not subscribe or import queued external URLs', () async {
      final previous = linkManager.uriLinkStream;
      addTearDown(() {
        linkManager.destroy();
        linkManager.uriLinkStream = previous;
      });
      linkManager.uriLinkStream = () => throw StateError('must not subscribe');
      await linkManager.initAppLinksListen((_) => fail('must not import'));
      expect(linkManager.subscription, isNull);
      expect(
        profileUrlFromQrCodes([
          'flclash://install-config?url=https%3A%2F%2Fexample.invalid%2Fconfig',
        ]),
        isNull,
      );
      expect(
        profileUrlFromQrCodes(['https://example.invalid/config']),
        'https://example.invalid/config',
      );
    });
  } else {
    test('unbranded schemes retain upstream defaults', () {
      expect(protocolSchemes, ['clash', 'clashmeta', 'flclash']);
    });
    test(
      'only one listener imports an allowed URL, and teardown stops it',
      () async {
        final previous = linkManager.uriLinkStream;
        final stream = StreamController<Uri>.broadcast(sync: true);
        addTearDown(() async {
          linkManager.destroy();
          linkManager.uriLinkStream = previous;
          await stream.close();
        });
        linkManager.uriLinkStream = () => stream.stream;
        final imports = <String>[];
        await linkManager.initAppLinksListen(imports.add);
        await linkManager.initAppLinksListen(imports.add);
        final link = Uri.parse(
          'clash://install-config?url=https%3A%2F%2Fexample.invalid%2Fconfig',
        );
        stream.add(link.replace(scheme: 'other'));
        stream.add(link);
        linkManager.destroy();
        stream.add(link);
        expect(imports, ['https://example.invalid/config']);
      },
    );
  }
}
