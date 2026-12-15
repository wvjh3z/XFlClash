/// 认证失效清理使用真实端口、内存主库和临时文件，隔离原生内核。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart' show CoreMethodException;
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart' show CoreStatus;
import 'package:fl_clash/models/core.dart' show VpnOptions;
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart'
    show appVisibleProvider, coreStatusProvider, initProvider, runningVpnOptionsProvider;
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/xboard/data/xboard_database.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/encrypted_subscription_service.dart';
import 'package:fl_clash/xboard/services/profile_start_guard.dart';
import 'package:fl_clash/xboard/services/profile_sync_port.dart';
import 'package:fl_clash/xboard/services/riverpod_profile_sync_port.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/util/pii_mask.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../_fixtures/fake_token_storage.dart';

class _Core extends Mock implements CoreHandlerInterface {}
class _Service extends Mock implements XboardService {}
class _Download extends Mock implements EncryptedSubscriptionService {}
class _VpnOptions extends Mock implements VpnOptions {}

class _Startup extends SetupAction {
  final calls = <bool>[];

  @override
  Future<void> setCoreRunning(bool running) async => calls.add(running);

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    await preloadInvoke?.call();
    return true;
  }

  @override
  void resetCoreTraffic() {}
}

class _ManualStopAction extends SetupAction {
  _ManualStopAction({this.refused = false, this.blockStart = false});

  final bool refused;
  final bool blockStart;
  final starting = Completer<void>();
  final releaseStart = Completer<void>();
  final stopping = Completer<void>();
  final release = Completer<void>();
  int stops = 0;

  @override
  Future<bool> inputsApplied() async => true;

  @override
  Future<void> setCoreRunning(bool running) async {
    if (running) {
      if (blockStart) {
        starting.complete();
        await releaseStart.future;
      }
      return;
    }
    if (++stops > 1) return;
    stopping.complete();
    await release.future;
    if (refused) {
      throw const CoreMethodException(code: 'service_refused', message: '');
    }
    throw StateError('manual disconnect failed');
  }

  @override
  void resetCoreTraffic() {}
}

class _WriteBarrier extends QueryInterceptor {
  final entered = Completer<void>();
  final resume = Completer<void>();
  bool armed = false;

  @override
  Future<int> runInsert(QueryExecutor executor, String statement, List<Object?> args) async {
    if (armed) {
      armed = false;
      entered.complete();
      await resume.future;
    }
    return executor.runInsert(statement, args);
  }
}

class _FakeSetupAction extends SetupAction {
  final List<bool> statusCalls = [];
  bool accepted = true;
  @override
  void build() {}

  @override
  Future<bool> setRunning(bool isStart, {bool initialize = false}) async {
    statusCalls.add(isStart);
    return accepted;
  }
}

class _InitialProfileId extends CurrentProfileId {
  _InitialProfileId(this.id);
  final int? id;
  @override
  int? build() => id;
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Database db;
  late Directory directory;
  late _FakeSetupAction setup;
  ProviderContainer? container;

  setUp(() async {
    db = Database(NativeDatabase.memory());
    directory = await Directory.systemTemp.createTemp('xb-session-cleanup-');
    setup = _FakeSetupAction();
  });

  tearDown(() async {
    container?.dispose();
    container = null;
    await db.close();
    await directory.delete(recursive: true);
  });

  String pathFor(int id) => '${directory.path}/$id.yaml';

  Future<void> seed(int id, String label) async {
    final profile = Profile(
      id: id,
      label: label,
      autoUpdateDuration: const Duration(days: 1),
    );
    await db.profiles.put(profile.toCompanion());
    await File(pathFor(id)).writeAsString('private-node-data-$id');
  }

