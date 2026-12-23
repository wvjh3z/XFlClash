import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html;

import '../config/xboard_user_agent.dart';
import '../models/xb_invite.dart';

/// One tap, one anonymous client. No SDK headers, credentials, redirects or
/// pooled connections from a previous network. Closing it cancels all losers.
class OfficialSiteRace {
  OfficialSiteRace({this.timeout = const Duration(seconds: 5)});

  final Duration timeout;
  final _result = Completer<XbOfficialSite?>();
  HttpClient? _client;
  Timer? _deadline;

  void _finish(XbOfficialSite? winner) {
    if (_result.isCompleted) return;
    _deadline?.cancel();
    _client?.close(force: true);
    _result.complete(winner);
  }

  void cancel() => _finish(null);

  Future<XbOfficialSite?> run(
    List<XbOfficialSite> sites, {
    required bool Function() current,
    required void Function(int done, int total) progress,
  }) {
    if (_client != null || _result.isCompleted) return _result.future;
    final seen = <Uri>{};
    final candidates = sites.where((site) => seen.add(site.base)).toList();
    if (candidates.isEmpty || !current()) {
      cancel();
      return _result.future;
    }
    final clock = Stopwatch()..start();
    final client = _client = HttpClient()
      ..badCertificateCallback = null
      ..connectionTimeout = timeout
      ..userAgent = XboardUserAgent.current;
    _deadline = Timer(timeout, cancel);
    var done = 0;
    progress(done, candidates.length);

    Future<void> check(XbOfficialSite site) async {
      var valid = false;
      try {
        valid = await _probe(client, site.base).timeout(timeout);
      } catch (_) {
        // A failed site cannot abort another candidate or expose its URL.
      }
      if (_result.isCompleted) return;
      if (!current() || clock.elapsed >= timeout) {
        cancel();
        return;
      }
      progress(++done, candidates.length);
      if (valid || done == candidates.length) _finish(valid ? site : null);
    }

    for (final site in candidates) {
      if (_result.isCompleted) break;
      unawaited(check(site));
    }
    return _result.future;
  }

  Future<bool> _probe(HttpClient client, Uri uri) async {
    if ((!uri.isScheme('https') && !uri.isScheme('http')) ||
        uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      return false;
    }
    final request = await client.getUrl(uri);
    if (_result.isCompleted) {
      request.abort();
      return false;
    }
    request
      ..followRedirects = false
      ..persistentConnection = false;
    request.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml');
    final response = await request.close();
    final stream = StreamIterator<List<int>>(response);
    try {
      final type = response.headers.contentType?.mimeType;
      if (response.statusCode != 200 ||
          (type != 'text/html' && type != 'application/xhtml+xml') ||
          response.headers.value('cf-mitigated') == 'challenge') {
        return false;
      }
      final prefix = _OfficialSitePrefix();
      while (await stream.moveNext()) {
        final verdict = prefix.add(stream.current);
        if (verdict != null) return verdict;
      }
      return false;
    } finally {
      await stream.cancel();
    }
  }
}

/// Read only the bounded HTML prefix, never execute page scripts. Parse when
/// a relevant tag closes, including tags split across transport chunks.
class _OfficialSitePrefix {
  static const _limit = 64 * 1024;
  static final _release = RegExp(r'^[0-9a-f]{16}$');
  static final _interstitial = RegExp(
    r'cf-chl-|just a moment\.\.\.|<title[^>]*>[^<]*(?:maintenance|维护中|维护通知|暂停服务|服务不可用)',
    caseSensitive: false,
  );
  final _bytes = <int>[];
  int _tag = -1;
  bool _base = false;
  bool _app = false;

  bool? add(List<int> chunk) {
    var changed = false;
    for (final byte in chunk) {
      if (_bytes.length == _limit) break;
      if (byte == 60) _tag = _bytes.length; // <
      _bytes.add(byte);
      if (byte != 62 || _tag < 0) continue; // >
      final tag = String.fromCharCodes(_bytes, _tag).toLowerCase();
      _tag = -1;
      if (tag.startsWith('<meta')) {
        if (tag.contains('site-base-path')) _base = changed = true;
        if (tag.contains('site-release') || tag.contains('xboard-release')) _app = changed = true;
      } else if (tag.startsWith('<div') && tag.contains('app')) {
        _app = changed = true;
      }
    }
    if (changed && _base && _app) {
      final source = utf8.decode(_bytes, allowMalformed: true);
      if (_interstitial.hasMatch(source)) return false;
      // Check real elements: marker strings in comments or scripts do not count.
      final page = html.parse(source);
      final head = page.head;
      final base = head?.querySelector('meta[name="site-base-path"]')?.attributes['content'];
      final release = head?.querySelector('meta[name="site-release"],meta[name="xboard-release"]')
          ?.attributes['content'];
      if (base != null && base.startsWith('/') && base.endsWith('/') && !base.contains('//') &&
          (_release.hasMatch(release ?? '') || page.querySelector('div#app') != null)) {
        return true;
      }
    }
    return _bytes.length == _limit ? false : null;
  }
}
