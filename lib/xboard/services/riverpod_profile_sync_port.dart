/// 生产端 [ProfileSyncPort] —— 调真实 FlClash `profilesActionProvider` + `Profile`（R7 / D62）。
///
/// **复用 FlClash 两步直接调用**（R7.5 / F225 / F226）：
/// - `Profile.normal(url, label).update()` 走 `_clashDio`（受 FlClashHttpOverrides 接管 + globalUa）。
/// - `profilesActionProvider.notifier.putProfile(profile)`（first-win 激活，F51/F226）。
/// - **禁止** `addProfileFormURL`（F225：内部 popUntil + toProfiles 破坏路由栈）。
///
/// **R4.1 文件化订阅**（`putFileProfile`）：SDK 自拉密文 → 解密 → 明文 YAML 字节经
/// 品牌暂存写入器复用 validateProfile 校验，再原子替换 `$id.yaml`，写 file 型
/// profile（url=''）；入库 → 设 currentProfileId → **仅在 initProvider==true 时** apply
/// （核心未就绪时靠 initStatus 的 force:true 自然加载）。
///
/// **错误形态**（R7.9 / F278）：`Profile.update()` 失败抛本地化中文字符串（非结构化异常），
/// 调用方（XboardSubscriptionService）catch 后归一为 XbSyncOutcome.failed。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:drift/drift.dart' show DoUpdate;
import 'package:fl_clash/common/path.dart' show appPath;
import 'package:fl_clash/database/database.dart'
    show
        Database,
        database,
        TableInfoExt,
        ProfilesCompanion,
        ProfilesCompanionExt;
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/core/method.dart'
    show CoreMethodException, isUnansweredCoreError;
import 'package:fl_clash/common/common.dart' show MessageException;
import 'package:fl_clash/plugins/service.dart' show service;
import 'package:fl_clash/providers/core.dart' show coreHandlerProvider;
import 'package:fl_clash/providers/database.dart' show profilesProvider;
import 'package:fl_clash/providers/config.dart' show currentProfileIdProvider;
import 'package:fl_clash/providers/app.dart' show groupsProvider, initProvider, runningVpnOptionsProvider;
import 'package:fl_clash/providers/state.dart' show isStartProvider;
import 'package:fl_clash/providers/action.dart'
    show profilesActionProvider, proxiesActionProvider, setupActionProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show MethodChannel;

import '../storage/profile_database_access.dart';
import 'profile_sync_port.dart';
import 'xb_profile_file_write.dart';
import 'sentry_bootstrap.dart';

class RiverpodProfileSyncPort implements ProfileSyncPort {
  RiverpodProfileSyncPort(
    this._ref, {
    Database? profileDatabase,
    bool Function()? validationCoreReady,
    MethodChannel? androidService,
    Future<String> Function(int profileId)? profilePath,
    Future<Profile> Function(Profile profile, Uint8List bytes)? saveProfile,
  }) : _saveProfile = saveProfile,
       _androidService = androidService,
       _validationCoreReady = validationCoreReady,
       _database = profileDatabase ?? database,
       _profilePath =
           profilePath ?? ((id) => appPath.getProfilePath(id.toString()));

  final Future<Profile> Function(Profile, Uint8List)? _saveProfile;
  final MethodChannel? _androidService;
  final bool Function()? _validationCoreReady;
  final Ref _ref;
  final Database _database;
  final Future<String> Function(int profileId) _profilePath;

  ({int id, bool Function()? current})? _pendingReuse;
  StreamSubscription<int>? _reuseListener;

  void _scheduleApply(int profileId, bool Function()? current) {
    final setup = _ref.read(setupActionProvider.notifier);
    // A changed digest already refreshes groups through SetupAction. On
    // reuse, recover a failed group read without pushing the YAML again.
    if (_reuseListener == null) {
      _reuseListener = setup.reusedProfiles.listen(_onReuse);
      _ref.onDispose(() => _reuseListener?.cancel());
    }
    _pendingReuse = (id: profileId, current: current);
    setup.applyProfileDebounce(silence: true);
  }

