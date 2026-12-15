import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor, driftRuntimeOptions;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart'
    show Database, ProfilesCompanionExt, TableInfoExt, database;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/xboard/services/riverpod_profile_sync_port.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Core extends Mock implements CoreHandlerInterface {}

class _Picks extends ProxiesAction {
  final dispatched = Completer<void>();

  @override
  void updateGroupsDebounce([Duration? duration]) => dispatched.complete();
}

class _Setup extends SetupAction {
  int scheduled = 0;
  final StreamController<int> reuse;

  _Setup(this.reuse);

  @override
  void build() {}
  @override
  Stream<int> get reusedProfiles => reuse.stream;
  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    scheduled++;
  }
}

class _ProfileBarrier extends QueryInterceptor {
  void Function()? beforeInsert;
  void Function()? afterSelect;
  bool holdReadback = false;
  final readbackStarted = Completer<void>();
  final _release = Completer<void>();

  void resume() {
    if (!_release.isCompleted) _release.complete();
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    // Hold the ordered Profiles stream, not get(42) or the raw write probe.
    final sql = statement.toLowerCase();
    if (holdReadback && sql.contains('profiles') && sql.contains('order by')) {
      if (!readbackStarted.isCompleted) readbackStarted.complete();
      await _release.future;
    }
    final rows = await executor.runSelect(statement, args);
    afterSelect?.call();
    return rows;
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    final action = beforeInsert;
    beforeInsert = null;
    // The optimistic pick can queue behind this very SQL statement.
    action?.call();
    return executor.runInsert(statement, args);
  }
}

const _timeout = Duration(seconds: 5);
const _yaml = '''
proxies:
  - {name: A, type: http, server: a.invalid, port: 8080}
  - {name: B, type: http, server: b.invalid, port: 8080}
proxy-groups:
  - {name: G, type: select, proxies: [A, B]}
rules:
  - MATCH,G
''';

