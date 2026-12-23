import 'dart:async';
import 'dart:io';

import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/services/official_site_race.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const page = '<!doctype html><html><head>'
      '<meta name="site-release" content="973be4e71729e4dc">'
      '<meta name="site-base-path" content="/"></head><body><div id="app"></div></body></html>';
  late HttpServer server;
  late String origin;
  final hits = <String>[];
  final credentials = <String?>[];
  late Completer<void> slow;
  late Completer<void> started;
  setUp(() async {
    hits.clear();
    credentials.clear();
    slow = Completer<void>();
    started = Completer<void>();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      await request.drain<void>();
      hits.add(request.uri.toString());
      credentials.add(request.headers.value('authorization'));
      credentials.add(request.headers.value('cookie'));
      final response = request.response;
      response.headers.contentType = ContentType.html;
      if (request.uri.path.startsWith('/slow')) {
        if (!started.isCompleted) started.complete();
        await slow.future;
      }
      switch (request.uri.path) {
        case '/maintenance':
          response.write('<html><head><title>服务维护中</title></head><body>稍后再试</body></html>');
          await response.close();
          if (!started.isCompleted) started.complete();
          return;
        case '/fake':
          response.write('<html><head><!-- $page --></head><body>Unavailable</body></html>');
          await response.close();
          return;
        case '/over-limit':
          response.write('<!--${' ' * 65536}-->$page');
          await response.close();
          return;
        case '/branded-maintenance':
          response.write(page.replaceFirst('<head>', '<head><title>服务维护中</title>'));
          await response.close();
          return;
        case '/late-challenge':
          response.bufferOutput = false;
          response.write('<html><head><title>Waiting</title>${' ' * 1300}');
          await response.flush();
          response.write('cf-chl-</head></html>');
          await response.close();
          return;
        case '/stream':
        case '/legacy':
        case '/split':
          response.bufferOutput = false;
          final prefix = switch (request.uri.path) {
            '/legacy' => '<html><head><meta name="site-base-path" content="/"></head><body><div id="app">',
            '/split' => '<html><head>${' ' * 1400}<meta content="1234567890abcdef" name="xboard-release"><meta name="site-base-',
            _ => '<html><head><meta name="site-release" content="973be4e71729e4dc"><meta name="site-base-path" content="/">',
          };
          response.write(prefix);
          await response.flush();
          if (request.uri.path == '/split') {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            response.write('path" content="/">');
            await response.flush();
          }
          await slow.future;
          await response.close();
          return;
        case '/redirect':
          response.statusCode = 302;
          response.headers.set('location', '$origin/unlisted');
        case '/error':
          response.statusCode = 503;
        case '/challenge':
          response.headers.set('cf-mitigated', 'challenge');
        case '/json':
          response.headers.contentType = ContentType.json;
        case '/daishu/':
          await started.future;
      }
      response.write(request.uri.path == '/invalid' ? 'not a website' : page);
      await response.close();
    });
  });
  tearDown(() async {
    if (!slow.isCompleted) slow.complete();
    await server.close(force: true);
  });
  XbOfficialSite site(String path) => XbOfficialSite(
    region: XbSiteRegion.china, name: path, base: Uri.parse('$origin$path'),
  );

  test('parallel first valid page wins before blocked peer; no credentials or duplicate dispatch', () async {
    final race = OfficialSiteRace();
    final live = site('/daishu/');
    final counts = <(int, int)>[];
    final result = await race.run(
      [site('/slow'), live, live], current: () => true,
      progress: (done, total) => counts.add((done, total)),
    ).timeout(const Duration(seconds: 2));
    expect(result, same(live));
    expect(hits, unorderedEquals(['/slow', '/daishu/']));
    expect(credentials, everyElement(isNull));
    expect(counts, [(0, 2), (1, 2)]);
    slow.complete();
    await pumpEventQueue();
    expect(counts, hasLength(2));
  });

  test('reject error pages, redirection, challenge and non-html', () async {
    const invalid = [
      '/error', '/redirect', '/invalid', '/json', '/challenge', '/maintenance',
      '/late-challenge', '/fake', '/over-limit', '/branded-maintenance',
    ];
    final result = await OfficialSiteRace().run(invalid.map(site).toList(),
        current: () => true, progress: (_, _) {});
    expect(result, isNull);
    expect(hits, unorderedEquals(invalid));
  });

  test('a fast 200 maintenance page cannot beat a valid site', () async {
    final winner = await OfficialSiteRace().run([site('/maintenance'), site('/daishu/')],
        current: () => true, progress: (_, _) {});
    expect(winner?.name, '/daishu/');
  });

  for (final path in ['/stream', '/split', '/legacy']) {
    test('recognizes $path without waiting for the response to close', () async {
      final winner = await OfficialSiteRace(timeout: const Duration(seconds: 1)).run(
        [site(path)], current: () => true, progress: (_, _) {},
      );
      expect(slow.isCompleted, isFalse);
      expect(winner?.name, path);
    });
  }

  test('all blocked requests share the same deadline', () async {
    final race = OfficialSiteRace(timeout: const Duration(milliseconds: 150));
    expect(OfficialSiteRace().timeout, const Duration(seconds: 5));
    expect(await race.run([site('/slow'), site('/slow2')], current: () => true,
        progress: (_, _) {}).timeout(const Duration(seconds: 2)), isNull);
    expect(hits, unorderedEquals(['/slow', '/slow2']));
  });

  test('cancel stops in-flight requests and ignores late responses', () async {
    final race = OfficialSiteRace();
    final result = race.run([site('/slow')], current: () => true, progress: (_, _) {});
    await started.future.timeout(const Duration(seconds: 2));
    race.cancel();
    expect(await result, isNull);
    slow.complete();
    await pumpEventQueue();
  });
}
