import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/xboard/services/exit_ip_probe.dart';
import 'package:flutter_test/flutter_test.dart';

class _Requests implements HttpClientAdapter {
  _Requests({this.expected = 8});
  final int expected;
  final pending = <String, Completer<ResponseBody>>{};
  final cancelled = <String>{};
  int closed = 0;
  final ready = Completer<void>();
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? body,
    Future<void>? cancel,
  ) {
    final c = Completer<ResponseBody>();
    pending[options.uri.toString()] = c;
    if (pending.length == expected && !ready.isCompleted) ready.complete();
    cancel?.then((_) => cancelled.add(options.uri.toString()));
    return c.future;
  }

  void answer(String url, Object body, {int status = 200}) {
    pending[url]!.complete(ResponseBody.fromString(jsonEncode(body), status));
  }

  @override
  void close({bool force = false}) {
    closed++;
  }
}

class _Policy extends HttpOverrides {
  String proxy = 'DIRECT';
  bool allow = false;
  int clients = 0;
  int certificateDecisions = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    final client = super.createHttpClient(context);
    client.findProxy = (_) => proxy;
    client.badCertificateCallback = (_, _, _) {
      certificateDecisions++;
      return allow;
    };
    return client;
  }
}

void main() {
  test('Cloudflare trace accepts IPv6 after an invalid JSON address', () async {
    final transport = _Requests();
    final probe = XbExitIpProbe(dio: Dio()..httpClientAdapter = transport);
    final answer = probe.run();
    await transport.ready.future.timeout(const Duration(seconds: 2));
    transport.answer('https://ipwho.is', {'ip': 'invalid', 'country_code': 'CN'});
    await Future<void>.delayed(Duration.zero);
    expect(transport.closed, 0);
    transport.pending['https://www.cloudflare.com/cdn-cgi/trace']!.complete(
      ResponseBody.fromString('fl=abc\r\nip= 2001:db8::1 \r\nloc=hk\r\n', 200),
    );
    for (final request in transport.pending.values) {
      if (!request.isCompleted) request.complete(ResponseBody.fromString('', 503));
    }
    final result = await answer;
    expect(result?.ip, '2001:db8::1');
    expect(result?.countryCode, 'HK');
    expect(transport.closed, 1);
  });

  for (final cancel in [false, true]) {
    test('early IPv6 cannot beat later IPv4 or survive cancellation: $cancel', () async {
      final transport = _Requests();
      final probe = XbExitIpProbe(dio: Dio()..httpClientAdapter = transport);
      final answer = probe.run();
      await transport.ready.future;
      transport.answer('https://ipwho.is', {'ip': '2001:db8::1', 'country_code': 'HK'});
      await Future<void>.delayed(Duration.zero);
      expect(transport.closed, 0);
      if (cancel) probe.cancel();
      transport.answer('https://api.myip.com', {'ip': '203.0.113.7', 'cc': 'JP'});
      final winner = await answer;
      expect(winner?.ip, cancel ? isNull : '203.0.113.7');
      expect(winner?.countryCode, cancel ? isNull : 'JP');
      expect(transport.closed, 1);
    });
  }

  testWidgets('IPv6 fallback waits only for the existing round deadline', (tester) async {
    final requests = _Requests(expected: 2);
    final probe = XbExitIpProbe(
      dio: Dio()..httpClientAdapter = requests,
      sources: xbHomeExitIpSources.take(2).toList(),
    );
    final result = probe.run();
    for (var i = 0; i < 20 && !requests.ready.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(requests.ready.isCompleted, isTrue);
    requests.answer('https://ipwho.is', {'ip': '2001:db8::2', 'country_code': 'HK'});
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(seconds: 9));
    expect(requests.closed, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(requests.closed, 1);
    expect((await result)?.ip, '2001:db8::2');
  });

  test('a region-only round can finish on the first valid IPv6', () async {
    final requests = _Requests(expected: 7);
    final probe = XbExitIpProbe(
      dio: Dio()..httpClientAdapter = requests,
      sources: xbLegacyExitIpSources,
      preferIpv4: false,
    );
    final result = probe.run();
    await requests.ready.future;
    requests.answer('https://ipwho.is', {'ip': '2001:db8::9', 'country_code': 'JP'});
    expect((await result.timeout(const Duration(seconds: 2)))?.countryCode, 'JP');
    expect(requests.closed, 1);
  });

  test('invalid JSON and trace IPs cannot win even with a country', () async {
    final transport = _Requests();
    final result = XbExitIpProbe(dio: Dio()..httpClientAdapter = transport).run();
    await transport.ready.future;
    for (final s in xbHomeExitIpSources) {
      if (s.trace) {
        transport.pending[s.url]!.complete(
          ResponseBody.fromString('ip=displayed-value\nloc=hk\n', 200),
        );
      } else {
        transport.answer(s.url, {s.ipKey: '999.0.0.1', s.countryKey: 'HK'});
      }
    }
    expect(await result, isNull);
  });

  test('update country probe ignores valid IP without country', () async {
    final requests = _Requests(expected: 7);
    final dio = Dio()..httpClientAdapter = requests;
    final probe = XbExitIpProbe(dio: dio, sources: xbLegacyExitIpSources);
    final result = probe.run();
    await requests.ready.future;
    requests.answer('https://ipwho.is', {'ip': '1.2.3.4'});
    requests.answer('https://ipinfo.io/json', {'ip': 'invalid', 'country': 'US'});
    requests.answer('https://api.myip.com', {'ip': '1.2.3.5', 'cc': 'CN'});
    expect((await result)?.countryCode, 'CN');
    expect(requests.closed, 1);
  });

  test('legacy source list, schema, IPv4/IPv6 and ten second defaults', () {
    expect(xbLegacyExitIpSources.map((s) => s.url), [
      'https://ipwho.is',
      'https://api.myip.com',
      'https://ipapi.co/json',
      'https://ident.me/json',
      'http://ip-api.com/json',
      'https://api.ip.sb/geoip',
      'https://ipinfo.io/json',
    ]);
    for (final source in xbLegacyExitIpSources) {
      for (final ip in ['203.0.113.2', '2001:db8::1']) {
        final parsed = source.parse({
          source.ipKey: ip,
          source.countryKey: 'hk',
        });
        expect(parsed?.ip, ip);
        expect(parsed?.countryCode, 'HK');
      }
      for (final ip in ['', '   ', null, 'host.test', '127.0.0.1:80', 'fe80::1%eth0']) {
        expect(
          source.parse({source.ipKey: ip, source.countryKey: 'CN'}),
          isNull,
        );
      }
    }
    final probe = XbExitIpProbe();
    expect(probe.timeout, const Duration(seconds: 10));
    probe.cancel();
  });

  test(
    'only seven JSON sources and Cloudflare start together; cancel losers',
    () async {
      final transport = _Requests();
      final probe = XbExitIpProbe(dio: Dio()..httpClientAdapter = transport);
      final future = probe.run();
      await transport.ready.future.timeout(const Duration(seconds: 10));
      expect(transport.pending.keys, unorderedEquals([
        for (final source in xbLegacyExitIpSources) source.url,
        'https://www.cloudflare.com/cdn-cgi/trace',
      ]));
      transport.answer(xbLegacyExitIpSources[0].url, {'country_code': 'CN'});
      transport.answer(xbLegacyExitIpSources[1].url, {
        'ip': '203.0.113.9',
        'cc': 'US',
      }, status: 403);
      transport.answer(xbLegacyExitIpSources[2].url, {
        'ip': '203.0.113.3',
        'country_code': 'JP',
      });
      expect((await future)?.ip, '203.0.113.3');
      await Future<void>.delayed(Duration.zero);
      expect(transport.closed, 1);
      expect(transport.cancelled, unorderedEquals(transport.pending.keys));
    },
  );

  test(
    'all failures and explicit cancellation settle without old results',
    () async {
      final transport = _Requests();
      final probe = XbExitIpProbe(dio: Dio()..httpClientAdapter = transport);
      final result = probe.run();
      await transport.ready.future.timeout(const Duration(seconds: 10));
      for (final s in xbHomeExitIpSources) {
        if (s.trace) {
          transport.pending[s.url]!.complete(ResponseBody.fromString('ip=203.0.113.1\n', 200));
        } else {
          transport.answer(s.url, {s.ipKey: '203.0.113.1', s.countryKey: ''});
        }
      }
      expect(await result, isNull);
      final stalled = _Requests();
      final pending = XbExitIpProbe(dio: Dio()..httpClientAdapter = stalled);
      final wait = pending.run();
      await stalled.ready.future.timeout(const Duration(seconds: 2));
      pending.cancel();
      expect(await wait.timeout(const Duration(milliseconds: 500)), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(stalled.closed, 1);
      expect(stalled.cancelled, unorderedEquals(stalled.pending.keys));
      expect(await pending.run(), isNull);
    },
  );

  test('malformed and oversized bodies cannot become an IP result', () async {
    for (final body in ['not json', jsonEncode('x' * (64 * 1024 + 1))]) {
      final transport = _Requests();
      final probe = XbExitIpProbe(dio: Dio()..httpClientAdapter = transport);
      final result = probe.run();
      await transport.ready.future.timeout(const Duration(seconds: 10));
      for (final pending in transport.pending.values) {
        pending.complete(ResponseBody.fromString(body, 200));
      }
      expect(await result, isNull);
      expect(transport.closed, 1);
    }
  });

  testWidgets('ten second deadline cancels unresponsive sources', (
    tester,
  ) async {
    final transport = _Requests();
    final probe = XbExitIpProbe(dio: Dio()..httpClientAdapter = transport);
    var settled = false;
    XbExitIpResult? answer;
    unawaited(
      probe.run().then((result) {
        answer = result;
        settled = true;
      }),
    );
    for (var i = 0; i < 20 && transport.pending.length < 8; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(transport.pending.length, 8);
    await tester.pump(const Duration(seconds: 9));
    expect(settled, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(settled, isTrue);
    expect(answer, isNull);
    expect(transport.closed, 1);
  });

  test(
    'new rounds inherit global proxy and return to DIRECT after disconnect',
    () async {
      final direct = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await direct.close(force: true);
        await proxy.close(force: true);
      });
      void respond(HttpRequest request, String ip) {
        request.response.write(jsonEncode({'ip': ip, 'cc': 'HK'}));
        unawaited(request.response.close());
      }

      direct.listen((r) => respond(r, '203.0.113.1'));
      proxy.listen((r) => respond(r, '203.0.113.2'));
      final source = XbExitIpSource(
        'http://127.0.0.1:${direct.port}/ip',
        'ip',
        'cc',
      );
      final policy = _Policy();
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(
          (await XbExitIpProbe(sources: [source]).run())?.ip,
          '203.0.113.1',
        );
        policy.proxy = 'PROXY 127.0.0.1:${proxy.port}';
        expect(
          (await XbExitIpProbe(sources: [source]).run())?.ip,
          '203.0.113.2',
        );
        policy.proxy = 'DIRECT';
        expect(
          (await XbExitIpProbe(sources: [source]).run())?.ip,
          '203.0.113.1',
        );
      }, policy);
      expect(policy.clients, 3);
    },
  );

  test(
    'global certificate rejection and trust both remain effective',
    () async {
      final context = SecurityContext()
        ..useCertificateChain('test/_fixtures/update_routing/localhost.crt')
        ..usePrivateKey('test/_fixtures/update_routing/localhost.key');
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response.write('{"ip":"203.0.113.4","cc":"HK"}');
        unawaited(request.response.close());
      }, onError: (Object _) {});
      final source = XbExitIpSource(
        'https://127.0.0.1:${server.port}/ip',
        'ip',
        'cc',
      );
      final policy = _Policy();
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(await XbExitIpProbe(sources: [source]).run(), isNull);
        policy.allow = true;
        expect(
          (await XbExitIpProbe(sources: [source]).run())?.ip,
          '203.0.113.4',
        );
      }, policy);
      expect(policy.certificateDecisions, greaterThanOrEqualTo(2));
    },
  );
}