  void _onReuse(int id) {
    final pending = _pendingReuse;
    if (pending == null || pending.id != id) return;
    _pendingReuse = null;
    if (!_ref.mounted || pending.current?.call() == false ||
        !_ref.read(initProvider) || _ref.read(currentProfileIdProvider) != id ||
        _ref.read(groupsProvider).isNotEmpty) {
      return;
    }
    unawaited(_ref.read(proxiesActionProvider.notifier).updateGroups());
  }

  @override
  Future<int> createAndPutProfile({
    required String url,
    required String label,
  }) async {
    final profile = await Profile.normal(
      label: label,
      url: url,
    ).update(validate: _ref.read(coreHandlerProvider).validateProfile);
    _ref.read(profilesActionProvider.notifier).putProfile(profile);
    return profile.id;
  }

  @override
  Future<void> updateProfileUrl({
    required int profileId,
    required String url,
  }) async {
    final profiles = _ref.read(profilesProvider);
    final existing = profiles.where((p) => p.id == profileId).firstOrNull;
    if (existing == null) {
      // 索引指向的 profile 已不存在 → 当作新建（调用方会重写索引）。
      await createAndPutProfile(url: url, label: existing?.label ?? '我的套餐');
      return;
    }
    final updated = existing.copyWith(url: url);
    await _ref.read(profilesActionProvider.notifier).updateProfile(updated);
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
    bool sessionIsCurrent() =>
        _ref.mounted && isSessionCurrent?.call() != false;

    void ensureCurrent() {
      if (!sessionIsCurrent()) {
        throw const ProfileSyncCancelled();
      }
    }

    ensureCurrent();
    // File profile: validate staged bytes before atomic replacement; the core
    // reads the selected file and never fetches its subscription URL here.
    //
    // Validation and persistence may await; reject stale sessions before activation.
    // 内核校验超时语义由 D06 单独维护，不能由此推断配置一定经过完整有效校验。
    final profiles = _ref.read(profilesProvider);
    final existing = profileId == null
        ? null
        : profiles.where((p) => p.id == profileId).firstOrNull;

    final pending =
        existing?.copyWith(label: label) ??
        (profileId == null
            ? Profile.normal(label: label)
            : Profile.normal(label: label).copyWith(id: profileId));
    await beforeWrite?.call(pending.id);
    ensureCurrent();
    XbProfileFileWrite? write;
    try {
      final Profile saved;
      if (_saveProfile != null) {
        // Test-only legacy seam; production uses staged, validated replacement.
        saved = await _saveProfile(pending, yamlBytes);
      } else {
        write = await XbProfileFileWrite.create(
          targetPath: await _profilePath(pending.id),
          bytes: yamlBytes,
          ensureCurrent: ensureCurrent,
          recoveryOwner: recoveryOwner,
        );
        ensureCurrent();
        if (_validationCoreReady?.call() == false) {
          throw const ProfileValidationDeferred();
        }
        final String? message;
        try {
          message = await _ref
              .read(coreHandlerProvider)
              .validateProfile(write.candidate.path, pending.ageSecretKey);
        } catch (error) {
          ensureCurrent();
          if (isUnansweredCoreError(error) ||
              (error is CoreMethodException && error.isCoreUnavailable)) {
            throw ProfileValidationUnavailable(error);
          }
          rethrow;
        }
        ensureCurrent();
        if (message != null) throw MessageException(message);
        await write.publish();
        saved = pending.copyWith(lastUpdateDate: DateTime.now());
      }
      ensureCurrent();

      // Validation or a BUSY retry can outlive a local selection. Insert the
      // full row only for a missing ID; atomically update just the fields
      // owned by this sync on conflict, without a read/write race.
      await _ref.read(profilesProvider.notifier).commitFileRefresh(
        saved,
        store: _database,
        ensureCurrent: ensureCurrent,
        persist: (profile) async {
          final row = profile.toCompanion();
          final refresh = ProfilesCompanion(
            label: row.label,
            lastUpdateDate: row.lastUpdateDate,
          );
          await retryProfileDatabaseWrite(
            () => _database
                .into(_database.profiles)
                .insert(row, onConflict: DoUpdate((_) => refresh)),
            ensureCurrent: ensureCurrent,
          );
          // A readback or activation failure must not roll the file back
          // under a committed row. Session cleanup still owns both.
          write?.commit();
        },
      );
      ensureCurrent();

      // Selecting a new ID also schedules fullSetup via CoreManager. Keep the
      // committed row/file and resume through the existing owner-checked replay.
      if (_validationCoreReady?.call() == false) {
        throw const ProfileValidationDeferred();
      }
      _ref.read(currentProfileIdProvider.notifier).value = saved.id;
      if (_ref.read(initProvider)) {
        _scheduleApply(saved.id, isSessionCurrent);
      }
      // else: 核心未就绪 → 不触发 setup。initStatus 会在核心 ready 后用 force:true 加载。
      if (recoveryOwner != null) {
        await XbProfileFileWrite.cleanupOwned(
          targetPath: await _profilePath(saved.id),
          owner: recoveryOwner,
          excludeDirectory: write?.directory.path,
          diagnostics: _recoveryDiagnostics,
          ensureCurrent: ensureCurrent,
        );
      }
      return saved.id;
    } catch (error, stack) {
      final cancelled = !sessionIsCurrent();
      if (cancelled && (beforeWrite == null || recoveryOwner == null)) {
        // A newly allocated, unindexed ID that never reached the database
        // cannot be active. Undo its own write without using a disposed Ref.
        if (!_ref.mounted && profileId == null &&
            await _database.profilesDao.get(pending.id) == null) {
          if (write != null) {
            await write.rollback();
          } else if (_saveProfile != null) {
            await _deleteFile(pending.id);
          }
          throw const ProfileSyncCancelled();
        }
        write?.abandonForSessionEnd();
        await deleteProfile(pending.id, recoveryOwner: recoveryOwner);
        throw const ProfileSyncCancelled();
      }
      try {
        // For an indexed subscription the reserving service owns compensation
        // in its mutation lane. Only it knows whether the logout stop failed;
        // retrying here with a disposed Ref would silently bypass that failure.
        if (!cancelled) {
          await write?.rollback();
        } else if (recoveryOwner is ReservedProfileOwner) {
          await write?.rollback(restoreReplacement: () async {
            if (!await recoveryOwner.retainOnCancel(pending.id)) return false;
            if (existing == null || await _database.profilesDao.get(pending.id) != existing) {
              throw StateError('Profile row changed before recovery');
            }
            return true;
          });
        }
      } catch (recoveryError, recoveryStack) {
        SentryBootstrap.captureException(
          recoveryError,
          stackTrace: recoveryStack,
          where: 'subscription profile recovery; backup retained',
        );
      }
      if (cancelled) throw const ProfileSyncCancelled();
      Error.throwWithStackTrace(error, stack);
    } finally {
      final cleanupError = await write?.cleanup();
      if (cleanupError != null) {
        SentryBootstrap.captureException(
          cleanupError,
          where: 'subscription temporary file cleanup',
        );
      }
    }
  }