  RiverpodProfileSyncPort portFor({
    int? selectedId,
    bool started = true,
    Future<String> Function(int)? profilePath,
    Future<Profile> Function(Profile, Uint8List)? saveProfile,
    _Core? core,
  }) {
    final provider = Provider<RiverpodProfileSyncPort>(
      (ref) => RiverpodProfileSyncPort(
        ref,
        profileDatabase: db,
        profilePath: profilePath ?? ((id) async => pathFor(id)),
        saveProfile: saveProfile,
      ),
    );
    container = ProviderContainer(
      overrides: [
        if (core != null)
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        currentProfileIdProvider.overrideWith(
          () => _InitialProfileId(selectedId),
        ),
        isStartProvider.overrideWith((ref) => started),
        setupActionProvider.overrideWith(() => setup),
        profilesStreamProvider.overrideWith(
          (ref) => db.profilesDao.query().watch(),
        ),
      ],
    );
    // 真实 UI/底座持续观察选择态；保留 autoDispose provider，避免夹具在跨越 I/O await 后
    // 重建并重新返回初始 selectedId，掩盖已经完成的清选择操作。
    container!.listen(currentProfileIdProvider, (_, _) {});
    return container!.read(provider);
  }

  for (final brand in ['brand_a', 'brand_b']) {
    for (final source in ['old', 'current', 'manual', 'foreign']) {
      test('$brand cold listener checks the actual $source profile index', () async {
        await seed(1, source);
        final index = XboardDatabase(NativeDatabase.memory());
        addTearDown(index.close);
        if (source != 'manual') {
          await index.putIndex(
            profileId: 1,
            flavorId: source == 'foreign' ? 'other' : brand,
            userIdHash: userIdHashFromToken(source == 'old' ? 'old' : 'current'),
          );
        }
        final action = _Startup();
        final c = ProviderContainer(overrides: [
          appVisibleProvider.overrideWithBuild((_, _) => false),
          suspendProvider.overrideWith((_) => false),
          vpnOptionsProvider.overrideWith((_) async => _VpnOptions()),
          currentProfileIdProvider.overrideWith(() => _InitialProfileId(1)),
          setupActionProvider.overrideWith(() => action),
          profileStartGuardProvider.overrideWith((ref) =>
              (id, {required initializing}) =>
                  confirmProfileStart(ref.container, id, initializing: initializing)),
          subscriptionServiceProvider.overrideWith((ref) {
            final service = XboardSubscriptionService(
              service: _Service(),
              encrypted: _Download(),
              profilePort: RiverpodProfileSyncPort(
                ref, profileDatabase: db, profilePath: (id) async => pathFor(id),
              ),
              db: index,
              tokenStorage: FakeTokenStorage(initialToken: 'current'),
              flavorId: brand,
              sessionRevision: () => ref.read(authStateProvider.notifier).sessionRevision,
            );
            ref.onDispose(service.dispose);
            return service;
          }),
        ]);
        container = c;
        c.listen(currentProfileIdProvider, (_, _) {});
        expect(await c.read(authStateProvider.notifier).completeAuthentication(token: 'current'), isTrue);
        final start = c.read(setupActionProvider.notifier);
        final allow = source == 'manual' || source == 'current';
        expect(await start.setRunning(true, initialize: true), allow);
        expect(action.calls, allow ? [true] : <bool>[]);
        await start.setRunning(false);
        expect(action.calls.last, isFalse);
      });
    }
  }

  test('inaccessible profile is not evidence that the file is absent', () async {
    await seed(1, 'account');
    final port = portFor();
    expect(await port.hasWrittenProfile(1), isTrue);
    final original = (await directory.stat()).mode & 0x1ff;
    Future<void> mode(int value) async {
      final result = await Process.run('chmod', [value.toRadixString(8), directory.path]);
      expect(result.exitCode, 0);
    }
    try {
      await mode(0);
      if (await File(pathFor(1)).exists()) {
        markTestSkipped('host can read a mode 000 directory');
        return;
      }
      await expectLater(port.hasWrittenProfile(1), throwsA(isA<FileSystemException>()));
    } finally {
      await mode(original);
    }
    final file = File(pathFor(1));
    final fileMode = (await file.stat()).mode & 0x1ff;
    try {
      expect((await Process.run('chmod', ['000', file.path])).exitCode, 0);
      await expectLater(port.hasWrittenProfile(1), throwsA(isA<FileSystemException>()));
    } finally {
      await Process.run('chmod', [fileMode.toRadixString(8), file.path]);
    }
    expect(await port.hasWrittenProfile(1), isTrue);
    await File(pathFor(1)).delete();
    expect(await port.hasWrittenProfile(1), isFalse);
  }, skip: !Platform.isLinux && !Platform.isMacOS);

