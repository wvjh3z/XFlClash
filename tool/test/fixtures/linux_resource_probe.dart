import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Service;
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/painting.dart' show PaintingBinding;

// glibc <malloc.h>: struct mallinfo2 contains ten consecutive size_t fields.
// Only queried on the verified Linux x64 ABI and when explicitly diagnosing.
final class _Mallinfo2 extends Struct {
  @Array(10)
  external Array<UintPtr> fields;

  static Map<String, int> read() {
    final lib = DynamicLibrary.process();
    if (Abi.current() != Abi.linuxX64 ||
        !lib.providesSymbol('gnu_get_libc_version') ||
        !lib.providesSymbol('mallinfo2')) {
      return {};
    }
    final info = lib
        .lookupFunction<_Mallinfo2 Function(), _Mallinfo2 Function()>(
          'mallinfo2',
        )();
    return {
      'glibcArenaBytes': info.fields[0], // arena
      'glibcMappedBytes': info.fields[4], // hblkhd
      'glibcAllocatedBytes': info.fields[7], // uordblks
      'glibcFreeBytes': info.fields[8], // fordblks
    };
  }
}

/// The test binding normally blocks HTTP. Only the local VM and synthetic
/// loopback fixture are allowed here, never a system proxy or panel endpoint.
class LoopbackHttp extends HttpOverrides {
  LifetimeChecks? checks;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    checks?.watch('httpClient', client);
    client.findProxy = (uri) {
      if (InternetAddress.tryParse(uri.host)?.isLoopback != true) {
        throw StateError('Resource probe requires a loopback address');
      }
      return 'DIRECT';
    };
    return client;
  }
}

/// Keep only weak references. A retained instance is actionable, unlike a
/// high RSS watermark from the allocator or the debug engine's shader cache.
class LifetimeChecks {
  final _refs = <String, List<WeakReference<Object>>>{};

  void watch(String label, Object value) =>
      (_refs[label] ??= []).add(WeakReference(value));

  Map<String, int> survivors(int cycles) {
    final counts = <String, int>{};
    for (final entry in _refs.entries) {
      if (entry.value.length < cycles) {
        throw StateError('Incomplete lifetime sample: ${entry.key}');
      }
      counts[entry.key] = entry.value.where((r) => r.target != null).length;
    }
    return counts;
  }
}

class LinuxResourceProbe {
  LinuxResourceProbe._(this._uri, this._id);

  final Uri _uri;
  final String _id;
  final _client = HttpClient();

  static Future<LinuxResourceProbe> connect() async {
    final uri = (await Service.getInfo()).serverUri;
    final id = Service.getIsolateId(Isolate.current);
    if (uri == null ||
        uri.scheme != 'http' ||
        InternetAddress.tryParse(uri.host)?.isLoopback != true ||
        id == null) {
      throw StateError('Use flutter_check.py --enable-vmservice on Linux');
    }
    return LinuxResourceProbe._(uri, id);
  }

  void close() => _client.close(force: true);

  Future<Map<String, dynamic>> _rpc(
    String method, [
    Map<String, String>? params,
  ]) async {
    try {
      final url = _uri.resolve(method).replace(queryParameters: params);
      final request = await _client.getUrl(url);
      request.followRedirects = false;
      final response = await request.close();
      if (response.statusCode != 200) throw const HttpException('RPC failed');
      final json =
          jsonDecode(await response.transform(utf8.decoder).join()) as Map;
      return json['result'] as Map<String, dynamic>;
    } catch (error) {
      // Transport exceptions can include the VM's private service URI.
      throw StateError('Local VM $method failed (${error.runtimeType})');
    }
  }

  int? _lastGc;
  Future<Map<String, int>> _collect({bool diagnose = false}) async {
    final result = await _rpc('getAllocationProfile', {
      'isolateId': _id,
      'gc': 'true',
    }).timeout(const Duration(seconds: 15));
    final gc = int.tryParse('${result['dateLastServiceGC']}');
    if (gc == null || gc == _lastGc) throw StateError('No fresh VM GC sample');
    _lastGc = gc;
    final memory = result['memoryUsage'] as Map;
    return {
      'heapBytes': memory['heapUsage'] as int,
      'externalBytes': memory['externalUsage'] as int,
      if (diagnose) ...{
        'heapCapacityBytes': memory['heapCapacity'] as int,
        // A subset of the managed heap, not an additional RSS component.
        'codeAndMetadataBytes': (result['members'] as List)
            .where(
              (m) => const {
                'Code',
                'Instructions',
                'ObjectPool',
                'CodeSourceMap',
                'PcDescriptors',
                'CompressedStackMaps',
              }.contains(m['class']['name']),
            )
            .fold<int>(0, (total, m) => total + (m['bytesCurrent'] as int)),
      },
    };
  }