  static final _recoveryDiagnostics = ProfileRecoveryDiagnostics((warning) {
    SentryBootstrap.captureFromSdk(
      'warning',
      'Subscription recovery material retained: ${warning.name}',
    );
  });

  final _deactivations = <int, Future<void>>{};

  @override
  Future<void> deactivateProfile(int profileId) => _deactivations.putIfAbsent(
    profileId,
    () => _deactivateProfile(profileId).whenComplete(() {
      _deactivations.removeWhere((id, _) => id == profileId);
    }),
  );

  Future<void> _deactivateProfile(int profileId) async {
    if (!_ref.mounted) throw StateError('Cannot confirm Profile deactivation');
    // 仅停用当前正被使用的账号 Profile；选中的手工/其他账号 Profile 不应被误断。
    if (_ref.read(currentProfileIdProvider) == profileId) {
      if (_ref.read(isStartProvider)) {
        final stopped = await _ref.read(setupActionProvider.notifier).setRunning(false);
        if (!stopped) throw StateError('Profile deactivation failed');
      }
      // 停止期间用户可能切换 Profile，再确认选择态才清掉旧选择。
      if (!_ref.mounted) throw StateError('Cannot confirm Profile deactivation');
      if (_ref.read(currentProfileIdProvider) == profileId) {
        // SetupAction clears runtime before the listener acknowledges a manual
        // stop. A second stop would supersede its rollback on failure.
        if (!_ref.read(setupActionProvider.notifier).profileRunSettled ||
            _ref.read(runningVpnOptionsProvider) != null) {
          throw StateError('Profile listener stop not confirmed');
        }
        // A zero runtime can also mean STOPPING. Only an explicit native
        // acknowledgement permits cleanup, never a missing channel or timeout.
        final channel = _androidService ?? service?.methodChannel;
        if (channel != null) {
          final stopped = await channel.invokeMethod<bool>('xbAwaitStopped')
              .timeout(const Duration(seconds: 5));
          if (!_ref.mounted || stopped != true) {
            throw StateError('Android service stop not confirmed');
          }
          if (_ref.read(currentProfileIdProvider) != profileId) return;
          if (!_ref.read(setupActionProvider.notifier).profileRunSettled ||
              _ref.read(isStartProvider) || _ref.read(runningVpnOptionsProvider) != null) {
            throw StateError('Profile restarted during Android service check');
          }
        }
        _ref.read(currentProfileIdProvider.notifier).value = null;
      }
    }
  }

