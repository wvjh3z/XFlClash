/// R4.6 — XboardSubscriptionService 文件化加密订阅：single-flight + force 队列 +
/// 拉密文→解密→putFileProfile + 候选 failOver + 错误分流 + logout/孤儿对账。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpServer, InternetAddress, ContentType;
import 'package:fl_clash/enum/enum.dart' show CoreStatus;
import 'package:fl_clash/providers/app.dart' show coreStatusProvider, initProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show CouldNotRollBackException;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' show RateLimitKind;
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' show XBoardSDK;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/services/subscription_triggers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:fl_clash/xboard/util/subscription_cache.dart';
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/xboard/config/bootstrap_constants.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/data/xboard_database.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/bootstrap_decryptor.dart';
import 'package:fl_clash/xboard/services/encrypted_subscription_service.dart';
import 'package:fl_clash/xboard/services/profile_sync_port.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/util/pii_mask.dart';

import '../../_fixtures/fake_token_storage.dart';
import '_bootstrap_crypto_helper.dart';

class _MockService extends Mock implements XboardService {}

class _HeldCache extends SubscriptionCache {
  final entered = Completer<void>();
  final gate = Completer<void>();

  @override
  Future<void> write(XbDomainSubscription sub, {
    required String? token, bool Function()? isSessionCurrent,
  }) async {
    entered.complete();
    await gate.future;
    await super.write(sub, token: token, isSessionCurrent: isSessionCurrent);
  }
}

class _ObservedLoginService extends XboardServiceImpl {
  _ObservedLoginService({required super.sdk, required super.subscriptionCache});
  final urlStarted = Completer<void>();

  @override
  Future<XbResult<String>> getSubscribeUrl() {
    final request = super.getSubscribeUrl();
    urlStarted.complete();
    return request;
  }
}

class _PausedTokenRead extends FakeTokenStorage {
  _PausedTokenRead() : super(initialToken: 'tokA');
  Completer<void>? nextRead;
  Completer<void>? readStarted;
  bool unavailable = false;
  int unavailableReads = 0;

  @override
  Future<String?> readToken() async {
    final gate = nextRead;
    nextRead = null;
    readStarted?.complete();
    readStarted = null;
    if (gate != null) await gate.future;
    if (unavailable) {
      unavailableReads++;
      throw StateError('fixture storage unavailable');
    }
    return super.readToken();
  }
}

class _CheckpointTokenStorage extends FakeTokenStorage {
  _CheckpointTokenStorage() : super(initialToken: 'tokA');
  int reads = 0;
  bool Function(int read)? fail;

  @override
  Future<String?> readToken() async {
    if (fail?.call(++reads) == true) throw StateError('fixture identity unavailable');
    return super.readToken();
  }
}

class _BlockedIndexDatabase extends XboardDatabase {
  _BlockedIndexDatabase() : super(NativeDatabase.memory());
  final indexStarted = Completer<void>();
  final indexGate = Completer<void>();

  @override
  Future<void> putIndex({
    required int profileId,
    required String flavorId,
    required String userIdHash,
  }) async {
    indexStarted.complete();
    await indexGate.future;
    await super.putIndex(
      profileId: profileId,
      flavorId: flavorId,
      userIdHash: userIdHash,
    );
  }
}

/// 内存 fake profile 端口（R4.6：putFileProfile 主路径）。
class _FakePort implements ProfileSyncPort {
  final Map<int, String> profiles = {};
  int _nextId = 100;
  int fileCalls = 0;
  bool failWrites = false;
  Object? writeError;
  Completer<void>? fileStarted;
  Completer<void>? fileGate;
  final Set<int> failingDeletes = {};
  Future<void> Function()? beforeDeleting;
  final List<int> deletedIds = [];
  @override
  int? selectedProfileId;
  final List<int> deactivatedIds = [];
  Future<void> Function(int id)? onDeactivate;

  ProfileRecoveryOwner? savedOwner, deletedOwner;

  @override
  Future<int> createAndPutProfile({
    required String url,
    required String label,
  }) async {
    final id = _nextId++;
    profiles[id] = url;
    return id;
  }

  @override
  Future<void> updateProfileUrl({
    required int profileId,
    required String url,
  }) async {
    profiles[profileId] = url;
  }

  @override
  Future<int> putFileProfile({
    required int? profileId,
    required Uint8List yamlBytes,
    required String label,
    bool Function()? isSessionCurrent,
    Future<void> Function(int profileId)? beforeWrite,
    ProfileRecoveryOwner? recoveryOwner,
  }) async {
    savedOwner = recoveryOwner;
    fileCalls++;
    final id = profileId ?? _nextId++;
    await beforeWrite?.call(id);
    fileStarted?.complete();
    if (fileGate != null) await fileGate!.future;
    if (isSessionCurrent?.call() == false) {
      throw const ProfileSyncCancelled();
    }
    if (writeError != null) {
      Error.throwWithStackTrace(writeError!, StackTrace.current);
    }
    if (failWrites) throw StateError('fixture write failure');
    profiles[id] = 'file:${yamlBytes.length}b';
    selectedProfileId = id;
    return id;
  }

  @override
  Future<void> deactivateProfile(int profileId) async {
    deactivatedIds.add(profileId);
    await onDeactivate?.call(profileId);
  }

  @override
  Future<void> deleteProfile(
    int profileId, {
    ProfileRecoveryOwner? recoveryOwner,
  }) async {
    deletedOwner = recoveryOwner;
    deletedIds.add(profileId);
    await beforeDeleting?.call();
    if (failingDeletes.contains(profileId)) throw StateError('delete failed');
    profiles.remove(profileId);
  }

  @override
  List<int> currentProfileIds() => profiles.keys.toList();

  @override
  Future<bool> hasWrittenProfile(int profileId) async =>
      probeProfile != null ? await probeProfile!(profileId) : profiles.containsKey(profileId);
  Future<bool> Function(int id)? probeProfile;
}

/// 可编程 dio adapter（按 host 返回 canned 密文 / 状态码 / 抛错）。
class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<String> hits = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) {
    hits.add(options.uri.host);
    return handler(options);
  }
}

const String _yaml = 'proxies: []\nproxy-groups: []\nrules: [MATCH,DIRECT]\n';

ResponseBody _plain(String body, {int code = 200}) => ResponseBody.fromString(
  body,
  code,
  headers: {
    Headers.contentTypeHeader: ['text/plain'],
  },
);