  // Use only known counters. The unfiltered VM response includes file paths.
  Future<Map<String, int>> _breakdown() async {
    final result = await _rpc(
      'getProcessMemoryUsage',
    ).timeout(const Duration(seconds: 10));
    final root = result['root'] as Map;
    final vm = (root['children'] as List).singleWhere(
      (m) => m['name'] == 'Dart VM',
    );
    final parts = <String, int>{
      for (final m in vm['children'] as List)
        m['name'] as String: m['size'] as int,
    };
    final smaps = File('/proc/self/smaps_rollup').readAsStringSync();
    int bytes(String field) {
      final match = RegExp(
        '^$field: +([0-9]+) kB',
        multiLine: true,
      ).firstMatch(smaps);
      if (match == null) throw StateError('Missing $field in smaps_rollup');
      return int.parse(match[1]!) * 1024;
    }

    final images = PaintingBinding.instance.imageCache;
    return {
      'imageCacheBytes': images.currentSizeBytes,
      'liveImages': images.liveImageCount,
      'vmBytes': vm['size'] as int,
      if (parts['IsolateGroup main'] case final int bytes) 'vmMainBytes': bytes,
      if (parts['IsolateGroup vm-service'] case final int bytes)
        'vmServiceBytes': bytes,
      if (parts['Page Cache'] case final int bytes) 'vmPageCacheBytes': bytes,
      'anonymousBytes': bytes('Anonymous'),
      'filePssBytes': bytes('Pss_File'),
    };
  }

  /// Diagnostic only. Runs once in this disposable Linux test process after
  /// all measurements. Does not adjust any baseline or pass/fail decision.
  static Map<String, int> trimAtEnd() {
    final library = DynamicLibrary.process();
    if (!library.providesSymbol('malloc_trim')) return {};
    final trim = library
        .lookupFunction<Int32 Function(UintPtr), int Function(int)>(
          'malloc_trim',
        );
    final before = ProcessInfo.currentRss;
    final result = trim(0);
    final after = ProcessInfo.currentRss;
    return {'beforeBytes': before, 'afterBytes': after, 'trimResult': result};
  }

  Future<Map<String, int>> sample(
    Directory scratch, {
    bool diagnose = false,
  }) async {
    final beforeGc = ProcessInfo.currentRss;
    // Let finalizers and asynchronous database worker shutdown run between
    // collections. Use the VM's GC snapshot, not the decoded profile size.
    await _collect();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final memory = await _collect(diagnose: diagnose);
    final vm = await _rpc('getVM').timeout(const Duration(seconds: 10));
    final rss = ProcessInfo.currentRss;
    final allocator = diagnose ? _Mallinfo2.read() : const <String, int>{};
    final details = diagnose ? await _breakdown() : const <String, int>{};
    final targets = <String>[];
    for (final fd in Directory('/proc/self/fd').listSync(followLinks: false)) {
      try {
        targets.add(Link(fd.path).targetSync());
      } on FileSystemException catch (error) {
        // The directory enumeration itself opens and closes one descriptor.
        if (error.osError?.errorCode != 2) rethrow;
      }
    }
    final tasks = Directory('/proc/self/task').listSync();
    final children = <String>{};
    for (final task in tasks) {
      try {
        final text = File('${task.path}/children').readAsStringSync();
        children.addAll(text.split(RegExp(r'\s+')).where((s) => s.isNotEmpty));
      } on FileSystemException catch (error) {
        if (error.osError?.errorCode != 2) rethrow;
      }
    }
    final root = '${scratch.resolveSymbolicLinksSync()}/';
    return {
      ...memory,
      'rssBytes': rss,
      if (diagnose) 'beforeSamplingRssBytes': beforeGc,
      ...allocator,
      ...details,
      'isolates': (vm['isolates'] as List).length,
      'fds': targets.length,
      'sockets': targets.where((s) => s.startsWith('socket:[')).length,
      'openFixtureFiles': targets.where((s) => s.startsWith(root)).length,
      'threads': tasks.length,
      'children': children.length,
    };
  }
}