  @override
  Future<void> deleteProfile(
    int profileId, {
    ProfileRecoveryOwner? recoveryOwner,
  }) async {
    // A missing Ref is not evidence that the VPN stopped. With a live Ref
    // always recheck selection, even after an earlier successful stop.
    if (_ref.mounted || recoveryOwner is! DeactivatedProfileOwner ||
        recoveryOwner.profileId != profileId) {
      await deactivateProfile(profileId);
    }
    // 明文文件和 DB 任一步失败都抛出，服务保留外挂索引以供恢复，不能假报清理成功。
    await _deleteFile(profileId);
    if (recoveryOwner != null) {
      await XbProfileFileWrite.cleanupOwned(
        targetPath: await _profilePath(profileId),
        owner: recoveryOwner,
        diagnostics: _recoveryDiagnostics,
      );
    }
    await _database.profiles.remove((t) => t.id.equals(profileId));
    // 旧订阅服务可能已被认证编排 dispose。补偿删除仍完成持久化，不能再触碰其 Ref。
    if (_ref.mounted) _ref.invalidate(profilesProvider);
  }

  Future<void> _deleteFile(int profileId) async {
    final path = await _profilePath(profileId);
    await XbProfileFileWrite.removeFileIfPresent(path);
  }

  @override
  List<int> currentProfileIds() =>
      _ref.read(profilesProvider).map((p) => p.id).toList();

  @override
  int? get selectedProfileId => _ref.read(currentProfileIdProvider);

  @override
  Future<bool> hasWrittenProfile(int profileId) async {
    if (!await XbProfileFileWrite.hasPayload(await _profilePath(profileId))) {
      return false;
    }
    // The base profile deletion commits the row independently of this port.
    // Read it last: an old YAML file alone cannot confirm a deleted row.
    final row = await (_database.select(_database.profiles)
          ..where((t) => t.id.equals(profileId)))
        .getSingleOrNull();
    return row != null;
  }
}
