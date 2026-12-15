/// FlClash profile 操作的反腐层端口（R7 / D62 / conventions §2.1）。
///
/// 文件化订阅通过品牌暂存写入器复用底座validateProfile并原子落盘；直接在service中调用底座会让
/// 业务无法单测。生产端用 RiverpodProfileSyncPort，测试端注入 fake。
library;

import 'dart:typed_data';
import 'profile_recovery_owner.dart';
export 'profile_recovery_owner.dart';

/// 请求所属会话已经结束，端口不再提交或激活它的 Profile。
class ProfileSyncCancelled implements Exception {
  const ProfileSyncCancelled();
}

/// A reserved write can outlive its Ref. Before discarding the backup, check
/// whether the ending session must keep this Profile after a failed stop.
class ReservedProfileOwner extends ProfileRecoveryOwner {
  const ReservedProfileOwner(super.flavor, super.ownerHash, this.retainOnCancel);

  final Future<bool> Function(int profileId) retainOnCancel;
}

/// A live port already confirmed this specific ID was stopped or not selected
/// during the same owner cleanup. The deferred delete may outlive that Ref.
class DeactivatedProfileOwner extends ProfileRecoveryOwner {
  const DeactivatedProfileOwner(super.flavor, super.ownerHash, this.profileId);

  final int profileId;
}

/// Core disconnected before validation or activation. Keep any committed
/// row and retry with the reserved ID only after the same session is ready.
class ProfileValidationDeferred implements Exception {
  const ProfileValidationDeferred();
}

/// Validation could not finish because the core was temporarily unavailable.
/// The service may retry a bounded number of times while the session is current.
class ProfileValidationUnavailable implements Exception {
  const ProfileValidationUnavailable(this.cause);
  final Object cause;
  @override
  String toString() => 'Profile validation temporarily unavailable';
}

/// profile 同步端口（封装 FlClash Profile.update / putProfile / updateProfile / del）。
abstract interface class ProfileSyncPort {
  /// 用订阅 URL 新建并拉取 profile（`Profile.normal(url).update()` + putProfile first-win）。
  /// 返回新 profile 的 id（FlClash Profile.id，int snowflake）。
  Future<int> createAndPutProfile({required String url, required String label});

  /// 更新已存在 profile 的 url 并重新拉取（endpoint 切换 / 主动刷新走此）。
  Future<void> updateProfileUrl({required int profileId, required String url});

  /// R4.1 文件化订阅：用**已解密的明文 ClashMeta YAML 字节**写本地文件 profile（file 型，
  /// url 为空），校验通过后激活 + 通知 core 重载。SDK 自拉密文 → 解密 → 走此写文件（绕过
  /// `Profile.update` 的 URL 拉取，FlClash 只认明文文件）。
  ///
  /// [profileId]：已存在则原地覆写（保留 id，core 重载），null 则新建。
  /// 返回写入的profile id。校验拒绝抛MessageException；临时内核错误包装ProfileValidationUnavailable，调用方有限重试，其他文件/数据库错误不自动重拉订阅。
  /// [beforeWrite] durably reserves the chosen ID before any file/main DB side effect.
  /// Missing main rows reuse a supplied ID so retries keep their ownership evidence.
  /// [isSessionCurrent] 在异步校验/写盘之后、提交和激活之前重新校验会话；失效时清理
  /// 该次写出的旧账号文件并抛 [ProfileSyncCancelled]，不能激活晚到订阅。
  Future<int> putFileProfile({
    required int? profileId,
    required Uint8List yamlBytes,
    required String label,
    bool Function()? isSessionCurrent,
    Future<void> Function(int profileId)? beforeWrite,
    ProfileRecoveryOwner? recoveryOwner,
  });

  /// Stop using an owned Profile without racing its in-flight file write.
  Future<void> deactivateProfile(int profileId);

  /// 删除旧账号 Profile 的持久记录和明文文件；正在使用该 Profile 时先停用。
  /// 删除失败必须抛出，调用方保留索引作为恢复线索；手动/其他账号 Profile 不受影响。
  Future<void> deleteProfile(
    int profileId, {
    ProfileRecoveryOwner? recoveryOwner,
  });

  /// 当前 FlClash 所有 profile id（孤儿对账用，§C）。
  List<int> currentProfileIds();

  int? get selectedProfileId;

  /// Check the persisted row and file before confirming an earlier write.
  Future<bool> hasWrittenProfile(int profileId);
}
