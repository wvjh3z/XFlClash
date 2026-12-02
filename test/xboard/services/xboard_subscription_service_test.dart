/// R4.6 — XboardSubscriptionService 文件化加密订阅：single-flight + force 队列 +
/// 拉密文→解密→putFileProfile + 候选 failOver + 错误分流 + logout/孤儿对账。
library;

import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/xboard/config/bootstrap_constants.dart';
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
  final List<int> deletedIds = [];
  final List<int> deactivatedIds = [];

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
    return id;
  }

  @override
  Future<void> deactivateProfile(int profileId) async {
    deactivatedIds.add(profileId);
  }

  @override
  Future<void> deleteProfile(
    int profileId, {
    ProfileRecoveryOwner? recoveryOwner,
  }) async {
    deletedOwner = recoveryOwner;
    deletedIds.add(profileId);
    if (failingDeletes.contains(profileId)) throw StateError('delete failed');
    profiles.remove(profileId);
  }

  @override
  List<int> currentProfileIds() => profiles.keys.toList();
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

  XboardSubscriptionService sut(
    EncryptedSubscriptionService enc, {
    List<String> candidates = const [],
    void Function(String)? onWinnerHost,
    void Function(String)? Function()? captureWinnerRecorder,
    bool Function()? vpnActive,
    FakeTokenStorage? tokenStorage,
    int Function()? sessionRevision,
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
      onOutcome: onOutcome,
      retryDelays: retryDelays,
      subscriptionCandidates: () => candidates,
      onWinnerHost: onWinnerHost,
      captureWinnerRecorder: captureWinnerRecorder,
      vpnActive: vpnActive,
      flavorId: flavorId,
    );
    addTearDown(instance.dispose);
    return instance;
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
        expect(await s.sync(), XbSyncOutcome.failed);
        expect(
          await db.findProfileIds(flavorId: brand, userIdHash: _hash('tokA')),
          [1, 2],
        );
        expect(port.fileCalls, 0);
        port.failingDeletes.clear();
        expect(await s.sync(), XbSyncOutcome.ok);
        expect(await s.sync(), XbSyncOutcome.ok);
        expect(
          await db.findProfileIds(flavorId: brand, userIdHash: _hash('tokA')),
          [1],
        );
        expect(port.profiles.keys, unorderedEquals([1, 3, 4]));
      },
    );
  }

  for (final brand in ['brand_a', 'brand_b']) {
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
          final next = sut(enc, flavorId: brand);
          var nextFinished = false;
          final nextFlight = next.sync().then((value) {
            nextFinished = true;
            return value;
          });
          // Wait until the new local operation has really queued, not an arbitrary timer.
          final watch = Stopwatch()..start();
          while (db.profileMutations.pendingFor(brand, _hash('tokA')) < 3) {
            if (watch.elapsed > const Duration(seconds: 5)) {
              fail('new persistence did not queue');
            }
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          expect(nextFinished, isFalse);
          gate.complete();
          expect(
            await oldFlight,
            cleanupFails ? XbSyncOutcome.failed : XbSyncOutcome.skipped,
          );
          expect(await nextFlight, XbSyncOutcome.ok);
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
