import 'dart:io';

import 'package:fl_clash/common/link.dart';
import 'package:fl_clash/common/protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rust_api/rust_api.dart' show RustLib, RustLibApi;

class _RustApi extends Mock implements RustLibApi {}

void main() {
  const brandScheme = String.fromEnvironment('XB_URL_SCHEME');
  if (brandScheme.isNotEmpty) {
    test('brand startup registration performs no system registration', () async {
      final api = _RustApi();
      RustLib.initMock(api: api);
      addTearDown(RustLib.dispose);
      await protocol.registerWindows([brandScheme]);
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
    });
    test('brand links do not subscribe or import queued external URLs', () async {
      final previous = linkManager.uriLinkStream;
      addTearDown(() { linkManager.destroy(); linkManager.uriLinkStream = previous; });
      linkManager.uriLinkStream = () => throw StateError('must not subscribe');
      await linkManager.initAppLinksListen((_) => fail('must not import'));
      expect(linkManager.subscription, isNull);
    });
  } else {
    test('unbranded schemes retain upstream defaults', () {
      expect(protocolSchemes, ['clash', 'clashmeta', 'flclash']);
    });
  }
}