enum _PickAt {
  beforeSync,
  validation,
  databaseWrite,
  beforeReadback,
  afterReadback,
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    registerFallbackValue(
      const ChangeProxyParams(groupName: 'G', proxyName: 'B'),
    );
  });

  group('commitFileRefresh', () {
    const stored = Profile(
      id: 42,
      label: 'old',
      autoUpdateDuration: Duration.zero,
      selectedMap: {'G': 'B'},
    );
    final saved = stored.copyWith(
      label: 'updated',
      lastUpdateDate: DateTime(2026),
    );
    final incoming = saved.copyWith(selectedMap: {'G': 'A'});
    late _ProfileBarrier barrier;
    late ProviderContainer c;
    late List<Profile> published;

    Future<Profiles> open(List<Profile> initial) async {
      final original = database;
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      barrier = _ProfileBarrier();
      final db = Database(NativeDatabase.memory().interceptWith(barrier));
      database = db;
      addTearDown(() async {
        database = original;
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning;
        await db.close();
      });
      await db.profiles.put(stored.toCompanion());
      c = ProviderContainer(
        overrides: [
          profilesStreamProvider.overrideWith((_) => Stream.value(initial)),
        ],
      );
      addTearDown(c.dispose);
      c.listen(profilesProvider, (_, _) {});
      await c.read(profilesStreamProvider.future);
      expect(c.read(profilesProvider), initial);
      published = [];
      c.listen(profilesProvider, (_, next) => published.addAll(next));
      return c.read(profilesProvider.notifier);
    }

    for (final duringPersist in [false, true]) {
      final when = duringPersist ? 'during persist' : 'while queued';
      test('deletion $when rejects refresh without republishing', () async {
        final profiles = await open([stored]);
        late Future<void> deletion;
        final refresh = profiles.commitFileRefresh(
          incoming,
          store: database,
          persist: (_) async {
            if (duringPersist) deletion = profiles.del(42);
            await database.profiles.put(saved.toCompanion());
          },
          ensureCurrent: () {},
        );
        if (!duringPersist) deletion = profiles.del(42);
        await expectLater(refresh, throwsStateError);
        await deletion;
        expect(published, isEmpty);
        expect(c.read(profilesProvider), isEmpty);
        expect(await database.profilesDao.get(42), isNull);
      });
    }

    for (final expire in [false, true]) {
      final outcome = expire ? 'rejects expired session' : 'publishes stored B';
      test('cold list readback $outcome', () async {
        final profiles = await open([]);
        final expired = StateError('session expired');
        var current = true;
        final refresh = profiles.commitFileRefresh(
          incoming,
          store: database,
          persist: (_) async {
            await database.profiles.put(saved.toCompanion());
            if (expire) barrier.afterSelect = () => current = false;
          },
          ensureCurrent: () {
            if (!current) throw expired;
          },
        );
        if (expire) {
          await expectLater(refresh, throwsA(same(expired)));
          expect(published, isEmpty);
        } else {
          await refresh;
        }
        expect(c.read(profilesProvider), expire ? isEmpty : [saved]);
      });
    }
  });

  for (final (stage, oldLabel) in [
    (_PickAt.beforeSync, 'old'),
    (_PickAt.validation, 'old'),
    (_PickAt.databaseWrite, 'old'),
    for (final label in ['old', 'updated']) ...[
      (_PickAt.beforeReadback, label),
      (_PickAt.afterReadback, label),
    ],
  ]) {
    final reverse =
        stage == _PickAt.beforeReadback || stage == _PickAt.afterReadback;
    test(
      reverse
          ? 'R96 reverse: pick B ${stage.name}, $oldLabel -> updated after reopen'
          : 'same YAML retains local changes at ${stage.name} after reopen',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'xb-profile-selection-',
        );
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/main.sqlite');
        final target = await File('${dir.path}/42.yaml').writeAsString(_yaml);
        final previousWarning =
            driftRuntimeOptions.dontWarnAboutMultipleDatabases;
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        // The production Profiles notifier writes through the global database.
        final original = database;
        final barrier = _ProfileBarrier();
        final db = Database(NativeDatabase(file).interceptWith(barrier));
        database = db;
        var closed = false;
        addTearDown(() async {
          barrier.resume();
          database = original;
          driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
          if (!closed) await db.close();
        });
        final profile = Profile(
          id: 42,
          label: oldLabel,
          lastUpdateDate: reverse ? DateTime(2020, 1, 1) : null,
          autoUpdateDuration: Duration.zero,
          selectedMap: const {'G': 'A'},
        );
        await db.profiles.put(profile.toCompanion());
        final core = _Core();
        final accepted = <ChangeProxyParams>[];
        when(() => core.changeProxy(any())).thenAnswer((invocation) async {
          accepted.add(
            invocation.positionalArguments.single as ChangeProxyParams,
          );
          return const ChangeProxyResult(changed: true);
        });
        when(core.resetConnections).thenAnswer((_) async {});
        when(core.closeConnections).thenAnswer((_) async {});
        final picks = _Picks();
        final reuse = StreamController<int>.broadcast();
        addTearDown(() => reuse.close());
        final setup = _Setup(reuse);
        final c = ProviderContainer(
          overrides: [
            coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
            coreStatusProvider.overrideWithBuild(
              (_, _) => CoreStatus.connected,
            ),
            currentProfileIdProvider.overrideWithBuild((_, _) => 42),
            initProvider.overrideWithBuild((_, _) => true),
            groupsProvider.overrideWithBuild(
              (_, _) => const [
                Group(
                  name: 'G',
                  type: GroupType.Selector,
                  now: 'A',
                  all: [
                    Proxy(name: 'A', type: 'http'),
                    Proxy(name: 'B', type: 'http'),
                  ],
                ),
              ],
            ),
            proxiesActionProvider.overrideWith(() => picks),
            setupActionProvider.overrideWith(() => setup),
          ],
        );
        var disposed = false;
        addTearDown(() {
          if (!disposed) c.dispose();
        });
        c.listen(currentProfileIdProvider, (_, _) {});
        c.listen(profilesProvider, (_, _) {});
        c.listen(groupsProvider, (_, _) {});
        await c.read(profilesStreamProvider.future);
        Profile live() => c.read(profilesProvider).single;
        expect(live(), profile);
        final refreshed = Completer<Profile>();
        final refreshedPick = Completer<Profile>();
        c.listen(profilesStreamProvider, (_, next) {
          final row = next.value?.singleOrNull;
          if (row == null || row.lastUpdateDate == profile.lastUpdateDate) {
            return;
          }
          if (!refreshed.isCompleted) refreshed.complete(row);
          if (row.selectedMap['G'] == 'B' && !refreshedPick.isCompleted) {
            refreshedPick.complete(row);
          }
        });
        final port = c.read(
          Provider(
            (ref) => RiverpodProfileSyncPort(
              ref,
              profileDatabase: db,
              profilePath: (_) async => target.path,
              validationCoreReady: () =>
                  c.read(coreStatusProvider) == CoreStatus.connected,
            ),
          ),
        );

        final local = profile.copyWith(
          currentGroupName: 'G',
          unfoldSet: {'G'},
          order: 7,
          autoUpdate: false,
        );
        final picked = local.copyWith(selectedMap: {'G': 'B'});
        void selectB() {
          if (!reverse) c.read(profilesProvider.notifier).put(local);
          c.read(proxiesActionProvider.notifier).changeProxyDebounce('G', 'B');
          expect(live().selectedMap, {'G': 'B'});
        }

        Future<void> waitForPick() async {
          await db
              .select(db.profiles)
              .watchSingle()
              .firstWhere((row) => row.selectedMap['G'] == 'B')
              .timeout(_timeout);
          await picks.dispatched.future.timeout(_timeout);
          expect(accepted.single.groupName, 'G');
          expect(accepted.single.proxyName, 'B');
        }

        Future<void> pickBeforeWrite() async {
          selectB();
          await waitForPick();
          expect(live(), picked);
          expect(await db.profilesDao.get(42), picked);
        }

        when(() => core.validateConfig(any())).thenAnswer((invocation) async {
          final candidate = invocation.positionalArguments.single as String;
          expect(candidate, isNot(target.path));
          expect(await File(candidate).readAsString(), _yaml);
          if (stage == _PickAt.validation) await pickBeforeWrite();
          if (stage == _PickAt.databaseWrite) barrier.beforeInsert = selectB;
          barrier.holdReadback = stage == _PickAt.beforeReadback;
          return null;
        });
        if (stage == _PickAt.beforeSync) await pickBeforeWrite();
        final id = await port
            .putFileProfile(
              profileId: 42,
              label: 'updated',
              yamlBytes: Uint8List.fromList(_yaml.codeUnits),
              isSessionCurrent: () => true,
            )
            .timeout(_timeout);
        expect(id, 42);
        expect(setup.scheduled, 1);
        if (stage == _PickAt.databaseWrite) await waitForPick();
        final committed = (await db.profilesDao.get(42))!;
        expect(committed.lastUpdateDate, isNotNull);
        final expected = (reverse ? profile : local).copyWith(
          label: 'updated',
          lastUpdateDate: committed.lastUpdateDate,
          selectedMap: {'G': 'B'},
        );
        if (reverse) {
          expect(
            committed.lastUpdateDate!.isAfter(profile.lastUpdateDate!),
            isTrue,
          );
          expect(committed, expected.copyWith(selectedMap: {'G': 'A'}));
          if (stage == _PickAt.beforeReadback) {
            await barrier.readbackStarted.future.timeout(_timeout);
            expect(c.read(profilesStreamProvider).requireValue.single, profile);
          } else {
            expect(await refreshed.future.timeout(_timeout), committed);
            expect(live(), committed);
          }
          // Use only the real pick here, never a synthetic Profiles.put.
          selectB();
          await waitForPick();
          expect(await db.profilesDao.get(42), expected);
          barrier.resume();
        }
        expect(await refreshedPick.future.timeout(_timeout), expected);
        setup.reuse.add(42);
        await pumpEventQueue();
        expect(c.read(currentProfileIdProvider), 42);
        expect(await target.readAsString(), _yaml);
        expect(await db.profilesDao.get(42), expected);
        expect(live(), expected);
        c.dispose();
        disposed = true;
        await db.close();
        closed = true;
        final reopened = Database(NativeDatabase(file));
        addTearDown(reopened.close);
        expect(await reopened.profilesDao.get(42), expected);
      },
    );
  }
}
