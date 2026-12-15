// Exercise the production downloader, not only its Dio factory, using Linux
// host I/O. All requests stay on loopback. Omitting requestLinuxExit stops at
// platform handoff, before chmod, AppImage replacement or process launch.
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:fl_clash/xboard/models/update_source_failures.dart';
import 'package:fl_clash/xboard/services/sentry_bootstrap.dart';
import 'package:fl_clash/xboard/services/xb_apk_downloader.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'appimage_fixture.dart';
import 'sentry_bootstrap_test.dart' show FakeSentryRuntime;

final _machine = Abi.current() == Abi.linuxArm64 ? 183 : 62;
final _originBytes = appImageFixture(_machine);
final _proxyBytes = appImageFixture(_machine, padding: 32);
const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows installer classifies OS error codes, not translated messages', () {
    for (final (code, expected) in [
      (5, DownloadResult.installerDenied), (740, DownloadResult.installerDenied),
      (32, DownloadResult.installerInUse), (33, DownloadResult.installerInUse),
      (2, DownloadResult.installerMissing), (3, DownloadResult.installerMissing),
      (1223, DownloadResult.installerCancelled), (999, DownloadResult.installFailed),
    ]) {
      expect(windowsInstallerFailure(ProcessException('fixture', [], 'fixture', code)), expected);
    }
    expect(windowsInstallerFailure(StateError('Access denied')), DownloadResult.installFailed);
  });

  group('Linux downloader native routing to platform handoff', () {
    late Directory temporaryDirectory;
    late _DownloadServer origin;
    late _DownloadServer proxy;
    late List<String> pathCalls;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'xb-downloader-routing-',
      );
      addTearDown(() async {
        await temporaryDirectory.delete(recursive: true);
      });
      origin = await _DownloadServer.start(_originBytes);
      addTearDown(origin.close);
      proxy = await _DownloadServer.start(_proxyBytes);
      addTearDown(proxy.close);
      pathCalls = [];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _pathProviderChannel,
        (call) async {
          pathCalls.add(call.method);
          if (call.method == 'getTemporaryDirectory') {
            return temporaryDirectory.path;
          }
          throw MissingPluginException('Unexpected method ${call.method}');
        },
      );
      addTearDown(() {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          _pathProviderChannel,
          null,
        );
      });
    });

    Future<void> verifyDownload({required bool useProxy}) async {
      final resolved = <Uri>[];
      var receivedBytes = 0;
      var totalBytes = 0;
      final target = origin.uri;

      // Scoped override replaces Flutter's synthetic HTTP 400 client with real
      // native sockets for this call without changing global HTTP overrides.
      final result = await HttpOverrides.runWithHttpOverrides(
        () => XbApkDownloader.downloadAndInstall(
          urls: [target.toString()],
          onProgress: (received, total) {
            receivedBytes = received;
            totalBytes = total;
          },
        ),
        _RealHttpOverrides((uri) {
          resolved.add(uri);
          return useProxy ? proxy.pac : 'DIRECT';
        }),
      );

      expect(result, DownloadResult.installFailed);
      expect(pathCalls, ['getTemporaryDirectory']);
      expect(resolved, contains(target));
      expect(proxy.requests, useProxy ? [target] : isEmpty);
      expect(origin.requests, useProxy ? isEmpty : hasLength(1));
      if (!useProxy) {
        expect(origin.requests.single.path, target.path);
      }
      final expectedLength = useProxy
          ? _proxyBytes.length
          : _originBytes.length;
      expect(receivedBytes, expectedLength);
      expect(totalBytes, expectedLength);
      final updateDirectory = Directory('${temporaryDirectory.path}/update');
      expect(await updateDirectory.exists(), isTrue);
      expect(await updateDirectory.list().toList(), isEmpty);
    }

    test('blocked update directory is a storage error before any HTTP request', () async {
      final obstruction = File('${temporaryDirectory.path}/update');
      await obstruction.writeAsString('not a directory');
      final result = await XbApkDownloader.downloadAndInstall(
        urls: [origin.uri.toString(), proxy.uri.toString()],
        onProgress: (_, _) => fail('download must not start'),
      );
      expect(result, DownloadResult.storageError);
      expect(origin.requests, isEmpty);
      expect(proxy.requests, isEmpty);
      expect(await obstruction.readAsString(), 'not a directory');
      await obstruction.delete();
      pathCalls.clear();
      await verifyDownload(useProxy: false);
    });

    test('Dio-wrapped local file failure stops the mirror loop and releases the gate', () async {
      final result = await HttpOverrides.runWithHttpOverrides(
        () => XbApkDownloader.downloadAndInstall(
          urls: [origin.uri.toString(), proxy.uri.toString()],
          onProgress: (_, _) => throw const FileSystemException('fixture full disk'),
        ),
        _RealHttpOverrides((_) => 'DIRECT'),
      );
      expect(result, DownloadResult.storageError);
      expect(origin.requests, hasLength(1));
      expect(proxy.requests, isEmpty);
      expect(await Directory('${temporaryDirectory.path}/update').list().toList(), isEmpty);
      origin.requests.clear();
      pathCalls.clear();
      await verifyDownload(useProxy: false);
    });

    Future<FakeSentryRuntime> recordFailures() async {
      SentryBootstrap.resetForTest();
      final runtime = FakeSentryRuntime();
      SentryBootstrap.setRuntimeForTest(runtime);
      addTearDown(() async {
        await SentryBootstrap.setUserOptOut(true);
        SentryBootstrap.resetForTest();
      });
      await SentryBootstrap.installEarly(dsn: 'https://x@sentry.invalid/1', release: 'fixture');
      return runtime;
    }

    for (final (first, second, result) in [
      (503, 503, DownloadResult.httpError),
      (404, 503, DownloadResult.httpError),
      (204, 204, DownloadResult.invalidResponse),
      (204, 503, DownloadResult.mixedSourceError),
    ]) {
      test('HTTP $first then $second reports one summary with per-source counts', () async {
        final runtime = await recordFailures();
        origin.statusCode = first;
        proxy.statusCode = second;
        final actual = await HttpOverrides.runWithHttpOverrides(
          () => XbApkDownloader.downloadAndInstall(
            urls: [origin.uri.toString(), proxy.uri.toString()],
            onProgress: (_, _) {},
          ),
          _RealHttpOverrides((_) => 'DIRECT'),
        );
        expect(actual, result);
        expect(origin.requests, hasLength(1));
        expect(proxy.requests, hasLength(1));
        final failure = runtime.errors.single.error as UpdateSourceFailures;
        expect(failure.context['network_count'], 0);
        expect(failure.context['invalid_response_count'], [first, second].where((n) => n == 204).length);
        expect(failure.context['http_count'], [first, second].where((n) => n >= 400).length);
        if (first == 503) expect(failure.context['http_statuses'], {'503': 2});
        expect(failure.toString(), isNot(contains('127.0.0.1')));
      });
    }

    test('connection refusal stays a network error, not an HTTP response', () async {
      final runtime = await recordFailures();
      final url = origin.uri.toString();
      await origin.close();
      final result = await HttpOverrides.runWithHttpOverrides(
        () => XbApkDownloader.downloadAndInstall(urls: [url], onProgress: (_, _) {}),
        _RealHttpOverrides((_) => 'DIRECT'),
      );
      expect(result, DownloadResult.networkError);
      final failure = runtime.errors.single.error as UpdateSourceFailures;
      expect(failure.network, 1);
      expect(failure.statuses, isEmpty);
    });

    for (final body in ['Bad Gateway', '{"error":"rate limited"}']) {
      test('HTTP 200 document is rejected before platform handoff: $body', () async {
        final runtime = await recordFailures();
        final bad = await _DownloadServer.start(body.codeUnits);
        addTearDown(bad.close);
        final result = await HttpOverrides.runWithHttpOverrides(
          () => XbApkDownloader.downloadAndInstall(
            urls: [bad.uri.toString()], onProgress: (_, _) {},
          ),
          _RealHttpOverrides((_) => 'DIRECT'),
        );
        expect(result, DownloadResult.invalidResponse);
        expect((runtime.errors.single.error as UpdateSourceFailures).invalidResponse, 1);
      });
    }

    test('Dio-wrapped unexpected exception preserves its cause and is not retried as a bad mirror', () async {
      final runtime = await recordFailures();
      final error = StateError('unexpected progress callback failure');
      final result = await HttpOverrides.runWithHttpOverrides(
        () => XbApkDownloader.downloadAndInstall(
          urls: [origin.uri.toString(), proxy.uri.toString()],
          onProgress: (received, _) { if (received > 0) throw error; },
        ),
        _RealHttpOverrides((_) => 'DIRECT'),
      );
      expect(runtime.errors.single.error, same(error));
      expect(error.stackTrace, isNotNull);
      expect(runtime.errors.single.stackTrace, same(error.stackTrace));
      expect(proxy.requests, isEmpty);
      expect(result, DownloadResult.unexpectedError);
    });

    for (final (problem, bytes) in [
      ('wrong CPU', appImageFixture(_machine == 62 ? 183 : 62)),
      ('truncated after SquashFS superblock', _originBytes.sublist(0, appImagePayloadOffset + 96)),
    ]) {
      test('$problem AppImage cannot reach handoff and retries the next mirror', () async {
        final runtime = await recordFailures();
        final bad = await _DownloadServer.start(bytes);
        addTearDown(bad.close);
        final result = await HttpOverrides.runWithHttpOverrides(
          () => XbApkDownloader.downloadAndInstall(
            urls: [bad.uri.toString(), origin.uri.toString()],
            onProgress: (_, _) {},
          ),
          _RealHttpOverrides((_) => 'DIRECT'),
        );
        expect(bad.requests, hasLength(1));
        expect(origin.requests, hasLength(1));
        expect(result, DownloadResult.installFailed); // Linux handoff omitted.
        expect(runtime.errors, isEmpty);
      });
    }

    test('a lone truncated AppImage is an invalid response', () async {
      final runtime = await recordFailures();
      final bad = await _DownloadServer.start(_originBytes.sublist(0, _originBytes.length - 1));
      addTearDown(bad.close);
      final result = await HttpOverrides.runWithHttpOverrides(
        () => XbApkDownloader.downloadAndInstall(
          urls: [bad.uri.toString()],
          onProgress: (_, _) {},
        ),
        _RealHttpOverrides((_) => 'DIRECT'),
      );
      expect(bad.requests, hasLength(1));
      expect(result, DownloadResult.invalidResponse);
      expect((runtime.errors.single.error as UpdateSourceFailures).invalidResponse, 1);
      expect(await Directory('${temporaryDirectory.path}/update').list().toList(), isEmpty);
    });

    test('wrong container retries another mirror without raising a false alert', () async {
      final runtime = await recordFailures();
      final bad = await _DownloadServer.start('Bad Gateway'.codeUnits);
      addTearDown(bad.close);
      final result = await HttpOverrides.runWithHttpOverrides(
        () => XbApkDownloader.downloadAndInstall(
          urls: [bad.uri.toString(), origin.uri.toString()],
          onProgress: (_, _) {},
        ),
        _RealHttpOverrides((_) => 'DIRECT'),
      );
      expect(bad.requests, hasLength(1));
      expect(origin.requests, hasLength(1));
      expect(result, DownloadResult.installFailed); // Deliberately no Linux handoff.
      expect(runtime.errors, isEmpty);
    });

    test('HTTP 503 still falls back to the second mirror', () async {
      final runtime = await recordFailures();
      origin.statusCode = HttpStatus.serviceUnavailable;
      final result = await HttpOverrides.runWithHttpOverrides(
        () => XbApkDownloader.downloadAndInstall(
          urls: [origin.uri.toString(), proxy.uri.toString()],
          onProgress: (_, _) {},
        ),
        _RealHttpOverrides((_) => 'DIRECT'),
      );
      expect(origin.requests, hasLength(1));
      expect(proxy.requests, hasLength(1));
      expect(result, DownloadResult.installFailed); // Linux handoff deliberately omitted.
      expect(runtime.errors, isEmpty);
    });

    test(
      'HTTP failure and cancellation do not reach installation; retry recovers',
      () async {
        final runtime = await recordFailures();
        origin.statusCode = HttpStatus.serviceUnavailable;
        final failed = await HttpOverrides.runWithHttpOverrides(
          () => XbApkDownloader.downloadAndInstall(
            urls: [origin.uri.toString()],
            onProgress: (_, _) {},
          ),
          _RealHttpOverrides((_) => 'DIRECT'),
        );
        expect(failed, DownloadResult.httpError);
        expect(runtime.errors, hasLength(1));
        origin.statusCode = HttpStatus.ok;
        final cancellation = CancelToken();
        final cancelled = await HttpOverrides.runWithHttpOverrides(
          () => XbApkDownloader.downloadAndInstall(
            urls: [origin.uri.toString()],
            cancelToken: cancellation,
            onProgress: (_, _) => cancellation.cancel(),
          ),
          _RealHttpOverrides((_) => 'DIRECT'),
        );
        expect(cancelled, DownloadResult.networkError);
        expect(runtime.errors, hasLength(1), reason: 'cancel must not emit another event');
        // Failed downloads release the shared gate and remove their task files.
        origin.requests.clear();
        pathCalls.clear();
        await verifyDownload(useProxy: false);
      },
    );

    test(
      'production downloader inherits the global proxy for real download I/O',
      () async {
        await verifyDownload(useProxy: true);
      },
    );

    test(
      'DIRECT downloads from origin and cleans the file after unavailable platform handoff',
      () async {
        await verifyDownload(useProxy: false);
      },
    );
  }, skip: !Platform.isLinux);
}

class _RealHttpOverrides extends HttpOverrides {
  _RealHttpOverrides(this.resolve);

  final String Function(Uri) resolve;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = resolve;
}

class _DownloadServer {
  _DownloadServer(this.server);

  final HttpServer server;
  final requests = <Uri>[];
  int statusCode = HttpStatus.ok;

  Uri get uri => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: server.port,
    path: '/update.AppImage',
  );

  String get pac => 'PROXY 127.0.0.1:${server.port}';

  static Future<_DownloadServer> start(List<int> bytes) async {
    final local = _DownloadServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    local.server.listen((request) async {
      local.requests.add(request.uri);
      await request.drain<void>();
      request.response.statusCode = local.statusCode;
      if (local.statusCode != HttpStatus.noContent) {
        request.response
          ..contentLength = bytes.length
          ..add(bytes);
      }
      await request.response.close();
    });
    return local;
  }

  Future<void> close() => server.close(force: true);
}