  test('confirm requires both a persisted row and the corresponding file', () async {
    await seed(1, 'valid');
    await seed(2, 'row only');
    await File(pathFor(2)).delete();
    await File(pathFor(3)).writeAsString('no row');
    await seed(4, 'empty file');
    await File(pathFor(4)).writeAsString('');
    final port = portFor();
    expect(await port.hasWrittenProfile(1), isTrue);
    expect(await port.hasWrittenProfile(2), isFalse);
    expect(await port.hasWrittenProfile(3), isFalse);
    expect(await port.hasWrittenProfile(4), isFalse);
  });

  test('login profile belongs to the selected account, brand and revision', () async {
    await seed(1, 'old');
    await seed(2, 'current');
    final index = XboardDatabase(NativeDatabase.memory());
    addTearDown(index.close);
    final owner = userIdHashFromToken('current');
    await index.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: userIdHashFromToken('old'));
    await index.putIndex(profileId: 2, flavorId: 'brandB', userIdHash: owner);
    final service = XboardSubscriptionService(
      service: _Service(), encrypted: _Download(), profilePort: portFor(selectedId: 1),
      db: index, tokenStorage: FakeTokenStorage(initialToken: 'current'), flavorId: 'brandA',
      sessionRevision: () => 7,
    );
    addTearDown(service.dispose);
    final sessionOwner = userIdHashFromToken('current', length: 64);
    Future<LoginProfileKind> check(int id) => service.loginProfileKind(7, id, sessionOwner);
    expect(await check(1), LoginProfileKind.unconfirmed);
    container!.read(currentProfileIdProvider.notifier).value = 2;
    expect(await check(2), LoginProfileKind.unconfirmed);
    await index.deleteByProfileId(2);
    expect(await check(2), LoginProfileKind.manual);
    await index.putIndex(profileId: 2, flavorId: 'brandA', userIdHash: owner);
    expect(await service.loginProfileKind(6, 2, sessionOwner), LoginProfileKind.unconfirmed);
    expect(await service.loginProfileKind(7, 2, userIdHashFromToken('old', length: 64)), LoginProfileKind.unconfirmed);
    expect(await check(2), LoginProfileKind.subscription);
    container!.read(currentProfileIdProvider.notifier).value = 1;
    expect(await check(2), LoginProfileKind.unconfirmed);
    container!.read(currentProfileIdProvider.notifier).value = 2;
    await File(pathFor(2)).delete();
    expect(await check(2), LoginProfileKind.unconfirmed);
    container!.read(currentProfileIdProvider.notifier).value = 3;
    expect(await check(3), LoginProfileKind.unconfirmed);
  });

  test('row deleted while resolving the file cannot confirm the receipt', () async {
    await seed(1, 'account');
    final entered = Completer<void>();
    final resume = Completer<String>();
    final port = portFor(profilePath: (_) {
      entered.complete();
      return resume.future;
    });
    final checked = port.hasWrittenProfile(1);
    await entered.future;
    await db.deleteProfile(1);
    resume.complete(pathFor(1));
    expect(await checked, isFalse);
  });

  test('deactivation stops selected VPN but preserves in-flight write targets', () async {
    await seed(1, 'account');
    final port = portFor(selectedId: 1);
    await port.deactivateProfile(1);
    expect(setup.statusCalls, [false]);
    expect(container!.read(currentProfileIdProvider), isNull);
    expect((await db.profilesDao.query().get()).single.id, 1);
    expect(await File(pathFor(1)).exists(), isTrue);
    await port.deleteProfile(1);
    expect(setup.statusCalls, [false]);
    expect(await db.profilesDao.query().get(), isEmpty);
  });

  test('停用未成功时报告失败，保留所选配置及文件供排查', () async {
    await seed(1, 'account');
    final port = portFor(selectedId: 1);
    setup.accepted = false;
    await expectLater(port.deleteProfile(1), throwsStateError);
    expect(setup.statusCalls, [false]);
    expect(container!.read(currentProfileIdProvider), 1);
    expect((await db.profilesDao.query().get()).single.id, 1);
    expect(await File(pathFor(1)).exists(), isTrue);
  });

  test('cancelled reserved write cannot bypass failed stop after Ref disposal', () async {
    await seed(1, 'account');
    final saving = Completer<void>(), release = Completer<void>();
    final port = portFor(selectedId: 1, saveProfile: (profile, _) async {
      saving.complete();
      await release.future;
      return profile;
    });
    container!.listen(profilesProvider, (_, _) {});
    await container!.read(profilesStreamProvider.future);
    final flight = port.putFileProfile(
      profileId: 1,
      yamlBytes: Uint8List.fromList([1]),
      label: 'update',
      recoveryOwner: const ProfileRecoveryOwner('brandA', 'owner'),
      beforeWrite: (id) async => expect(id, 1),
    );
    final observed = expectLater(flight, throwsA(isA<ProfileSyncCancelled>()));
    await saving.future;
    setup.accepted = false;
    await expectLater(port.deactivateProfile(1), throwsStateError);
    container!.dispose();
    container = null;
    release.complete();
    await observed;
    expect(setup.statusCalls, [false]);
    expect((await db.profilesDao.query().get()).single.id, 1);
    expect(await File(pathFor(1)).readAsString(), 'private-node-data-1');
  });

  for (final (scenario, replace) in [
    for (final scenario in [
      'failed commit', 'late commit', 'changed file', 'deleted file',
      'deleted row', 'changed row', 'deleted index', 'successful stop',
    ]) (scenario, false),
    ('failed commit', true),
    ('late commit', true),
    ('deleted index', true),
    ('successful stop', true),
  ]) {
    final label = replace ? 'replacement service $scenario' : scenario;
    test('logout after real file replacement: $label', () async {
      final barrier = _WriteBarrier();
      await db.close();
      db = Database(NativeDatabase.memory().interceptWith(barrier));
      final index = XboardDatabase(NativeDatabase.memory());
      addTearDown(index.close);
      final owner = userIdHashFromToken('fixture');
      await index.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
      await seed(1, 'old');
      final target = File(pathFor(1));
      final core = _Core();
      when(() => core.validateConfig(any())).thenAnswer((_) async => null);
      when(() => core.convertProxies(any())).thenAnswer((_) async => []);
      final port = portFor(selectedId: 1, core: core);
      container!.listen(profilesProvider, (_, _) {});
      container!.listen(coreStatusProvider, (_, _) {});
      container!.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      await container!.read(profilesStreamProvider.future);
      final original = await db.profilesDao.get(1);
      final api = _Service();
      final download = _Download();
      const url = 'https://fixture.invalid/sub';
      const replacement = 'proxies: []';
      when(() => api.getSubscribeUrl()).thenAnswer((_) async => XbResult.success(url));
      when(() => download.fetchWithFailOver(
        url, candidateHosts: any(named: 'candidateHosts'),
        endpoints: null, vpnActive: false, cancelToken: any(named: 'cancelToken'),
      )).thenAnswer((_) async => EncryptedSubscriptionResult.success(
        yamlBytes: Uint8List.fromList(replacement.codeUnits), winnerUrl: url,
      ));
      XboardSubscriptionService serviceFor(ProfileSyncPort profilePort) {
        final service = XboardSubscriptionService(
          service: api, encrypted: download, profilePort: profilePort, db: index,
          tokenStorage: FakeTokenStorage(initialToken: 'fixture'), flavorId: 'brandA',
          retryDelays: const [],
        );
        addTearDown(service.dispose);
        return service;
      }
      final service = serviceFor(port);
      var ending = service;
      if (scenario != 'late commit') {
        await db.customStatement(
          "CREATE TRIGGER reject_insert BEFORE INSERT ON profiles BEGIN SELECT RAISE(ABORT, 'fixture'); END",
        );
      }
      setup.accepted = scenario == 'successful stop';
      barrier.armed = true;
      final sync = service.sync();
      try {
        await barrier.entered.future.timeout(const Duration(seconds: 3));
        expect(await target.readAsString(), replacement);
        expect(await db.profilesDao.get(1), original);
        if (replace) {
          service.dispose();
          container!.dispose();
          container = null;
          ending = serviceFor(portFor(selectedId: 1));
        }
        final logout = ending.clearForSessionOwner(owner);
        if (setup.accepted) {
          await logout;
        } else {
          await expectLater(logout, throwsStateError);
        }
        expect(setup.statusCalls, [false]);
        container!.dispose();
        container = null;
        if (scenario == 'changed file') await target.writeAsString('external');
        if (scenario == 'deleted file') await target.delete();
        if (scenario == 'deleted row') await db.deleteProfile(1);
        if (scenario == 'deleted index') await index.deleteByProfileId(1);
        if (scenario == 'changed row') {
          await db.customStatement("UPDATE profiles SET label='external' WHERE id=1");
        }
      } finally {
        barrier.resume.complete();
      }
      expect(await sync, XbSyncOutcome.skipped);
      expect(await ending.deferredSessionCleanup, setup.accepted);
      final row = await db.profilesDao.get(1);
      final backups = await directory.list(recursive: true)
          .where((entry) => entry.path.endsWith('previous.yaml')).toList();
      if (setup.accepted) {
        expect(await index.allRows(), isEmpty);
        expect(row, isNull);
        expect(await directory.list().toList(), isEmpty);
        return;
      }
      if (scenario == 'deleted index') {
        expect(await index.allRows(), isEmpty);
      } else {
        expect((await index.allRows()).single.profileId, 1);
      }
      if (scenario == 'late commit') {
        expect(row!.label, isNot('old'));
        expect(row.lastUpdateDate, isNotNull);
        expect(await target.readAsString(), replacement);
      } else if (scenario == 'failed commit') {
        expect(row, original);
        expect(await target.readAsString(), 'private-node-data-1');
      } else {
        if (scenario == 'deleted row') {
          expect(row, isNull);
        } else if (scenario == 'changed row') {
          expect(row!.label, 'external');
        } else {
          expect(row, original);
        }
        if (scenario == 'deleted file') {
          expect(await target.exists(), isFalse);
        } else {
          expect(await target.readAsString(), scenario == 'changed file' ? 'external' : replacement);
        }
        expect(await File(backups.single.path).readAsString(), 'private-node-data-1');
        return;
      }
      expect(backups, isEmpty);
    });
  }

  test('正在使用被清理的账号 Profile 时停用并清选择，等待 DB 和文件删除', () async {
    await seed(1, 'account');
    final port = portFor(selectedId: 1);

    await port.deleteProfile(1);

    expect(setup.statusCalls, [false]);
    expect(container!.read(currentProfileIdProvider), isNull);
    expect(await db.profilesDao.query().get(), isEmpty);
    expect(await File(pathFor(1)).exists(), isFalse);
  });

  test('正在使用手动 Profile 时保持连接、选择、手工 DB 和文件', () async {
    await seed(1, 'account');
    await seed(2, 'manual');
    final port = portFor(selectedId: 2);

    await port.deleteProfile(1);

    expect(setup.statusCalls, isEmpty);
    expect(container!.read(currentProfileIdProvider), 2);
    expect((await db.profilesDao.query().get()).map((p) => p.id), [2]);
    expect(await File(pathFor(1)).exists(), isFalse);
    expect(await File(pathFor(2)).exists(), isTrue);
  });

  test('已断开连接时不重复调用停止，清理当前选择和持久记录', () async {
    await seed(1, 'account');
    final port = portFor(selectedId: 1, started: false);

    await port.deleteProfile(1);

    expect(setup.statusCalls, isEmpty);
    expect(container!.read(currentProfileIdProvider), isNull);
    expect(await db.profilesDao.query().get(), isEmpty);
  });

  Future<void> checkManualStop({required bool refused, bool blockStart = false}) async {
    await seed(1, 'account');
    final index = XboardDatabase(NativeDatabase.memory());
    addTearDown(index.close);
    final owner = userIdHashFromToken('fixture');
    await index.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
    final action = _ManualStopAction(refused: refused, blockStart: blockStart);
    const channel = MethodChannel('fixture/android-stop');
    bool? serviceStopped = false;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return serviceStopped;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final c = ProviderContainer(overrides: [
      setupActionProvider.overrideWith(() => action),
      initProvider.overrideWithBuild((_, _) => true),
      appVisibleProvider.overrideWithBuild((_, _) => false),
      suspendProvider.overrideWith((_) => false),
      vpnOptionsProvider.overrideWith((_) async => _VpnOptions()),
      currentProfileIdProvider.overrideWith(() => _InitialProfileId(1)),
    ]);
    container = c;
    c.listen(currentProfileIdProvider, (_, _) {});
    final port = c.read(Provider((ref) => RiverpodProfileSyncPort(
      ref, profileDatabase: db, profilePath: (id) async => pathFor(id),
      androidService: refused ? channel : null,
    )));
    XboardSubscriptionService newSession() => XboardSubscriptionService(
      service: _Service(), encrypted: _Download(), profilePort: port,
      db: index, tokenStorage: FakeTokenStorage(initialToken: 'fixture'), flavorId: 'brandA',
    );
    final service = newSession();
    addTearDown(service.dispose);
    final start = c.read(setupActionProvider.notifier).setRunning(true);
    if (blockStart) {
      await action.starting.future;
    } else {
      await start;
    }
    expect(c.read(isStartProvider), isTrue);
    final stop = action.setRunning(false);
    if (blockStart) {
      // The service can truthfully report STOPPED before the local start
      // reaches it. The queued stop has not even entered the listener yet.
      serviceStopped = true;
      expect(c.read(isStartProvider), isFalse);
      expect(c.read(runningVpnOptionsProvider), isNull);
      expect(action.stops, 0);
      try {
        await expectLater(service.clearForSessionOwner(owner), throwsStateError);
        expect(calls, isEmpty);
      } finally {
        action.releaseStart.complete();
        await start;
      }
      serviceStopped = false;
    }
    await action.stopping.future;
    if (refused) {
      action.release.complete();
      await expectLater(stop, throwsA(isA<CoreMethodException>()));
      expect(c.read(isStartProvider), isFalse);
      expect(c.read(runningVpnOptionsProvider), isNull);
      await expectLater(
        blockStart ? port.deleteProfile(1) : service.clearForSessionOwner(owner),
        throwsStateError,
      );
      serviceStopped = null;
      await expectLater(port.deleteProfile(1), throwsStateError);
      expect(calls, ['xbAwaitStopped', 'xbAwaitStopped']);
      serviceStopped = true;
    } else {
      expect(c.read(isStartProvider), isFalse);
      expect(c.read(runningVpnOptionsProvider), isNotNull);
      try {
        await expectLater(
          blockStart ? port.deleteProfile(1) : service.clearForSessionOwner(owner),
          throwsStateError,
        );
      } finally {
        action.release.complete();
        await expectLater(stop, throwsStateError);
      }
      expect(c.read(isStartProvider), isTrue);
    }
    expect(action.stops, 1);
    expect(c.read(currentProfileIdProvider), 1);
    expect((await index.allRows()).single.userIdHash, owner);
    expect((await db.profilesDao.query().get()).single.id, 1);
    expect(await File(pathFor(1)).readAsString(), 'private-node-data-1');

    if (!refused) await action.setRunning(false);
    final retry = newSession();
    addTearDown(retry.dispose);
    await retry.clearForSessionOwner(owner);
    expect(calls, refused ? List.filled(3, 'xbAwaitStopped') : isEmpty);
    expect(action.stops, refused ? 1 : 2);
    expect(c.read(currentProfileIdProvider), isNull);
    expect(await index.allRows(), isEmpty);
    expect(await db.profilesDao.query().get(), isEmpty);
    expect(await File(pathFor(1)).exists(), isFalse);
  }

  test('logout during manual disconnect preserves the profile on rollback',
      () => checkManualStop(refused: false));
  test('Android service_refused with empty Dart markers still checks the service',
      () => checkManualStop(refused: true));
  for (final android in [false, true]) {
    test('logout with stop queued behind startup keeps the profile (android=$android)',
        () => checkManualStop(refused: android, blockStart: true));
  }

  test('明文文件路径解析失败向调用者报告，主库记录保留供恢复', () async {
    await seed(1, 'account');
    final port = portFor(
      profilePath: (_) async =>
          throw const FileSystemException('test I/O failure'),
    );

    await expectLater(
      port.deleteProfile(1),
      throwsA(isA<FileSystemException>()),
    );

    expect((await db.profilesDao.query().get()).map((p) => p.id), [1]);
    expect(await File(pathFor(1)).exists(), isTrue);
    expect(setup.statusCalls, isEmpty);
  });

  test('released Ref without a confirmed stop cannot authorize deletion', () async {
    await seed(1, 'late account profile');
    final port = portFor(selectedId: 1);
    container!.dispose();
    container = null;

    await expectLater(port.deleteProfile(1), throwsStateError);

    expect((await db.profilesDao.query().get()).single.id, 1);
    expect(await File(pathFor(1)).readAsString(), 'private-node-data-1');
    expect(setup.statusCalls, isEmpty);
  });

  for (final (busy, confirmed) in [(false, false), (true, false), (true, true)]) {
    final phase = confirmed ? 'after confirmed stop' : 'before index lookup completes';
    test('logout loses Ref $phase; busy=$busy', () async {
      await seed(1, 'selected');
      final index = XboardDatabase(NativeDatabase.memory());
      addTearDown(index.close);
      final owner = userIdHashFromToken('fixture');
      await index.putIndex(profileId: 1, flavorId: 'brandA', userIdHash: owner);
      final service = XboardSubscriptionService(
        service: _Service(), encrypted: _Download(), profilePort: portFor(selectedId: 1),
        db: index, tokenStorage: FakeTokenStorage(initialToken: 'fixture'), flavorId: 'brandA',
      );
      addTearDown(service.dispose);
      final gate = Completer<void>();
      final writer = busy ? index.profileMutations.run('brandA', owner, () => gate.future) : null;
      final logout = service.clearForSessionOwner(owner).timeout(const Duration(seconds: 2));
      try {
        // Only the confirmed case lets the live port see the index result.
        if (confirmed) await logout;
        container!.dispose();
        container = null;
        if (!confirmed) await expectLater(logout, throwsStateError);
      } finally {
        gate.complete();
        await writer;
      }
      if (busy) expect(await service.deferredSessionCleanup, confirmed);
      if (confirmed) {
        expect(setup.statusCalls, [false]);
        expect(await index.allRows(), isEmpty);
        expect(await db.profilesDao.query().get(), isEmpty);
        expect(await File(pathFor(1)).exists(), isFalse);
        return;
      }
      expect(setup.statusCalls, isEmpty);
      expect((await index.allRows()).single.userIdHash, owner);
      expect((await db.profilesDao.query().get()).single.id, 1);
      expect(await File(pathFor(1)).readAsString(), 'private-node-data-1');
    });
  }
}
