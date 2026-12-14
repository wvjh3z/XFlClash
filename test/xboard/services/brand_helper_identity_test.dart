import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/core/desktop/helper_client.dart';
import 'package:fl_clash/xboard/storage/brand_paths.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:rust_api/rust_api.dart' show RustLib, RustLibApi;

import '../../helpers/app_paths.dart';

class _RustApi extends Mock implements RustLibApi {}

void main() {
  const windowsName = String.fromEnvironment(
    'XB_WINDOWS_HELPER_NAME',
    defaultValue: 'FlClashHelperService',
  );
  final expected = p.join(
    p.dirname(Platform.resolvedExecutable),
    Platform.isWindows ? '$windowsName.exe' : 'FlClashHelperService',
  );

  // Inject the Helper defines independently of XB_NATIVE_ID: a real brand
  // data root bypasses useAppPaths and must not be created by this unit test.
  if (!isolatedDesktopBrand) {
    test('installation resolves the bundled Helper beside the runner', () async {
      final root = await Directory.systemTemp.createTemp('helper-path-');
      addTearDown(() => root.delete(recursive: true));
      await useAppPaths(root);
      expect(appPath.helperPath, expected);
    });
  }

  test('ping accepts only the bundled Helper at the expected path', () async {
    var reported = expected;
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: HttpStatus.ok,
              headers: Headers.fromMap({
                helperProtocolVersionHeader: [helperProtocolVersion],
              }),
              data: reported,
            ),
          );
        },
      ),
    );
    final client = HelperClient(
      dio: dio,
      baseUrl: 'http://helper.test',
      readCoreSha256: () async => 'a' * 64,
    );
    expect(await client.readiness(logFailure: false), HelperReadiness.ready);
    for (final mismatch in [
      p.join(p.dirname(expected), 'other', p.basename(expected)),
      '$expected.old',
    ]) {
      reported = mismatch;
      expect(await client.readiness(logFailure: false), HelperReadiness.notReady);
    }
  });

  if (Platform.isWindows) {
    test('only the upstream service may fall back to port 47890', () {
      const service = String.fromEnvironment(
        'XB_HELPER_WINDOWS_SERVICE',
        defaultValue: 'FlClashHelperService',
      );
      final api = _RustApi();
      RustLib.initMock(api: api);
      addTearDown(RustLib.dispose);
      int? readPort() => api.crateApiLaunchReadLocalMachineDword(
        key: 'SYSTEM\\CurrentControlSet\\Services\\$service\\Runtime',
        value: 'Port',
      );
      final client = HelperClient();
      const fallback = service == 'FlClashHelperService' ? 47890 : 0;
      when(readPort).thenReturn(null);
      expect(client.baseUrl, 'http://127.0.0.1:$fallback');
      when(readPort).thenThrow(StateError('registry unavailable'));
      expect(client.baseUrl, 'http://127.0.0.1:$fallback');
      when(readPort).thenReturn(50123);
      expect(client.baseUrl, 'http://127.0.0.1:50123');
      verify(readPort).called(3);
    });
  }
}