void main() {
  late _MockService service;
  late _FakePort port;
  late XboardDatabase db;
  late String cipher;

  setUpAll(() async {
    cipher = await encryptPayloadRaw(_yaml, aad: kEncryptedSubscriptionAad);
  });

  setUp(() {
    service = _MockService();
    port = _FakePort();
    db = XboardDatabase(NativeDatabase.memory());
    when(
      () => service.getSubscribeUrl(),
    ).thenAnswer((_) async => XbResult.success('https://orig.com/thunder/tok'));
  });

  tearDown(() => db.close());

  /// 用 stub adapter 构造真实 EncryptedSubscriptionService（testAesKey 解密）。
  EncryptedSubscriptionService encWith(_StubAdapter adapter) {
    final dio = Dio()..httpClientAdapter = adapter;
    return EncryptedSubscriptionService(
      decryptor: BootstrapDecryptor(aesKey: testAesKey),
      dio: dio,
    );
  }

  for (final readers in [0, 1, 3]) {
    test('login: $readers profile readers, one metadata GET and one download', () async {
      SharedPreferences.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final paths = <String>[];
      final cache = _HeldCache();
      final sdk = XBoardSDK.instance;
      final store = MemoryTokenStorage();
      await sdk.initialize('http://127.0.0.1:${server.port}', customStorage: store);
      addTearDown(sdk.dispose);
      await sdk.saveToken('tokA');
      final app = _ObservedLoginService(sdk: sdk, subscriptionCache: cache);
      server.listen((req) async {
        paths.add(req.uri.path);
        await app.urlStarted.future;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'status': 'success', 'data': {
          'email': 'fixture@example.invalid', 'uuid': 'demo',
          'subscribe_url': 'https://orig.com/thunder/tok',
          'plan_id': 1, 'transfer_enable': 500, 'u': 2, 'd': 7,
          'plan': {'id': 1, 'name': 'fixture'},
        }}));
        await req.response.close();
      });
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final done = Completer<XbSyncOutcome>();
      final c = ProviderContainer(overrides: [
        xboardServiceProvider.overrideWithValue(app),
        subscriptionServiceProvider.overrideWith((ref) {
          final sync = XboardSubscriptionService(
            service: app, encrypted: encWith(adapter), profilePort: port, db: db,
            tokenStorage: store, flavorId: 'brandA', waitForFirstFrame: () async {},
            startupCoreReady: () => true, retryDelays: const [],
            onOutcome: (outcome, _) => done.complete(outcome),
          );
          ref.onDispose(sync.dispose);
          return sync;
        }),
      ]);
      addTearDown(c.dispose);
      c.read(bootstrapReadyProvider.notifier).set(true);
      c.read(xboardSdkProvider.notifier).set(sdk);
      c.listen<AuthState>(authStateProvider, (previous, next) {
        if (previous != next && next == AuthState.authenticated) {
          SubscriptionTriggers.onAuthenticated(c);
        }
      });
      expect(await c.read(authStateProvider.notifier).completeAuthentication(), isTrue);
      final profiles = [for (var i = 0; i < readers; i++) c.read(userProfileProvider.future)];
      try {
        expect(await done.future.timeout(const Duration(seconds: 5)), XbSyncOutcome.ok);
        if (readers > 0) {
          await cache.entered.future.timeout(const Duration(seconds: 5));
          for (final profile in profiles) {
            expect((await profile.timeout(const Duration(seconds: 2))).usedBytes, 9);
          }
        }
        expect(paths, ['/api/v1/user/getSubscribe']);
        expect(adapter.hits, hasLength(1));
        expect(port.fileCalls, 1);
      } finally {
        cache.gate.complete();
      }
    });
  }

  XboardSubscriptionService sut(
    EncryptedSubscriptionService enc, {
    List<String> candidates = const [],
    List<BootstrapEndpoint> Function()? endpoints,
    void Function(String)? onWinnerHost,
    void Function(String)? Function()? captureWinnerRecorder,
    bool Function()? vpnActive,
    bool Function()? startupCoreReady,
    Future<void> Function()? waitForFirstFrame,
    Duration startupProbeBudget = const Duration(milliseconds: 500),
    bool Function()? validationCoreReady,
    Duration candidateRetention = const Duration(minutes: 2),
    FakeTokenStorage? tokenStorage,
    int Function()? sessionRevision,
    void Function()? onStarted,
    void Function()? onApplying,
    void Function(XbSyncOutcome, int)? onOutcome,
    List<Duration> retryDelays = const [],
    String flavorId = 'brandA',
  }) {
    final instance = XboardSubscriptionService(
      service: service,
      encrypted: enc,
      profilePort: port,
      db: db,
      tokenStorage: tokenStorage ?? FakeTokenStorage(initialToken: 'tokA'),
      sessionRevision: sessionRevision,
      onStarted: onStarted,
      onApplying: onApplying,
      onOutcome: onOutcome,
      retryDelays: retryDelays,
      subscriptionCandidates: () => candidates,
      subscriptionEndpoints: endpoints,
      onWinnerHost: onWinnerHost,
      captureWinnerRecorder: captureWinnerRecorder,
      vpnActive: vpnActive,
      startupCoreReady: startupCoreReady,
      waitForFirstFrame: waitForFirstFrame,
      startupProbeBudget: startupProbeBudget,
      validationCoreReady: validationCoreReady,
      candidateRetention: candidateRetention,
      flavorId: flavorId,
    );
    addTearDown(instance.dispose);
    return instance;
  }

  for (final first in ['core', 'app']) {
    test('production startup can prefetch after first frame: $first signal first', () async {
      final frame = Completer<void>();
      final c = ProviderContainer(overrides: [
        xboardDatabaseProvider.overrideWithValue(db),
        xboardServiceProvider.overrideWithValue(service),
      ]);
      addTearDown(c.dispose);
      c.read(subscriptionFirstFrameProvider.notifier).waitForApplication(frame.future);
      c.read(injectedTokenStorageProvider.notifier).set(FakeTokenStorage(initialToken: 'tokA'));
      when(service.getSubscribeUrl).thenAnswer((_) async => const XbFailure(XbUnauthorized('fixture')));
      final sync = c.read(subscriptionServiceProvider);
      final flight = sync.sync(force: true);
      final duplicate = sync.sync();
      void connect() => c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      void initialized() => c.read(initProvider.notifier).value = true;
      if (first == 'core') { connect(); } else { initialized(); }
      await pumpEventQueue();
      verifyNever(service.getSubscribeUrl);
      frame.complete();
      expect(await Future.wait([flight,duplicate]), everyElement(XbSyncOutcome.authExpired));
      if (first == 'core') { initialized(); } else { connect(); }
      await pumpEventQueue();
      verify(service.getSubscribeUrl).called(1);
    });
  }

  test('production Core-ready listeners may outlive the subscription Ref', () async {
    final frame = Completer<void>();
    final c = ProviderContainer(overrides: [
      xboardDatabaseProvider.overrideWithValue(db),
      xboardServiceProvider.overrideWithValue(service),
    ]);
    c.read(subscriptionFirstFrameProvider.notifier).waitForApplication(frame.future);
    c.read(injectedTokenStorageProvider.notifier).set(FakeTokenStorage(initialToken: 'tokA'));
    final sync = c.read(subscriptionServiceProvider);
    final flight = sync.sync(force: true);
    c.read(initProvider.notifier).value = true;
    c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    // Both the unawaited production listener and an explicit wake join the flight.
    final wake = sync.onCoreReady();
    final recovery = sync.recoverNetwork(1);
    c.dispose();
    frame.complete();
    expect(await flight, XbSyncOutcome.skipped);
    await Future.wait([wake, recovery]);
    await sync.onCoreReady();
    verifyNever(service.getSubscribeUrl);
  });

  for (final cache in ['owned', 'absent', 'stale index', 'other owner']) {
    test('first frame, download and Core readiness with $cache local configuration', () async {
      var ready = false;
      final frame = Completer<void>();
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final writes = <int>[];
      final s = sut(encWith(adapter), startupCoreReady: () => ready,
        onApplying: () => writes.add(port.fileCalls),
        waitForFirstFrame: () => frame.future);
      if (cache != 'absent') {
        await db.putIndex(profileId: 77, flavorId: 'brandA', userIdHash: _hash(cache == 'other owner' ? 'other' : 'tokA'));
        if (cache != 'stale index') port.profiles[77] = 'previous configuration';
      }
      final flight = s.sync(force: true);
      final duplicate = s.sync(force: true);
      await pumpEventQueue();
      verifyNever(service.getSubscribeUrl);
      frame.complete();
      final cached = cache == 'owned';
      expect(await Future.wait([flight,duplicate]), everyElement(XbSyncOutcome.waitingForCore));
      expect(adapter.hits.length, cached ? 0 : 1);
      expect(writes, isEmpty);
      expect(port.fileCalls, 0);
      if (cached) expect(port.profiles[77], 'previous configuration');
      ready = true;
      await Future.wait([s.onCoreReady(),s.onCoreReady()]);
      verify(service.getSubscribeUrl).called(1);
      expect(adapter.hits.length, 1);
      expect(port.fileCalls, 1);
      expect(writes, [0]);
      if (cache == 'other owner') expect(port.profiles[77], 'previous configuration');
    });
  }
  test('stalled local probe cannot hold a ready Core or publish a late decision', () async {
    var ready = false;
    final entered = Completer<void>(), release = Completer<bool>();
    var probes = 0;
    port.probeProfile = (_) {
      if (++probes == 1) entered.complete();
      return release.future;
    };
    await db.putIndex(profileId: 77, flavorId: 'brandA', userIdHash: _hash('tokA'));
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter), startupCoreReady: () => ready,
      startupProbeBudget: const Duration(milliseconds: 20));
    final initial = s.sync();
    await entered.future;
    expect(await initial.timeout(const Duration(seconds: 2)), XbSyncOutcome.waitingForCore);
    verifyNever(service.getSubscribeUrl);
    expect(await s.sync(force: true), XbSyncOutcome.waitingForCore);
    expect(await s.sync(force: true), XbSyncOutcome.waitingForCore);
    expect(probes, 1);
    ready = true;
    await s.onCoreReady();
    expect(port.fileCalls, 1);
    release.complete(true);
    await pumpEventQueue();
    expect(adapter.hits, hasLength(1));
  });

  test('old session cannot prefetch after a late first frame', () async {
    var revision = 1;
    final frame = Completer<void>();
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter), startupCoreReady: () => false,
      waitForFirstFrame: () => frame.future, sessionRevision: () => revision);
    final flight = s.sync(force: true);
    revision++;
    frame.complete();
    expect(await flight, XbSyncOutcome.skipped);
    await s.onCoreReady();
    verifyNever(service.getSubscribeUrl);
  });

  for (final scenario in ['temporary read error', 'ready during error', 'account changed', 'session ended']) {
    test('startup profile lookup error keeps only current intent: $scenario', () async {
      var ready = false, revision = 1;
      final token = FakeTokenStorage(initialToken: 'tokA');
      final entered = Completer<void>(), release = Completer<void>();
      port.probeProfile = (_) async {
        entered.complete();
        await release.future;
        throw StateError('temporary fixture failure');
      };
      await db.putIndex(profileId: 77, flavorId: 'brandA', userIdHash: _hash('tokA'));
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final s = sut(encWith(adapter), startupCoreReady: () => ready, tokenStorage: token,
        sessionRevision: () => revision);
      final initial = s.sync(force: true);
      await entered.future;
      Future<void>? wake;
      if (scenario == 'ready during error') {
        ready = true;
        wake = s.onCoreReady();
      }
      release.complete();
      expect(await initial, ready ? XbSyncOutcome.ok : XbSyncOutcome.waitingForCore);
      await wake;
      if (!ready) verifyNever(service.getSubscribeUrl);
      if (scenario == 'account changed') await token.writeToken('tokB');
      if (scenario == 'session ended') revision++;
      ready = true;
      await Future.wait([s.onCoreReady(), s.onCoreReady()]);
      final writes = scenario == 'account changed' || scenario == 'session ended' ? 0 : 1;
      expect(adapter.hits, hasLength(writes));
      expect(port.fileCalls, writes);
    });
  }

  test('explicit refresh rechecks cached profile and prefetches only after deletion', () async {
    var ready = false;
    await db.putIndex(profileId: 77, flavorId: 'brandA', userIdHash: _hash('tokA'));
    port.profiles[77] = 'previous configuration';
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter), startupCoreReady: () => ready);
    expect(await s.sync(force: true), XbSyncOutcome.waitingForCore);
    expect(await s.sync(force: true), XbSyncOutcome.waitingForCore);
    verifyNever(service.getSubscribeUrl);
    await port.deleteProfile(77);
    await Future.wait([s.sync(force: true), s.sync(force: true)]);
    expect(adapter.hits, hasLength(1));
    expect(port.fileCalls, 0);
    ready = true;
    await s.onCoreReady();
    expect(adapter.hits, hasLength(1));
    expect(port.fileCalls, 1);
  });

  test('Core can finish starting while the first download is still pending', () async {
    var ready = false;
    final entered = Completer<void>(), release = Completer<void>();
    final adapter = _StubAdapter((_) async {
      entered.complete();
      await release.future;
      return _plain(cipher);
    });
    final s = sut(encWith(adapter), startupCoreReady: () => ready);
    final download = s.sync(force: true);
    await entered.future;
    ready = true;
    final wake = s.onCoreReady();
    expect(port.fileCalls, 0);
    release.complete();
    expect(await download, XbSyncOutcome.ok);
    await wake;
    expect(adapter.hits, hasLength(1));
    expect(port.fileCalls, 1);
  });

  test('slow startup releases expired prefetch bytes and fetches once when ready', () async {
    var ready = false;
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter), startupCoreReady: () => ready,
        candidateRetention: Duration.zero);
    expect(await s.sync(), XbSyncOutcome.waitingForCore);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(port.fileCalls, 0);
    ready = true;
    await Future.wait([s.onCoreReady(), s.onCoreReady()]);
    expect(adapter.hits, hasLength(2));
    expect(port.fileCalls, 1);
  });

  for (final failure in ['once', 'first attempt', 'persistent', 'changed owner']) {
    test('scheduled network retry keeps a bounded credential budget: $failure', () async {
      final token = _CheckpointTokenStorage();
      final adapter = _StubAdapter((_) async => _plain(cipher));
      var requests = 0;
      when(service.getSubscribeUrl).thenAnswer((_) async => ++requests == 1
          ? const XbFailure(XbNetwork(XbNetworkKind.unknown, 'offline'))
          : const XbSuccess('https://orig.com/thunder/tok'));
      final s = sut(encWith(adapter), tokenStorage: token,
        retryDelays: const [Duration(minutes: 1), Duration(minutes: 1)]);
      expect(await s.sync(), XbSyncOutcome.failed);
      token.fail = (n) => failure == 'persistent' ||
          (failure == 'first attempt' ? n <= 2 : n == 1);
      if (failure == 'changed owner') await token.writeToken('tokB');
      for (var i = 0; i < 4; i++) {
        s.recoverPending();
        await pumpEventQueue();
      }
      final recovered = failure == 'once' || failure == 'first attempt';
      expect(requests, recovered ? 2 : 1);
      expect(port.fileCalls, recovered ? 1 : 0);
      if (failure == 'persistent') expect(token.reads, 4);
      if (failure == 'changed owner') expect(token.reads, 2);
    });
  }

  for (final manual in [false, true]) {
    for (final readFails in [false, true]) {
      test('deferred identity read: manual=$manual, one storage failure=$readFails', () async {
        var ready = false;
        final token = _PausedTokenRead();
        final adapter = _StubAdapter((_) async => _plain(cipher));
        final s = sut(encWith(adapter), tokenStorage: token,
          candidateRetention: Duration.zero, validationCoreReady: () => ready);
        expect(await s.sync(), XbSyncOutcome.coreUnavailable);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        ready = true;
        final gate = token.nextRead = Completer<void>();
        final recovery = s.onCoreReady();
        final refresh = manual ? s.sync(force: true) : null;
        if (readFails) {
          gate.completeError(StateError('transient storage failure'));
        } else {
          gate.complete();
        }
        await recovery;
        if (refresh != null) expect(await refresh, XbSyncOutcome.ok);
        await s.onCoreReady();
        final writes = manual && !readFails ? 2 : 1;
        expect(port.fileCalls, writes);
        expect(adapter.hits, hasLength(1 + writes));
      });
    }
  }

  // Sweep every identity read of the fixture's single-profile recovery,
  // including beforeWrite, index reservation and the post-commit check.
  for (var checkpoint = 1; checkpoint <= 10; checkpoint++) {
    test('one unreadable identity at recovery checkpoint $checkpoint', () async {
      var ready = false;
      final token = _CheckpointTokenStorage();
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final events = <XbSyncOutcome>[];
      final s = sut(encWith(adapter), tokenStorage: token, validationCoreReady: () => ready,
        candidateRetention: Duration.zero, onOutcome: (o, _) => events.add(o));
      expect(await s.sync(), XbSyncOutcome.coreUnavailable);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      ready = true;
      token.fail = (read) => read == checkpoint;
      await s.onCoreReady();
      expect(token.reads, greaterThan(checkpoint));
      expect(events.last, XbSyncOutcome.ok);
      expect(port.profiles, hasLength(1));
      expect(port.fileCalls, 1);
      expect(adapter.hits, hasLength(2));
    });
  }

  for (final identity in ['same', 'changed', 'removed']) {
    test('force requested while confirmation is unavailable survives only for the same owner: $identity', () async {
      final token = _CheckpointTokenStorage();
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final events = <XbSyncOutcome>[];
      final s = sut(encWith(adapter), tokenStorage: token, validationCoreReady: () => true,
        onOutcome: (o, _) => events.add(o));
      token.fail = (_) => port.profiles.isNotEmpty;
      expect(await s.sync(), XbSyncOutcome.confirmationPending);
      expect(await s.sync(force: true), XbSyncOutcome.confirmationPending);
      expect(port.fileCalls, 1);
      expect(events, isNot(contains(XbSyncOutcome.ok)));
      token.fail = null;
      if (identity == 'changed') await token.writeToken('tokB');
      if (identity == 'removed') await token.deleteToken();
      await Future.wait([s.onCoreReady(), s.onCoreReady()]);
      expect(events.last, identity == 'same' ? XbSyncOutcome.ok : XbSyncOutcome.skipped);
      expect(port.profiles, hasLength(identity == 'same' ? 1 : 0));
      expect(await db.allRows(), hasLength(identity == 'same' ? 1 : 0));
      final total = identity == 'same' ? 2 : 1;
      expect(port.fileCalls, total);
      expect(adapter.hits, hasLength(total));
    });
  }

  for (final scenario in ['automatic', 'force', 'queued force', 'missing profile',
    'missing index', 'force after deletion', 'failed fresh download', 'reassigned index',
    'deleted during identity read', 'index reassigned during identity read']) {
    test('receipt does not substitute for live profile or fresh download: $scenario', () async {
      final token = _PausedTokenRead();
      final start = port.fileStarted = Completer<void>();
      final release = port.fileGate = Completer<void>();
      var failDownload = false;
      final adapter = _StubAdapter((_) async => _plain(cipher, code: failDownload ? 503 : 200));
      final events = <XbSyncOutcome>[];
      final s = sut(encWith(adapter), tokenStorage: token, validationCoreReady: () => true,
        onOutcome: (o, _) => events.add(o));
      final initial = s.sync();
      await start.future;
      token.unavailable = true;
      release.complete();
      expect(await initial, XbSyncOutcome.confirmationPending);
      port.fileStarted = null;
      port.fileGate = null;
      token.unavailable = false;
      final id = port.profiles.keys.single;
      if (scenario == 'missing profile' || scenario == 'force after deletion') {
        await port.deleteProfile(id);
      }
      if (scenario == 'missing index' || scenario == 'reassigned index') {
        await db.deleteByProfileId(id);
      }
      if (scenario == 'reassigned index') {
        await token.writeToken('tokB');
        await db.putIndex(profileId: id, flavorId: 'brandA', userIdHash: userIdHashFromToken('tokB'));
      }
      if (scenario.endsWith('during identity read')) {
        final entered = token.readStarted = Completer<void>();
        final releaseRead = token.nextRead = Completer<void>();
        final confirmation = s.onCoreReady();
        await entered.future;
        if (scenario == 'deleted during identity read') {
          await port.deleteProfile(id);
        } else {
          await db.deleteByProfileId(id);
          await db.putIndex(profileId: id, flavorId: 'brandA', userIdHash: userIdHashFromToken('tokB'));
          await token.writeToken('tokB');
        }
        releaseRead.complete();
        await confirmation;
      } else if (scenario == 'queued force') {
        final gate = token.nextRead = Completer<void>();
        final confirmation = s.onCoreReady();
        final refreshes = [s.sync(force: true), s.sync(force: true)];
        gate.complete();
        await confirmation;
        expect(await Future.wait(refreshes), everyElement(XbSyncOutcome.ok));
      } else if (scenario == 'force' || scenario == 'force after deletion') {
        expect(await s.sync(force: true), XbSyncOutcome.ok);
      } else if (scenario == 'failed fresh download') {
        failDownload = true;
        expect(await s.sync(force: true), isNot(XbSyncOutcome.ok));
      } else {
        await s.onCoreReady();
      }
      await s.onCoreReady();
      final refreshed = ['force', 'queued force', 'force after deletion'].contains(scenario);
      if (scenario == 'failed fresh download') {
        expect(adapter.hits.length, greaterThan(1));
      } else {
        expect(adapter.hits, hasLength(refreshed ? 2 : 1));
      }
      expect(port.fileCalls, refreshed ? 2 : 1);
      if (scenario == 'missing profile' || scenario == 'missing index' || scenario == 'deleted during identity read') {
        expect(events.last, XbSyncOutcome.failed);
      } else if (scenario == 'reassigned index' || scenario == 'index reassigned during identity read') {
        expect(events.last, XbSyncOutcome.skipped);
        expect(port.profiles, contains(id));
        expect(await db.findProfileIds(flavorId: 'brandA', userIdHash: userIdHashFromToken('tokB')), [id]);
      } else if (scenario != 'failed fresh download') {
        expect(events.last, XbSyncOutcome.ok);
        expect(port.profiles, hasLength(1));
      }
    });
  }

  for (final switched in [false, true]) {
    test('persistent pre-write lookup failure retains recovery without granting ownership, switched=$switched', () async {
      final token = _CheckpointTokenStorage();
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final s = sut(encWith(adapter), tokenStorage: token, validationCoreReady: () => true);
      // Stage the download, then lose access to credentials before publishing.
      token.fail = (_) => adapter.hits.isNotEmpty;
      expect(await s.sync(), XbSyncOutcome.failed);
      expect(port.profiles, isEmpty);
      expect(port.fileCalls, 0);
      token.fail = null;
      if (switched) await token.writeToken('tokB');
      await Future.wait([s.onCoreReady(), s.onCoreReady()]);
      expect(port.fileCalls, switched ? 0 : 1);
      expect(adapter.hits, hasLength(switched ? 1 : 2));
    });
  }

  for (final identity in ['same', 'changed', 'removed']) {
    test('failed deferred identity reads are bounded and recheck $identity owner', () async {
      var ready = false;
      final token = _PausedTokenRead();
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final s = sut(encWith(adapter), tokenStorage: token,
        validationCoreReady: () => ready, candidateRetention: Duration.zero,
        retryDelays: const [Duration(milliseconds: 2)]);
      expect(await s.sync(), XbSyncOutcome.coreUnavailable);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      ready = true;
      token.unavailable = true;
      await s.onCoreReady();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(token.unavailableReads, 2);
      expect(port.fileCalls, 0);
      expect(adapter.hits, hasLength(1));
      token.unavailable = false;
      if (identity == 'changed') await token.writeToken('tokB');
      if (identity == 'removed') await token.deleteToken();
      await Future.wait([s.onCoreReady(), s.onCoreReady()]);
      await s.onCoreReady();
      expect(port.fileCalls, identity == 'same' ? 1 : 0);
      expect(adapter.hits, hasLength(identity == 'same' ? 2 : 1));
    });
  }

  for (final switched in [false, true]) {
    test('Windows candidate expires during ready replay, switched=$switched', () async {
      var ready = false;
      final token = _PausedTokenRead();
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final s = sut(encWith(adapter), tokenStorage: token,
        validationCoreReady: () => ready,
        candidateRetention: const Duration(milliseconds: 100));
      expect(await s.sync(), XbSyncOutcome.coreUnavailable);
      ready = true;
      final gate = Completer<void>();
      token.nextRead = gate;
      final replay = s.onCoreReady();
      final duplicate = s.onCoreReady();
      await Future<void>.delayed(const Duration(milliseconds: 170));
      if (switched) await token.writeToken('other-account');
      gate.complete();
      await Future.wait([replay, duplicate]);
      expect(adapter.hits.length, switched ? 1 : 2);
      expect(port.fileCalls, switched ? 0 : 1);
    });
  }

  for (final scenario in ['same owner', 'changed owner', 'permanent error', 'late success']) {
    test('Windows reconnect after candidate expires inside validation: $scenario', () async {
      var ready = false;
      final token = FakeTokenStorage(initialToken: 'tokA');
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final s = sut(encWith(adapter), tokenStorage: token,
        validationCoreReady: () => ready,
        candidateRetention: const Duration(milliseconds: 120));
      expect(await s.sync(), XbSyncOutcome.coreUnavailable);

      ready = true;
      final started = port.fileStarted = Completer<void>();
      final gate = port.fileGate = Completer<void>();
      final validating = s.onCoreReady();
      await started.future;
      ready = false;
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (scenario != 'late success') {
        port.writeError = scenario == 'permanent error' ? StateError('invalid fixture')
            : const ProfileValidationUnavailable('fixture disconnect');
      }
      gate.complete();
      await validating;

      if (scenario == 'changed owner') await token.writeToken('tokB');
      port.fileStarted = null;
      port.fileGate = null;
      port.writeError = null;
      ready = true;
      await Future.wait([s.onCoreReady(), s.onCoreReady()]);
      await s.onCoreReady();
      final reads = scenario == 'same owner' ? 2 : 1;
      expect(adapter.hits, hasLength(reads));
      expect(port.fileCalls, reads);
      expect(port.profiles, hasLength(
        scenario == 'same owner' || scenario == 'late success' ? 1 : 0,
      ));
    });
  }

  for (final switched in [false, true]) {
    test('Windows disconnect during profile lookup, switched=$switched', () async {
      var ready = true;
      var revision = 1;
      var lookupStarted = false;
      final token = _CheckpointTokenStorage();
      token.fail = (_) {
        if (lookupStarted) ready = false;
        return false;
      };
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final s = sut(encWith(adapter), tokenStorage: token,
        sessionRevision: () => revision, startupCoreReady: () => ready,
        validationCoreReady: () {
          lookupStarted = true;
          return ready;
        });
      final result = await s.sync();
      expect(ready, isFalse);
      expect(port.fileCalls, 0);
      expect(await db.allRows(), isEmpty);
      expect(result, XbSyncOutcome.waitingForCore);
      token.fail = null;
      if (switched) revision++;
      ready = true;
      await Future.wait([s.onCoreReady(), s.onCoreReady()]);
      expect(port.fileCalls, switched ? 0 : 1);
      expect(adapter.hits, hasLength(1));
    });
  }

  test('Windows staging deferral reuses reserved ID and payload once on ready', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    var ready = true;
    final s = sut(encWith(adapter), validationCoreReady: () => ready,
      startupCoreReady: () => ready, retryDelays: const [Duration.zero]);
    port.fileStarted = Completer<void>();
    port.fileGate = Completer<void>();
    port.writeError = const ProfileValidationDeferred();
    final flight = s.sync();
    await port.fileStarted!.future;
    ready = false;
    port.fileGate!.complete();
    expect(await flight, XbSyncOutcome.waitingForCore);
    expect(port.profiles, isEmpty);
    final reserved = (await db.allRows()).single.profileId;
    port.fileStarted = null;
    port.writeError = null;
    ready = true;
    await Future.wait([s.onCoreReady(), s.onCoreReady()]);
    expect(port.profiles.keys, [reserved]);
    expect(port.fileCalls, 2);
    expect(adapter.hits, hasLength(1));
  });

  for (final expired in [false, true]) {
    test('Windows waits for Core before validation, expired candidate=$expired', () async {
      var ready = false;
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final s = sut(encWith(adapter), validationCoreReady: () => ready,
        retryDelays: const [Duration(milliseconds: 1)],
        candidateRetention: expired ? Duration.zero : const Duration(minutes: 2));
      expect(await s.sync(), XbSyncOutcome.coreUnavailable);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(port.fileCalls, 0);
      expect(await db.allRows(), isEmpty);
      ready = true;
      await Future.wait([s.onCoreReady(), s.onCoreReady()]);
      expect(port.fileCalls, 1);
      expect(adapter.hits.length, expired ? 2 : 1);
    });
  }

  for (final stale in [false, true]) {
    test('completion observer ${stale ? "suppresses old session" : "publishes current success"}', () async {
      var revision = 1;
      final entered = Completer<void>();
      final release = Completer<void>();
      final events = <(XbSyncOutcome, int)>[];
      final service = sut(encWith(_StubAdapter((_) async {
        entered.complete();
        await release.future;
        return _plain(cipher);
      })), sessionRevision: () => revision,
        onOutcome: (outcome, generation) => events.add((outcome, generation)));
      final flight = service.sync();
      await entered.future;
      if (stale) revision++;
      release.complete();
      expect(await flight, stale ? XbSyncOutcome.skipped : XbSyncOutcome.ok);
      expect(events, stale ? isEmpty : [(XbSyncOutcome.ok, 1)]);
    });
  }

  test('throwing completion observer cannot break the shared sync future', () async {
    final service = sut(encWith(_StubAdapter((_) async => _plain(cipher))),
      onOutcome: (_, _) => throw StateError('synthetic observer failure'));
    expect(await service.sync(), XbSyncOutcome.ok);
    expect(await service.sync(), XbSyncOutcome.ok);
  });

  test('throwing loading observer cannot strand later refreshes', () async {
    final sync = sut(encWith(_StubAdapter((_) async => _plain(cipher))),
        onStarted: () => throw StateError('loading observer unavailable'),
        onApplying: () => throw StateError('applying observer unavailable'));
    expect(await sync.sync(), XbSyncOutcome.ok);
    expect(sync.isSyncing, isFalse);
    expect(await sync.sync(force: true), XbSyncOutcome.ok);
  });

  test('manual refresh queued during the last validation retry has its own retry budget', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final sync = sut(encWith(adapter), retryDelays: const [Duration(minutes: 1)]);
    port.writeError = const ProfileValidationUnavailable('core unavailable');
    expect(await sync.sync(), XbSyncOutcome.coreUnavailable);
    final started = port.fileStarted = Completer<void>();
    final gate = port.fileGate = Completer<void>();
    sync.recoverPending();
    await started.future;
    final refresh = sync.sync(force: true);
    port.fileStarted = null;
    port.fileGate = null;
    gate.complete();
    expect(await refresh, XbSyncOutcome.coreUnavailable);
    expect(port.fileCalls, 3);
    port.writeError = null;
    sync.recoverPending(); // Accelerate the new round's scheduled retry.
    await pumpEventQueue();
    expect(port.fileCalls, 4);
    expect(port.profiles, hasLength(1));
    expect(adapter.hits, hasLength(2)); // One download per fresh round.
  });

  for (final brand in ['brand_a', 'brand_b']) {
    for (final scenario in [
      'unchanged',
      'physical',
      'vpn_roundtrip',
      'replacement',
      'disposed',
      'race_disposed',
      'no_controller',
      'removed',
    ]) {
      test(
        '$brand winner recorder $scenario preserves data and current preference',
        () async {
          var winner = 'https://orig.com';
          final race = EndpointRaceController(
            probe: (url) async => url == winner,
          );
          final replacement = EndpointRaceController(
            probe: (url) async => url == 'https://new.example',
          );
          addTearDown(race.dispose);
          addTearDown(replacement.dispose);
          const entries = [
            BootstrapEndpoint(url: 'https://orig.com'),
            BootstrapEndpoint(url: 'https://new.example'),
          ];
          await race.raceSubscription(entries);
          final container = ProviderContainer();
          var disposed = false;
          addTearDown(() {
            if (!disposed) container.dispose();
          });
          if (scenario != 'no_controller') {
            container.read(injectedRaceControllerProvider.notifier).set(race);
          }
          final recorderFactory = Provider(
            (ref) =>
                () => captureSubscriptionWinnerRecorder(ref),
          );
          final capture = container.read(recorderFactory);
          port.fileStarted = Completer<void>();
          port.fileGate = Completer<void>();
          final subscription = sut(
            encWith(_StubAdapter((_) async => _plain(cipher))),
            flavorId: brand,
            captureWinnerRecorder: capture,
            vpnActive: () => false,
          );
          final pending = subscription.sync();
          await port.fileStarted!.future;
          winner = 'https://new.example';
          if (scenario == 'physical') race.networkChanged(rerace: false);
          if (scenario == 'vpn_roundtrip') {
            race.setVpnActive(true, rerace: false);
            race.setVpnActive(false, rerace: false);
          }
          if (scenario == 'replacement' || scenario == 'no_controller') {
            await replacement.raceSubscription(entries);
            container
                .read(injectedRaceControllerProvider.notifier)
                .set(replacement);
          }
          if (scenario == 'disposed') {
            container.dispose();
            disposed = true;
          }
          await race.raceSubscription(
            scenario == 'removed' ? [entries.last] : entries,
          );
          expect(race.currentSubscriptionEndpoint, 'https://new.example');
          if (scenario == 'race_disposed') race.dispose();
          port.fileGate!.complete();
          expect(await pending, XbSyncOutcome.ok);
          expect(port.fileCalls, 1);
          expect(port.profiles, hasLength(1));
          expect(await db.allRows(), hasLength(1));
          expect(
            race.currentSubscriptionEndpoint,
            scenario == 'unchanged'
                ? 'https://orig.com'
                : 'https://new.example',
          );
          if (scenario == 'replacement' || scenario == 'no_controller') {
            expect(
              replacement.currentSubscriptionEndpoint,
              'https://new.example',
            );
          }
        },
      );
    }
  }

  for (final brand in ['brand_a', 'brand_b']) {
    test(
      '$brand missing main row reuses index across repeated sync and restart',
      () async {
        final enc = encWith(_StubAdapter((_) async => _plain(cipher)));
        final first = sut(enc, flavorId: brand);
        expect(await first.sync(), XbSyncOutcome.ok);
        final id = (await db.allRows()).single.profileId;
        port.profiles.remove(id);
        first.dispose();
        final restarted = sut(enc, flavorId: brand);
        expect(await restarted.sync(), XbSyncOutcome.ok);
        expect(await restarted.sync(), XbSyncOutcome.ok);
        expect(port.profiles.keys, [id]);
        expect((await db.allRows()).single.profileId, id);
        await restarted.clearForSessionOwner(_hash('tokA'));
        expect(await db.allRows(), isEmpty);
        expect(port.profiles, isEmpty);
      },
    );

    test('$brand full disk during commit survives a secondary rollback failure', () async {
      var downloads = 0;
      final enc = encWith(_StubAdapter((_) async {
        downloads++;
        return _plain(cipher);
      }));
      final results = <XbSyncOutcome>[];
      final sync = sut(enc, flavorId: brand, retryDelays: [Duration.zero],
          onOutcome: (result, _) => results.add(result));
      port.writeError = CouldNotRollBackException(
        SqliteException(extendedResultCode: 13, message: 'full', causingStatement: 'COMMIT'),
        StackTrace.current,
        SqliteException(extendedResultCode: 1, message: 'no active transaction'),
      );
      final outcome = await sync.sync();
      await pumpEventQueue();
      expect(outcome, XbSyncOutcome.storageFull);
      expect(results, [outcome]);
      expect(downloads, 1);
      final id = (await db.allRows()).single.profileId;
      port.writeError = null;
      expect(await sync.sync(force: true), XbSyncOutcome.ok);
      expect(port.profiles.keys, [id]);
      expect((await db.allRows()).single.profileId, id);
    });

    test('$brand failed write keeps reservation and retry reuses it', () async {
      final enc = encWith(_StubAdapter((_) async => _plain(cipher)));
      final first = sut(enc, flavorId: brand);
      port.failWrites = true;
      expect(await first.sync(), XbSyncOutcome.failed);
      final id = (await db.allRows()).single.profileId;
      expect(port.profiles, isEmpty);
      first.dispose();
      port.failWrites = false;
      expect(await sut(enc, flavorId: brand).sync(), XbSyncOutcome.ok);
      expect(port.profiles.keys, [id]);
      expect(await db.allRows(), hasLength(1));
    });

    test(
      '$brand duplicate repair preserves other owners and retries failed cleanup',
      () async {
        await db.putIndex(
          profileId: 1,
          flavorId: brand,
          userIdHash: _hash('tokA'),
        );
        await seedLegacyDuplicate(db, 2, brand, _hash('tokA'));
        await db.putIndex(
          profileId: 3,
          flavorId: brand,
          userIdHash: _hash('tokB'),
        );
        port.profiles.addAll({
          1: 'owned',
          2: 'duplicate',
          3: 'other',
          4: 'manual',
        });
        port.failingDeletes.add(2);
        final s = sut(
          encWith(_StubAdapter((_) async => _plain(cipher))),
          flavorId: brand,
        );
        expect(await s.sync(), XbSyncOutcome.ok);
        expect(
          await db.findProfileIds(flavorId: brand, userIdHash: _hash('tokA')),
          [1, 2],
        );
        expect(port.fileCalls, 1);
        expect(port.selectedProfileId, 1);
        expect(port.profiles[1], startsWith('file:'));
        expect(port.profiles[2], 'duplicate');
        await s.onCoreReady();
        expect(port.fileCalls, 1);
        await db.profileMutations.run(brand, _hash('tokA'), () async {});
        await pumpEventQueue();
        port.failingDeletes.clear();
        expect(await s.sync(), XbSyncOutcome.ok);
        await db.profileMutations.run(brand, _hash('tokA'), () async {});
        await pumpEventQueue();
        expect(await s.sync(), XbSyncOutcome.ok);
        expect(
          await db.findProfileIds(flavorId: brand, userIdHash: _hash('tokA')),
          [1],
        );
        expect(port.profiles.keys, unorderedEquals([1, 3, 4]));
      },
    );
  }

  for (final switchOwner in [false, true]) {
    test('stalled duplicate cleanup releases sync and coalesces refresh, switch=$switchOwner', () async {
      final owner = _hash('tokA');
      await db.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
      await seedLegacyDuplicate(db, 2, 'brandA', owner);
      port.profiles.addAll({1: 'selected', 2: 'duplicate'});
      port.selectedProfileId = 1;
      final entered = Completer<void>(), release = Completer<void>();
      port.beforeDeleting = () { entered.complete(); return release.future; };
      final token = FakeTokenStorage(initialToken: 'tokA');
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final s = sut(encWith(adapter), tokenStorage: token);
      expect(await s.sync().timeout(const Duration(seconds: 2)), XbSyncOutcome.ok);
      await entered.future;
      expect(s.isSyncing, isFalse);
      expect(db.profileMutations.isBusy('brandA', owner), isTrue);
      expect(await s.sync(force: true), XbSyncOutcome.refreshQueued);
      expect(await s.sync(force: true), XbSyncOutcome.refreshQueued);
      expect(adapter.hits, hasLength(1));
      if (switchOwner) await token.writeToken('tokB');
      release.complete();
      await db.profileMutations.run('brandA', owner, () async {});
      await pumpEventQueue();
      expect(port.fileCalls, switchOwner ? 1 : 2);
      expect(adapter.hits, hasLength(switchOwner ? 1 : 2));
    });
  }

  for (final nextOwner in ['tokA', 'tokB']) {
    test('new service sees cleanup of same owner only: $nextOwner', () async {
      final owner = _hash('tokA');
      await db.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
      await seedLegacyDuplicate(db, 2, 'brandA', owner);
      port.profiles.addAll({1: 'selected', 2: 'duplicate'});
      port.selectedProfileId = 1;
      final entered = Completer<void>(), release = Completer<void>();
      port.beforeDeleting = () async {
        if (!entered.isCompleted) {
          entered.complete();
          await release.future;
        }
      };
      final old = sut(encWith(_StubAdapter((_) async => _plain(cipher))));
      expect(await old.sync(), XbSyncOutcome.ok);
      await entered.future;
      await old.clearForSessionOwner(owner).timeout(const Duration(seconds: 2));

      final adapter = _StubAdapter((_) async => _plain(cipher));
      final next = sut(encWith(adapter), tokenStorage: FakeTokenStorage(initialToken: nextOwner));
      final sameOwner = nextOwner == 'tokA';
      expect(await next.sync().timeout(const Duration(seconds: 2)),
          sameOwner ? XbSyncOutcome.refreshQueued : XbSyncOutcome.ok);
      if (sameOwner) expect(await next.sync(force: true), XbSyncOutcome.refreshQueued);
      expect(adapter.hits, hasLength(sameOwner ? 0 : 1));
      expect(db.profileMutations.isBusy('brandA', owner), isTrue);
      final applied = port.fileStarted = Completer<void>();
      release.complete();
      if (sameOwner) await applied.future.timeout(const Duration(seconds: 2));
      await db.profileMutations.run('brandA', owner, () async {});
      await pumpEventQueue();
      expect(adapter.hits, hasLength(1));
      expect(port.profiles, hasLength(1));
      expect((await db.allRows()).single.userIdHash, _hash(nextOwner));
    });
  }

  test('disposed cleanup waiter skips refresh without reading its Ref', () async {
    final gate = Completer<void>();
    final cleanup = db.profileMutations.runCleanup(
      XboardConfig.current.flavorId, _hash('tokA'), () => gate.future,
    );
    final c = ProviderContainer(overrides: [
      xboardDatabaseProvider.overrideWithValue(db),
      xboardServiceProvider.overrideWithValue(service),
    ]);
    c.read(subscriptionFirstFrameProvider.notifier).waitForApplication(Future<void>.value());
    c.read(injectedTokenStorageProvider.notifier).set(FakeTokenStorage(initialToken: 'tokA'));
    final sync = c.read(subscriptionServiceProvider);
    expect(await sync.sync(), XbSyncOutcome.refreshQueued);
    c.dispose();
    try {
      expect(await sync.sync(force: true), XbSyncOutcome.skipped);
    } finally {
      gate.complete();
      await cleanup;
    }
    await pumpEventQueue();
    verifyNever(service.getSubscribeUrl);
  });

  test('keeps duplicate until post-write account confirmation and cleans without a new download', () async {
    final owner = _hash('tokA');
    await db.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
    await seedLegacyDuplicate(db, 2, 'brandA', owner);
    port.profiles.addAll({1: 'older copy', 2: 'selected valid copy'});
    port.selectedProfileId = 2;
    final token = _CheckpointTokenStorage();
    token.fail = (_) => port.profiles[2] != 'selected valid copy';
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter), tokenStorage: token, validationCoreReady: () => true);
    expect(await s.sync(), XbSyncOutcome.confirmationPending);
    expect(port.selectedProfileId, 2);
    expect(port.deletedIds, isEmpty);
    token.fail = null;
    await s.onCoreReady();
    await db.profileMutations.run('brandA', owner, () async {});
    expect(port.deletedIds, [1]);
    expect(port.profiles.keys, [2]);
    expect(port.fileCalls, 1);
    expect(adapter.hits, hasLength(1));
  });

  for (final brand in ['brand_a', 'brand_b']) {
    for (final failure in ['network', 'validation', 'write', 'none']) {
      test('$brand preserves selected legacy profile through $failure', () async {
        final owner = _hash('tokA');
        await db.putIndex(profileId: 1, flavorId: brand, userIdHash: owner);
        await seedLegacyDuplicate(db, 2, brand, owner);
        port.profiles.addAll({1: 'older copy', 2: 'selected valid copy'});
        port.selectedProfileId = 2;
        var ready = false;
        final adapter = _StubAdapter((_) async => failure == 'network'
            ? _plain('', code: 503) : _plain(cipher));
        final s = sut(encWith(adapter), flavorId: brand, startupCoreReady: () => ready);
        expect(await s.sync(force: true), XbSyncOutcome.waitingForCore);
        expect(adapter.hits, isEmpty);
        ready = true;
        if (failure == 'validation') port.writeError = const FormatException('invalid candidate');
        port.failWrites = failure == 'write';
        await s.onCoreReady();
        expect(port.selectedProfileId, 2);
        if (failure == 'none') {
          await db.profileMutations.run(brand, owner, () async {});
          expect(port.profiles.keys, [2]);
          expect(port.profiles[2], startsWith('file:'));
          expect(port.deletedIds, [1]);
        } else {
          expect(port.profiles, {1: 'older copy', 2: 'selected valid copy'});
          expect(port.deletedIds, isEmpty);
          expect(await db.findProfileIds(flavorId: brand, userIdHash: owner), [1, 2]);
        }
      });
    }
    for (final cleanupFails in [false, true]) {
      test(
        '$brand late old write cannot delete new session; cleanupFails=$cleanupFails',
        () async {
          final enc = encWith(_StubAdapter((_) async => _plain(cipher)));
          final old = sut(enc, flavorId: brand);
          final started = Completer<void>();
          final gate = Completer<void>();
          port.fileStarted = started;
          port.fileGate = gate;
          final oldFlight = old.sync();
          await started.future;
          final id = (await db.allRows()).single.profileId;
          if (cleanupFails) port.failingDeletes.add(id);
          // Logout returns before the slow save; cleanup is still ordered before
          // a new same-owner persistence operation, not reported as completed I/O.
          await old.clearForSessionOwner(_hash('tokA'));
          expect(port.deletedIds, isEmpty);
          expect(port.deactivatedIds, [id]);
          expect(await db.allRows(), hasLength(1));
          port.fileStarted = null;
          port.fileGate = null;
          final applied = Completer<XbSyncOutcome>();
          final next = sut(enc, flavorId: brand, onOutcome: (outcome, _) {
            if (outcome != XbSyncOutcome.refreshQueued && !applied.isCompleted) applied.complete(outcome);
          });
          expect(await next.sync().timeout(const Duration(seconds: 2)), XbSyncOutcome.refreshQueued);
          expect(db.profileMutations.pendingFor(brand, _hash('tokA')), 2);
          expect(applied.isCompleted, isFalse);
          gate.complete();
          expect(
            await oldFlight,
            cleanupFails ? XbSyncOutcome.failed : XbSyncOutcome.skipped,
          );
          expect(await applied.future.timeout(const Duration(seconds: 2)), XbSyncOutcome.ok);
          final nextId = (await db.allRows()).single.profileId;
          expect(port.profiles.keys, [nextId]);
          if (cleanupFails) expect(nextId, id);
          port.failingDeletes.clear();
          expect(await next.sync(), XbSyncOutcome.ok);
          expect(port.profiles.keys, [nextId]);
          await next.clearForSessionOwner(_hash('tokA'));
          expect(port.profiles, isEmpty);
          expect(await db.allRows(), isEmpty);
        },
      );
    }
  }

  for (final brand in ['brand_a', 'brand_b']) {
    test(
      '$brand recovery ownership survives token replacement before logout',
      () async {
        final tokens = FakeTokenStorage(initialToken: 'tokA');
        final service = sut(
          encWith(_StubAdapter((_) async => _plain(cipher))),
          flavorId: brand,
          tokenStorage: tokens,
        );
        expect(await service.sync(), XbSyncOutcome.ok);
        expect(port.savedOwner?.flavor, brand);
        expect(port.savedOwner?.ownerHash, _hash('tokA'));
        await tokens.writeToken('tokB');
        await service.clearForSessionOwner(_hash('tokA'));
        expect(port.deletedOwner?.flavor, brand);
        expect(port.deletedOwner?.ownerHash, _hash('tokA'));
      },
    );
    test(
      '$brand transient validation recovery is bounded and keeps one profile',
      () async {
        final adapter = _StubAdapter((_) async => _plain(cipher));
        final s = sut(
          encWith(adapter),
          flavorId: brand,
          retryDelays: const [
            Duration(milliseconds: 10),
            Duration(milliseconds: 10),
          ],
        );
        port.writeError = const ProfileValidationUnavailable('core not ready');
        expect(await s.sync(), XbSyncOutcome.coreUnavailable);
        port.writeError = null;
        s.recoverPending();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        verify(() => service.getSubscribeUrl()).called(1);
        expect(adapter.hits, hasLength(1));
        expect(port.fileCalls, 2);
        expect((await db.allRows()).length, 1);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(port.fileCalls, 2);
      },
    );
    test(
      '$brand permanent validation unavailability stops after two retries',
      () async {
        final s = sut(
          encWith(_StubAdapter((_) async => _plain(cipher))),
          flavorId: brand,
          retryDelays: const [
            Duration(milliseconds: 10),
            Duration(milliseconds: 10),
          ],
        );
        port.writeError = const ProfileValidationUnavailable('core not ready');
        expect(await s.sync(), XbSyncOutcome.coreUnavailable);
        await Future<void>.delayed(const Duration(milliseconds: 160));
        s.recoverPending();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(port.fileCalls, 3);
        when(() => service.getSubscribeUrl()).thenThrow(StateError('offline'));
        port.writeError = null;
        await s.onCoreReady();
        expect(port.fileCalls, 4);
        expect(port.profiles, hasLength(1));
        verify(() => service.getSubscribeUrl()).called(1);
      },
    );
    test('$brand manual refresh drops the old candidate even if the new download fails', () async {
      var offline = false;
      final adapter = _StubAdapter((options) async {
        if (offline) throw DioException(requestOptions: options);
        return _plain(cipher);
      });
      final sync = sut(encWith(adapter), flavorId: brand);
      port.writeError = const ProfileValidationUnavailable('core not ready');
      expect(await sync.sync(), XbSyncOutcome.coreUnavailable);
      port.writeError = null;
      offline = true;
      expect(await sync.sync(force: true), XbSyncOutcome.failed);
      await sync.onCoreReady();
      expect(port.profiles, isEmpty);
      expect(port.fileCalls, 1);
      expect(adapter.hits.length, 2);
    });
    test('$brand validation retry cannot cross session or disposal', () async {
      var revision = 1;
      final s = sut(
        encWith(_StubAdapter((_) async => _plain(cipher))),
        flavorId: brand,
        sessionRevision: () => revision,
        retryDelays: const [Duration(milliseconds: 10)],
      );
      port.writeError = const ProfileValidationUnavailable('core not ready');
      expect(await s.sync(), XbSyncOutcome.coreUnavailable);
      revision++;
      s.recoverPending();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(port.fileCalls, 1);
      s.dispose();
    });
    for (final end in ['dispose', 'token_change']) {
      test('$brand validation retry stops on $end', () async {
        final tokens = FakeTokenStorage(initialToken: 'tokA');
        final s = sut(
          encWith(_StubAdapter((_) async => _plain(cipher))),
          flavorId: brand,
          tokenStorage: tokens,
          retryDelays: const [Duration(seconds: 60)],
        );
        port.writeError = const ProfileValidationUnavailable('core not ready');
        expect(await s.sync(), XbSyncOutcome.coreUnavailable);
        if (end == 'dispose') {
          s.dispose();
        } else {
          await tokens.writeToken('tokB');
        }
        s.recoverPending();
        await Future<void>.delayed(Duration.zero);
        expect(port.fileCalls, 1);
      });
    }
    test(
      '$brand invalid config is not treated as transient core failure',
      () async {
        final s = sut(
          encWith(_StubAdapter((_) async => _plain(cipher))),
          flavorId: brand,
          retryDelays: const [Duration(milliseconds: 10)],
        );
        port.writeError = StateError('invalid configuration');
        expect(await s.sync(), XbSyncOutcome.failed);
        s.recoverPending();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(port.fileCalls, 1);
      },
    );
  }

  test('a malformed mirror cannot disable a valid peer retry or duplicate writes', () async {
    final success = Completer<void>();
    var requests = 0;
    final adapter = _StubAdapter((options) async {
      if (++requests == 1) {
        throw DioException(requestOptions: options, type: DioExceptionType.receiveTimeout);
      }
      return _plain(cipher);
    });
    final s = sut(
      encWith(adapter),
      endpoints: () => const [
        BootstrapEndpoint(url: 'https://bad.test/%FF'),
        BootstrapEndpoint(url: 'https://good.test/ds'),
      ],
      retryDelays: const [Duration(milliseconds: 10)],
      onOutcome: (outcome, _) {
        if (outcome == XbSyncOutcome.ok && !success.isCompleted) success.complete();
      },
    );
    expect(await s.sync(), XbSyncOutcome.failed);
    await success.future.timeout(const Duration(seconds: 3));
    expect(adapter.hits, ['good.test', 'good.test']);
    expect(port.fileCalls, 1);
    expect(port.profiles, hasLength(1));
  });

  test('网络失败自动恢复且仅写一次 Profile，成功后停止重试', () async {
    var requests = 0;
    final adapter = _StubAdapter((o) async {
      requests++;
      if (requests == 1) throw DioException(requestOptions: o);
      return _plain(cipher);
    });
    final s = sut(
      encWith(adapter),
      retryDelays: const [
        Duration(milliseconds: 10),
        Duration(milliseconds: 10),
      ],
    );
    expect(await s.sync(), XbSyncOutcome.failed);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(requests, 2);
    expect(
      await db.findProfileId(
        flavorId: 'brandA',
        userIdHash: userIdHashFromToken('tokA'),
      ),
      isNotNull,
    );
  });

  test('持续网络失败最多自动重试两次，恢复事件不能无限续期', () async {
    var requests = 0;
    final s = sut(
      encWith(
        _StubAdapter((o) async {
          requests++;
          throw DioException(requestOptions: o);
        }),
      ),
      retryDelays: const [
        Duration(milliseconds: 10),
        Duration(milliseconds: 10),
      ],
    );
    expect(await s.sync(), XbSyncOutcome.failed);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    s.recoverPending();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(requests, 3);
    await s.recoverNetwork(1);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(requests, 6, reason: 'new verified network grants one bounded retry budget');
    await s.recoverNetwork(1);
    expect(requests, 6);
  });

  test('等待重试期间换会话，不再发旧请求', () async {
    var revision = 1;
    var requests = 0;
    final s = sut(
      encWith(
        _StubAdapter((o) async {
          requests++;
          throw DioException(requestOptions: o);
        }),
      ),
      sessionRevision: () => revision,
      retryDelays: const [Duration(milliseconds: 20)],
    );
    expect(await s.sync(), XbSyncOutcome.failed);
    revision++;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(requests, 1);
  });

  test('明确业务失败不自动重试，恢复事件也不新建重试', () async {
    var requests = 0;
    final s = sut(
      encWith(
        _StubAdapter((o) async {
          requests++;
          return ResponseBody.fromString('{"code":40305}', 403);
        }),
      ),
      retryDelays: const [Duration(milliseconds: 10)],
    );
    expect(await s.sync(), XbSyncOutcome.noSubscription);
    await s.recoverNetwork(1);
    s.recoverPending();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(requests, 1);
  });

  test('换号后恢复事件不能绕过原重试的会话归属', () async {
    var revision = 1;
    var requests = 0;
    final s = sut(
      encWith(
        _StubAdapter((o) async {
          requests++;
          throw DioException(requestOptions: o);
        }),
      ),
      sessionRevision: () => revision,
      retryDelays: const [Duration(seconds: 1)],
    );
    await s.sync();
    revision++;
    s.recoverPending();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(requests, 1);
  });

  test('dispose 取消重试计时器', () async {
    var requests = 0;
    final s = sut(
      encWith(
        _StubAdapter((o) async {
          requests++;
          throw DioException(requestOptions: o);
        }),
      ),
      retryDelays: const [Duration(milliseconds: 20)],
    );
    await s.sync();
    s.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(requests, 1);
  });

  test('主路径：getSubscribeUrl → 拉密文解密 → putFileProfile + 写索引', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    final r = await s.sync(force: true);
    expect(r, XbSyncOutcome.ok);
    expect(port.fileCalls, 1);
    final id = await db.findProfileId(
      flavorId: 'brandA',
      userIdHash: _hash('tokA'),
    );
    expect(id, isNotNull);
  });

  test('不调 checkLogin（已移除）', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    await s.sync(force: true);
    verifyNever(() => service.checkLogin());
  });

  test('去重：第二次 sync 命中索引 → 原地覆写同一 profile（不新建）', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    await s.sync(force: true);
    final firstId = await db.findProfileId(
      flavorId: 'brandA',
      userIdHash: _hash('tokA'),
    );
    await s.sync(force: true);
    final secondId = await db.findProfileId(
      flavorId: 'brandA',
      userIdHash: _hash('tokA'),
    );
    expect(secondId, firstId); // 同一 profile
    expect(port.profiles.length, 1); // 没新增
    expect(port.fileCalls, 2);
  });

  test('候选 failOver：首发挂 → 顺位第二个成功', () async {
    final adapter = _StubAdapter((opts) async {
      if (opts.uri.host == '1.1.1.1') {
        throw DioException(requestOptions: opts);
      }
      return _plain(cipher);
    });
    final s = sut(
      encWith(adapter),
      candidates: ['https://1.1.1.1', 'https://2.2.2.2'],
    );
    final r = await s.sync(force: true);
    expect(r, XbSyncOutcome.ok);
    expect(adapter.hits, ['1.1.1.1', '2.2.2.2']);
  });

  for (final base in ['https://mirror.test', 'https://[::1]:8443']) {
    test('subscription remembers the actual configured path under $base', () async {
      final race = EndpointRaceController(probe: (url) async => url == base);
      addTearDown(race.dispose);
      final entries = [base, '$base/ds', '$base/tenant/ds'];
      final pool = [for (final e in entries) BootstrapEndpoint(url: e)];
      race.seedEndpoints([], pool);
      await race.raceSubscription(pool);
      expect(race.currentSubscriptionEndpoint, base);
      final paths = <String>[];
      var preferredPath = '/tenant/ds/';
      final adapter = _StubAdapter((opts) async {
        paths.add(opts.uri.path);
        if (!opts.uri.path.startsWith(preferredPath)) {
          throw DioException(requestOptions: opts);
        }
        return _plain(cipher);
      });
      final s = sut(
        encWith(adapter),
        endpoints: race.subscriptionEndpoints,
        captureWinnerRecorder: race.captureSubscriptionWinnerRecorder,
      );
      expect(await s.sync(force: true), XbSyncOutcome.ok);
      expect(race.currentSubscriptionEndpoint, entries.last);
      expect(race.subscriptionCandidates().first, entries.last);
      final downloadCount = paths.length;
      await race.raceSubscription(pool);
      expect(paths, hasLength(downloadCount), reason: 'probing must not download a subscription');
      expect(race.currentSubscriptionEndpoint, entries.last);
      preferredPath = '/ds/';
      expect(await s.sync(force: true), XbSyncOutcome.ok);
      expect(paths[downloadCount], startsWith('/tenant/ds/'));
      expect(race.currentSubscriptionEndpoint, entries[1]);
      expect(race.subscriptionCandidates().first, entries[1]);
      expect(port.fileCalls, 2);
    });
  }
  for (final vpn in [false, true]) {
    test('removed mirror is skipped before dispatch, VPN=$vpn', () async {
      const live = BootstrapEndpoint(url: 'https://live.test/ds');
      var pool = [
        for (final name in ['a', 'b'])
          BootstrapEndpoint(url: 'https://$name.test', region: BootstrapRegion.overseas),
        const BootstrapEndpoint(url: 'https://retired.test/ds'),
        live,
      ];
      final started = Completer<void>();
      final release = Completer<void>();
      var waiting = 0;
      final adapter = _StubAdapter((opts) async {
        if (opts.uri.host == 'live.test') return _plain(cipher);
        if (++waiting == 2) started.complete();
        await release.future;
        throw DioException(requestOptions: opts);
      });
      final s = sut(encWith(adapter), endpoints: () => pool, vpnActive: () => vpn);
      final pending = s.sync(force: true);
      await started.future.timeout(const Duration(seconds: 3));
      pool = [live];
      release.complete();
      expect(await pending, XbSyncOutcome.ok);
      expect(adapter.hits, ['a.test', 'b.test', 'live.test']);
    });
  }

  test('onWinnerHost 回调命中 host', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    String? winner;
    final s = sut(
      encWith(adapter),
      candidates: ['https://2.2.2.2'],
      onWinnerHost: (h) => winner = h,
    );
    await s.sync(force: true);
    expect(winner, 'https://2.2.2.2');
  });

  test('single-flight：并发 sync 复用同一 in-flight（force=false 不补刀）', () async {
    var calls = 0;
    when(() => service.getSubscribeUrl()).thenAnswer((_) async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return XbResult.success('https://orig.com/thunder/tok');
    });
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    final results = await Future.wait([s.sync(), s.sync(), s.sync()]);
    expect(results, everyElement(XbSyncOutcome.ok));
    expect(calls, 1);
  });

  for (final scenario in ['queued', 'sent', 'receipt', 'offline', 'switched']) {
    test('payment requires metadata issued after confirmation: $scenario', () async {
      final started = [Completer<void>(), Completer<void>()];
      final release = [Completer<void>(), Completer<void>()];
      var reads = 0;
      var revision = 1;
      var paid = false;
      when(() => service.getSubscribeUrl()).thenAnswer((_) async {
        final index = reads++;
        final host = paid ? 'paid.example' : 'old.example';
        if (index < started.length) {
          started[index].complete();
          await release[index].future;
        }
        return XbResult.success('https://$host/thunder/tok');
      });
      final adapter = _StubAdapter((_) async => _plain(cipher));
      final token = _CheckpointTokenStorage();
      final sync = sut(encWith(adapter), tokenStorage: token,
          sessionRevision: () => revision, validationCoreReady: () => true);
      final first = sync.sync();
      await started[0].future;
      final joined = <Future<XbSyncOutcome>>[];
      if (scenario == 'receipt') {
        token.fail = (_) => port.profiles.isNotEmpty;
        release[0].complete();
        expect(await first, XbSyncOutcome.confirmationPending);
        token.fail = null;
        joined.add(sync.sync(force: true));
      } else {
        joined.addAll([first, sync.sync(force: true)]);
        if (scenario == 'queued') {
          paid = true;
          joined.add(sync.syncAfterPayment());
        }
        release[0].complete();
      }
      await started[1].future;
      if (!paid) {
        paid = true;
        joined.addAll([sync.syncAfterPayment(), sync.syncAfterPayment()]);
      }
      joined.add(sync.sync(force: true));
      if (scenario == 'switched') revision++;
      if (scenario == 'offline') {
        port.writeError = const ProfileValidationUnavailable('offline core');
      }
      release[1].complete();
      final outcomes = await Future.wait(joined);
      if (scenario == 'switched') {
        expect(outcomes, everyElement(XbSyncOutcome.skipped));
        expect(reads, 2);
        expect(adapter.hits, ['old.example']);
      } else {
        if (scenario == 'offline') {
          expect(outcomes, everyElement(XbSyncOutcome.coreUnavailable));
          port.writeError = null;
          await sync.onCoreReady();
          expect(port.fileCalls, 4); // Three downloads and one local replay.
        } else {
          expect(outcomes, everyElement(XbSyncOutcome.ok));
        }
        expect(reads, scenario == 'queued' ? 2 : 3);
        expect(adapter.hits, [
          'old.example',
          if (scenario != 'queued') 'old.example',
          'paid.example',
        ]);
      }
    });
  }

  test('refresh during the follow-up keeps its candidate for offline validation', () async {
    final started = [Completer<void>(), Completer<void>()];
    final gates = [Completer<void>(), Completer<void>()];
    var downloads = 0;
    final sync = sut(encWith(_StubAdapter((_) async {
      final index = downloads++;
      started[index].complete();
      await gates[index].future;
      return _plain(cipher);
    })));
    final first = sync.sync();
    await started[0].future;
    final second = sync.sync(force: true);
    gates[0].complete();
    await started[1].future;
    final third = sync.sync(force: true);
    port.writeError = const ProfileValidationUnavailable('offline core');
    gates[1].complete();
    expect(await Future.wait([first, second, third]), everyElement(XbSyncOutcome.coreUnavailable));
    port.writeError = null;
    await sync.onCoreReady();
    expect(port.fileCalls, 3);
    expect(downloads, 2);
  });

  test('late retry ownership check cannot redownload after core recovery succeeds', () async {
    final tokens = _PausedTokenRead();
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final sync = sut(encWith(adapter), tokenStorage: tokens,
        retryDelays: const [Duration(minutes: 1)]);
    port.writeError = const ProfileValidationUnavailable('offline core');
    expect(await sync.sync(), XbSyncOutcome.coreUnavailable);
    final gate = tokens.nextRead = Completer<void>();
    sync.recoverPending();
    expect(tokens.nextRead, isNull); // The timer path is checking ownership.
    port.writeError = null;
    await sync.onCoreReady();
    expect(port.profiles, hasLength(1));
    gate.complete();
    await pumpEventQueue();
    expect(adapter.hits, hasLength(1));
    expect(port.fileCalls, 2);
  });

  test('force 队列：in-flight 期间 force → 完成后补一次（上限 1）', () async {
    var calls = 0;
    when(() => service.getSubscribeUrl()).thenAnswer((_) async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return XbResult.success('https://orig.com/thunder/tok');
    });
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    final first = s.sync();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final forced = s.sync(force: true);
    await Future.wait([first, forced]);
    expect(calls, 2);
  });

  test('无套餐（后端 40305）→ noSubscription', () async {
    final adapter = _StubAdapter(
      (_) async =>
          ResponseBody.fromString('{"code":40305,"message":"无有效套餐"}', 403),
    );
    final s = sut(encWith(adapter), candidates: ['https://1.1.1.1']);
    final r = await s.sync();
    expect(r, XbSyncOutcome.noSubscription);
  });

  test('鉴权失败（后端 40302）→ authExpired', () async {
    // 40301/40302/40303 = 真·token 问题 → authExpired（subscribe 端点权威，无需回查用户信息）。
    final adapter = _StubAdapter(
      (_) async => ResponseBody.fromString(
        '{"code":40302,"message":"invalid token"}',
        403,
      ),
    );
    final s = sut(encWith(adapter), candidates: ['https://1.1.1.1']);
    final r = await s.sync();
    expect(r, XbSyncOutcome.authExpired);
  });

  test('套餐过期（后端 40304）→ subscriptionExpired（不再误报 authExpired）', () async {
    // 回归「套餐过期被判登录已过期」：插件对过期套餐回独立码 40304 → subscriptionExpired。
    final adapter = _StubAdapter(
      (_) async => ResponseBody.fromString(
        '{"code":40304,"message":"subscription expired"}',
        403,
      ),
    );
    final s = sut(encWith(adapter), candidates: ['https://1.1.1.1']);
    final r = await s.sync();
    expect(r, XbSyncOutcome.subscriptionExpired);
  });

  test('流量耗尽（后端 40307，v1.1.0）→ trafficExhausted', () async {
    final adapter = _StubAdapter(
      (_) async => ResponseBody.fromString(
        '{"code":40307,"message":"traffic exhausted"}',
        403,
      ),
    );
    final s = sut(encWith(adapter), candidates: ['https://1.1.1.1']);
    final r = await s.sync();
    expect(r, XbSyncOutcome.trafficExhausted);
  });

  test('内容接口裸 401（无插件码）→ failed，不认定会话失效', () async {
    final adapter = _StubAdapter(
      (_) async => ResponseBody.fromString('unauthorized', 401),
    );
    final s = sut(encWith(adapter), candidates: ['https://1.1.1.1']);
    final r = await s.sync();
    expect(r, XbSyncOutcome.failed);
  });

  test('subscription metadata transport retries do not duplicate account reads', () async {
    when(() => service.getSubscribeUrl()).thenAnswer(
      (_) async => const XbFailure(XbNetwork(XbNetworkKind.unknown, 'offline')),
    );
    when(() => service.getSubscription()).thenAnswer(
      (_) async => const XbFailure(XbNetwork(XbNetworkKind.unknown, 'offline')),
    );
    final outcomes = <XbSyncOutcome>[];
    final sync = sut(encWith(_StubAdapter((_) async => _plain(cipher))),
        retryDelays: const [Duration(minutes: 1), Duration(minutes: 1)],
        onOutcome: (result, _) => outcomes.add(result));
    expect(await sync.sync(), XbSyncOutcome.failed);
    verifyNever(() => service.getSubscription());
    sync.recoverPending();
    await pumpEventQueue();
    verifyNever(() => service.getSubscription());
    sync.recoverPending();
    await pumpEventQueue();
    verify(() => service.getSubscribeUrl()).called(3);
    verify(() => service.getSubscription()).called(1);
    expect(outcomes, List.filled(3, XbSyncOutcome.failed));
  });

  test('cancelled metadata read does not query again or schedule recovery', () async {
    when(() => service.getSubscribeUrl()).thenAnswer(
      (_) async => const XbFailure(XbNetwork(XbNetworkKind.cancelled, 'cancelled')),
    );
    final sync = sut(encWith(_StubAdapter((_) async => _plain(cipher))),
        retryDelays: const [Duration(minutes: 1)]);
    expect(await sync.sync(), XbSyncOutcome.skipped);
    sync.recoverPending();
    await sync.recoverNetwork(1);
    await pumpEventQueue();
    verify(() => service.getSubscribeUrl()).called(1);
    verifyNever(() => service.getSubscription());
  });

  for (final duringDiagnostic in [false, true]) {
    test('HTTP 429 stops subscription recovery; diagnostic=$duringDiagnostic', () async {
      const limited = XbRateLimit(RateLimitKind.generic, null, 'Too many requests');
      when(() => service.getSubscribeUrl()).thenAnswer((_) async => XbFailure(
          duringDiagnostic ? const XbNetwork(XbNetworkKind.unknown, 'offline') : limited));
      when(() => service.getSubscription()).thenAnswer((_) async => const XbFailure(limited));
      final sync = sut(encWith(_StubAdapter((_) async => _plain(cipher))));
      expect(await sync.sync(), XbSyncOutcome.failed);
      await sync.recoverNetwork(1);
      verify(() => service.getSubscribeUrl()).called(1);
      if (duringDiagnostic) {
        verify(() => service.getSubscription()).called(1);
      } else {
        verifyNever(() => service.getSubscription());
      }
    });
  }

  test('getSubscribeUrl 失败 + 无套餐 → noSubscription', () async {
    when(() => service.getSubscribeUrl()).thenAnswer(
      (_) async => XbResult.failure(
        XbDomainError.network(XbNetworkKind.unknown, 'no url'),
      ),
    );
    when(() => service.getSubscription()).thenAnswer(
      (_) async => XbResult.success(
        const XbDomainSubscription(
          email: 'a@b.com',
          uuid: 'x',
          totalBytes: 0,
          usedBytes: 0,
        ),
      ),
    );
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    final r = await s.sync();
    expect(r, XbSyncOutcome.noSubscription);
  });

  test('getSubscribeUrl 失败 + 鉴权过期 → authExpired', () async {
    when(() => service.getSubscribeUrl()).thenAnswer(
      (_) async => XbResult.failure(XbDomainError.unauthorized('过期')),
    );
    when(() => service.getSubscription()).thenAnswer(
      (_) async => XbResult.failure(XbDomainError.unauthorized('过期')),
    );
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    final r = await s.sync();
    expect(r, XbSyncOutcome.authExpired);
  });

  test('全候选网络挂 → failed', () async {
    final adapter = _StubAdapter(
      (opts) async => throw DioException(requestOptions: opts),
    );
    final s = sut(
      encWith(adapter),
      candidates: ['https://1.1.1.1', 'https://2.2.2.2'],
    );
    final r = await s.sync(force: true);
    expect(r, XbSyncOutcome.failed);
  });

  test('clearForLogout：删 profile + 清索引', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    await s.sync(force: true);
    await s.clearForLogout(_hash('tokA'));
    final id = await db.findProfileId(
      flavorId: 'brandA',
      userIdHash: _hash('tokA'),
    );
    expect(id, isNull);
    expect(port.profiles.isEmpty, isTrue);
  });

  test('clearForCurrentUser：θ-8 登出后 sync 被 skip（不重建孤儿）', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    await s.sync(force: true); // 建立 profile
    expect(port.fileCalls, 1);
    await s.clearForCurrentUser(); // 删 profile + 置 _loggingOut
    // 登出后再 sync → skip，不重建 profile。
    final r = await s.sync(force: true);
    expect(r, XbSyncOutcome.skipped);
    expect(port.fileCalls, 1); // 未再写文件
    final id = await db.findProfileId(
      flavorId: 'brandA',
      userIdHash: _hash('tokA'),
    );
    expect(id, isNull); // 索引未被重建
  });

  test('clearForCurrentUser：不阻塞——在途 sync 慢也立即返回', () async {
    final started = Completer<void>();
    final gate = Completer<void>();
    when(() => service.getSubscribeUrl()).thenAnswer((_) async {
      started.complete();
      await gate.future;
      return XbResult.success('https://orig.com/thunder/tok');
    });
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    final syncing = s.sync(force: true);
    await started.future;
    await s.clearForCurrentUser().timeout(const Duration(milliseconds: 500));
    gate.complete();
    expect(await syncing, XbSyncOutcome.skipped);
    expect(port.fileCalls, 0);
  });

  test('Token 已清后仍按旧归属清理所有重复索引，保留手工与其他账号配置', () async {
    final storage = FakeTokenStorage(initialToken: 'tokA');
    final s = sut(
      encWith(_StubAdapter((_) async => _plain(cipher))),
      tokenStorage: storage,
    );
    port.profiles.addAll({1: 'owned', 2: 'duplicate', 3: 'other', 4: 'manual'});
    port.profiles[5] = 'other flavor';
    await db.putIndex(
      profileId: 1,
      flavorId: 'brandA',
      userIdHash: _hash('tokA'),
    );
    await seedLegacyDuplicate(db, 2, 'brandA', _hash('tokA'));
    await db.putIndex(
      profileId: 3,
      flavorId: 'brandA',
      userIdHash: _hash('tokB'),
    );
    await db.putIndex(
      profileId: 5,
      flavorId: 'brandB',
      userIdHash: _hash('tokA'),
    );
    await storage.deleteToken();

    await s.clearForSessionOwner(_hash('tokA'));

    expect(port.profiles.keys, unorderedEquals([3, 4, 5]));
    expect((await db.allRows()).map((row) => row.profileId), [3, 5]);
    expect(await s.sync(), XbSyncOutcome.skipped);
  });

  for (final fail in [false, true]) {
    test('deferred logout reports final disk cleanup separately: fail=$fail', () async {
      final s = sut(encWith(_StubAdapter((_) async => _plain(cipher))));
      final owner = _hash('tokA');
      port.profiles[1] = 'owned';
      if (fail) port.failingDeletes.add(1);
      await db.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
      final gate = Completer<void>();
      final pending = db.profileMutations.run('brandA', owner, () => gate.future);
      await s.clearForSessionOwner(owner).timeout(const Duration(seconds: 2));
      expect(port.deletedIds, isEmpty);
      final result = s.deferredSessionCleanup;
      gate.complete();
      await pending;
      expect(await result, !fail);
      expect((await db.allRows()).isNotEmpty, fail);
    });
  }

  test('busy logout retains failed stops and deletes other owned records only', () async {
    final old = sut(encWith(_StubAdapter((_) async => _plain(cipher))));
    final owner = _hash('tokA');
    port.profiles.addAll({
      1: 'selected', 2: 'duplicate', 3: 'other', 4: 'manual', 5: 'other flavor',
      6: 'another failed stop', 7: 'failed delete',
    });
    port.selectedProfileId = 1;
    await db.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
    await seedLegacyDuplicate(db, 2, 'brandA', owner);
    await db.putIndex(profileId: 3, flavorId: 'brandA', userIdHash: _hash('tokB'));
    await db.putIndex(profileId: 5, flavorId: 'brandB', userIdHash: owner);
    await seedLegacyDuplicate(db, 6, 'brandA', owner);
    await seedLegacyDuplicate(db, 7, 'brandA', owner);
    final first = StateError('failed stop');
    port.onDeactivate = (id) async {
      if (id == 1) throw first;
      if (id == 6) throw StateError('second failed stop');
    };
    port.failingDeletes.add(7);
    final release = Completer<void>();
    final pending = db.profileMutations.run('brandA', owner, () async {
      await release.future;
      // The write already holding the lane may reserve another ID after stop.
      await seedLegacyDuplicate(db, 8, 'brandA', owner);
      port.profiles[8] = 'late reservation';
    });
    final logout = old.clearForSessionOwner(owner);
    await expectLater(logout.timeout(const Duration(seconds: 2)), throwsA(same(first)));
    expect(port.deactivatedIds, [1, 2, 6, 7]);
    expect(port.deletedIds, isEmpty);
    expect(old.clearForSessionOwner(owner), same(logout));
    release.complete();
    await pending;
    expect(await old.deferredSessionCleanup, isFalse);
    expect(port.deletedIds, [2, 7, 8]);
    expect(port.selectedProfileId, 1);
    expect(port.profiles.keys, unorderedEquals([1, 3, 4, 5, 6, 7]));
    expect((await db.allRows()).map((row) => row.profileId), unorderedEquals([1, 3, 5, 6, 7]));
  });

  for (final (withStop, reassigned) in [
    for (final withStop in [false, true])
      for (final reassigned in [false, true]) (withStop, reassigned),
  ]) {
    final phase = withStop ? 'after stop' : 'without logout';
    test('cancelled writer rechecks ownership $phase; reassigned=$reassigned', () async {
      final owner = _hash('tokA');
      await db.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
      port.profiles[1] = 'selected';
      port.selectedProfileId = 1;
      final started = port.fileStarted = Completer<void>();
      final write = port.fileGate = Completer<void>();
      final stopping = Completer<void>(), stop = Completer<void>();
      port.onDeactivate = (_) {
        stopping.complete();
        return stop.future;
      };
      final enc = encWith(_StubAdapter((_) async => _plain(cipher)));
      final old = sut(enc);
      final flight = old.sync();
      await started.future;
      old.dispose();
      final ending = withStop ? sut(enc) : null;
      final logout = ending?.clearForSessionOwner(owner);
      if (withStop) {
        await stopping.future;
        write.complete();
        await pumpEventQueue();
      }
      await db.deleteByProfileId(1);
      if (reassigned) {
        await db.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: _hash('tokB'));
      }
      port.profiles[1] = reassigned ? 'other' : 'manual';
      if (!withStop) write.complete();
      stop.complete();
      await logout;
      expect(await flight, XbSyncOutcome.skipped);
      if (ending != null) expect(await ending.deferredSessionCleanup, isTrue);
      expect(port.deletedIds, isEmpty);
      expect(port.profiles[1], reassigned ? 'other' : 'manual');
      expect((await db.allRows()).map((row) => row.userIdHash), [if (reassigned) _hash('tokB')]);
    });
  }

  for (final (brand, replace) in [
    for (final brand in ['brand_a', 'brand_b'])
      for (final replace in [false, true]) (brand, replace),
  ]) {
    final label = replace ? '$brand replacement service' : brand;
    test('$label failed stop protects a cancelled write until same-owner login', () async {
      final owner = _hash('tokA');
      await db.putIndex(profileId: 1, flavorId: brand, userIdHash: owner);
      await seedLegacyDuplicate(db, 2, brand, owner);
      port.profiles.addAll({1: 'selected', 2: 'duplicate'});
      port.selectedProfileId = 1;
      final started = port.fileStarted = Completer<void>();
      final write = port.fileGate = Completer<void>();
      final stopping = Completer<void>(), stop = Completer<void>();
      port.onDeactivate = (id) async {
        if (id != 1) return;
        stopping.complete();
        await stop.future;
        throw StateError('failed stop');
      };
      final enc = encWith(_StubAdapter((_) async => _plain(cipher)));
      final old = sut(enc, flavorId: brand);
      final flight = old.sync();
      await started.future;
      if (replace) old.dispose();
      final ending = replace ? sut(enc, flavorId: brand) : old;
      final logout = expectLater(ending.clearForSessionOwner(owner), throwsStateError);
      await stopping.future;
      port.fileStarted = null;
      port.fileGate = null;
      write.complete();
      await pumpEventQueue();
      expect(port.deletedIds, isEmpty);
      final applied = Completer<XbSyncOutcome>();
      final next = sut(enc, flavorId: brand, onOutcome: (outcome, _) {
        if (outcome != XbSyncOutcome.refreshQueued) applied.complete(outcome);
      });
      expect(await next.sync(), XbSyncOutcome.refreshQueued);
      expect(port.fileCalls, 1);
      stop.complete();
      await logout;
      expect(await flight, XbSyncOutcome.skipped);
      expect(await ending.deferredSessionCleanup, isFalse);
      expect(await applied.future.timeout(const Duration(seconds: 2)), XbSyncOutcome.ok);
      await expectLater(ending.clearForSessionOwner(owner), throwsStateError);
      expect(port.deletedIds, [2]);
      expect(port.profiles.keys, [1]);
      expect(port.profiles[1], startsWith('file:'));
      expect((await db.allRows()).single.profileId, 1);
      // The failed stop must not protect a later session's cancelled write.
      final again = port.fileStarted = Completer<void>();
      final release = port.fileGate = Completer<void>();
      final later = next.sync();
      await again.future;
      next.dispose();
      release.complete();
      expect(await later, XbSyncOutcome.skipped);
      expect(port.deletedIds, [2, 1]);
      expect(await db.allRows(), isEmpty);
    });
  }

  test('清理失败保留该索引且继续清理其他归属记录，向调用者报告失败', () async {
    final s = sut(encWith(_StubAdapter((_) async => _plain(cipher))));
    port.profiles.addAll({1: 'owned', 2: 'owned'});
    port.failingDeletes.add(1);
    await db.putIndex(
      profileId: 1,
      flavorId: 'brandA',
      userIdHash: _hash('tokA'),
    );
    await seedLegacyDuplicate(db, 2, 'brandA', _hash('tokA'));

    await expectLater(
      s.clearForSessionOwner(_hash('tokA')),
      throwsA(isA<StateError>()),
    );

    expect(port.profiles.keys, [1]);
    expect((await db.allRows()).map((row) => row.profileId), [1]);
    expect(port.deletedIds, [1, 2]);
  });

  test('重复结束会话通知复用已完成清理，不删除同归属新会话的 Profile', () async {
    final s = sut(encWith(_StubAdapter((_) async => _plain(cipher))));
    port.profiles[1] = 'old session';
    await db.putIndex(
      profileId: 1,
      flavorId: 'brandA',
      userIdHash: _hash('tokA'),
    );
    await Future.wait([
      s.clearForSessionOwner(_hash('tokA')),
      s.clearForSessionOwner(_hash('tokA')),
    ]);
    expect(port.deletedIds, [1]);
    port.profiles[2] = 'new session';
    await seedLegacyDuplicate(db, 2, 'brandA', _hash('tokA'));

    await s.clearForSessionOwner(_hash('tokA'));

    expect(port.profiles.keys, [2]);
    expect(port.deletedIds, [1]);
    expect((await db.allRows()).map((row) => row.profileId), [2]);
  });

  test('A 的订阅 URL 晚到 B 登录后被丢弃，不下载、不写 Profile', () async {
    final storage = FakeTokenStorage(initialToken: 'tokA');
    var revision = 1;
    final started = Completer<void>();
    final url = Completer<XbResult<String>>();
    when(() => service.getSubscribeUrl()).thenAnswer((_) {
      started.complete();
      return url.future;
    });
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(
      encWith(adapter),
      tokenStorage: storage,
      sessionRevision: () => revision,
    );
    final syncing = s.sync();
    await started.future;
    await storage.writeToken('tokB');
    revision++;
    url.complete(XbResult.success('https://orig.com/thunder/tokenA'));

    expect(await syncing, XbSyncOutcome.skipped);
    expect(adapter.hits, isEmpty);
    expect(port.fileCalls, 0);
    expect(await db.allRows(), isEmpty);
  });

  test('下载在途退出后晚到结果被丢弃，force 队列不重跑且不回馈 host', () async {
    final downloaded = Completer<void>();
    final response = Completer<ResponseBody>();
    final adapter = _StubAdapter((_) {
      downloaded.complete();
      return response.future;
    });
    var winners = 0;
    final s = sut(encWith(adapter), onWinnerHost: (_) => winners++);
    final syncing = s.sync();
    await downloaded.future;
    final queued = s.sync(force: true);
    await s.clearForSessionOwner(_hash('tokA'));
    response.complete(_plain(cipher));

    expect(await syncing, XbSyncOutcome.skipped);
    expect(await queued, XbSyncOutcome.skipped);
    expect(port.fileCalls, 0);
    expect(winners, 0);
    verify(() => service.getSubscribeUrl()).called(1);
  });

  test('Profile 校验期间退出后晚到写入被 guard 拒绝，不激活或重建索引', () async {
    port.fileStarted = Completer<void>();
    port.fileGate = Completer<void>();
    final s = sut(encWith(_StubAdapter((_) async => _plain(cipher))));
    final syncing = s.sync();
    await port.fileStarted!.future;
    await s.clearForSessionOwner(_hash('tokA'));
    port.fileGate!.complete();

    expect(await syncing, XbSyncOutcome.skipped);
    expect(port.profiles, isEmpty);
    expect(await db.allRows(), isEmpty);
  });

  test('退出发生在外挂索引提交期间，提交后撤销旧 Profile 和晚到索引', () async {
    await db.close();
    final blockedDb = _BlockedIndexDatabase();
    db = blockedDb;
    final s = sut(encWith(_StubAdapter((_) async => _plain(cipher))));
    final syncing = s.sync();
    await blockedDb.indexStarted.future;
    await s.clearForSessionOwner(_hash('tokA'));
    blockedDb.indexGate.complete();

    expect(await syncing, XbSyncOutcome.skipped);
    expect(port.profiles, isEmpty);
    expect(await db.allRows(), isEmpty);
  });

  test('无会话版本注入时下载后仍核对旧 Token 归属，不写入 B 账号', () async {
    final storage = FakeTokenStorage(initialToken: 'tokA');
    final started = Completer<void>();
    final response = Completer<ResponseBody>();
    final adapter = _StubAdapter((_) {
      started.complete();
      return response.future;
    });
    final s = sut(encWith(adapter), tokenStorage: storage);
    final syncing = s.sync();
    await started.future;
    await storage.writeToken('tokB');
    response.complete(_plain(cipher));

    expect(await syncing, XbSyncOutcome.skipped);
    expect(port.fileCalls, 0);
    expect(await db.allRows(), isEmpty);
  });

  test('validateProfileIndex：孤儿索引清理', () async {
    final adapter = _StubAdapter((_) async => _plain(cipher));
    final s = sut(encWith(adapter));
    await s.sync(force: true);
    port.profiles.clear(); // FlClash 侧删了 profile
    await s.validateProfileIndex();
    expect(await db.allRows(), isEmpty);
  });
}

String _hash(String token) => userIdHashFromToken(token);

// Seed data produced by schema 1 without weakening the schema 2 under test.
Future<void> seedLegacyDuplicate(
  XboardDatabase db,
  int id,
  String flavor,
  String owner,
) async {
  final row = await db
      .customSelect(
        "SELECT sql FROM sqlite_master WHERE name = 'xboard_index_owner_insert'",
      )
      .getSingle();
  final sql = row.read<String>('sql');
  await db.customStatement('DROP TRIGGER xboard_index_owner_insert');
  try {
    await db.putIndex(profileId: id, flavorId: flavor, userIdHash: owner);
  } finally {
    await db.customStatement(sql);
  }
}
