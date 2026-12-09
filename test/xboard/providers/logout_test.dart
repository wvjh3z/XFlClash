/// W3.6.8 — R4.5 logout 编排 + idempotency 测试矩阵（数据一致性总章 § B）。
///
/// 覆盖：
/// - 正常 logout → authState 切 unauthenticated + 调反腐层 logout
/// - 反腐层 logout 失败（返 XbFailure）→ 仍切 unauthenticated（永不卡中间态）
/// - 重入 logout（连点登出）→ idempotent，service.logout 合并一次，终态 unauthenticated
/// - logout 数据层条件清除所捕获 SDK 会话，存储失败仍结束内存会话。

library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' hide AuthState;
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart'
    as sdk_types
    show AuthState;
import 'package:mocktail/mocktail.dart';

import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:fl_clash/xboard/data/xboard_database.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:fl_clash/xboard/services/bootstrap_decryptor.dart';
import 'package:fl_clash/xboard/services/encrypted_subscription_service.dart';
import 'package:fl_clash/xboard/services/profile_sync_port.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/util/pii_mask.dart';

import '../../_fixtures/fake_token_storage.dart';

class _MockService extends Mock implements XboardService {}

class _MockSdk extends Mock implements XBoardSDK {}

/// 内存 fake profile 端口（记录删除调用，验证 step 4）。
class _FakePort implements ProfileSyncPort {
  final Map<int, String> profiles = {};
  final List<int> deleted = [];

  @override
  Future<int> createAndPutProfile({
    required String url,
    required String label,
  }) async {
    profiles[999] = url;
    return 999;
  }

  @override
  Future<void> updateProfileUrl({
    required int profileId,
    required String url,
  }) async {}

  @override
  Future<int> putFileProfile({
    required int? profileId,
    required Uint8List yamlBytes,
    required String label,
    bool Function()? isSessionCurrent,
    Future<void> Function(int profileId)? beforeWrite,
    ProfileRecoveryOwner? recoveryOwner,
  }) async {
    final id = profileId ?? 777;
    await beforeWrite?.call(id);
    profiles[id] = 'file';
    return id;
  }

  @override
  Future<void> deactivateProfile(int profileId) async {}

  @override
  Future<void> deleteProfile(
    int profileId, {
    ProfileRecoveryOwner? recoveryOwner,
  }) async {
    deleted.add(profileId);
    profiles.remove(profileId);
  }

  @override
  List<int> currentProfileIds() => profiles.keys.toList();

  @override
  int? get selectedProfileId => null;

  @override
  Future<bool> hasWrittenProfile(int profileId) async => profiles.containsKey(profileId);
}

void main() {
  group('AuthStateNotifier.logout 编排（step 6）', () {
    late _MockService service;
    late ProviderContainer c;

    setUp(() {
      service = _MockService();
      c = ProviderContainer(
        overrides: [xboardServiceProvider.overrideWithValue(service)],
      );
    });
    tearDown(() => c.dispose());

    test('正常 logout → 切 unauthenticated + 调反腐层 logout', () async {
      when(
        () => service.logout(),
      ).thenAnswer((_) async => XbResult<void>.success(null));
      c.read(authStateProvider.notifier).markAuthenticated();

      await c.read(authStateProvider.notifier).logout();

      expect(c.read(authStateProvider), AuthState.unauthenticated);
      verify(() => service.logout()).called(1);
    });

    test('反腐层 logout 失败 → 仍切 unauthenticated（不卡中间态）', () async {
      when(() => service.logout()).thenAnswer(
        (_) async =>
            XbResult<void>.failure(XbDomainError.unexpected('logout', 'boom')),
      );
      c.read(authStateProvider.notifier).markAuthenticated();

      await c.read(authStateProvider.notifier).logout();

      expect(c.read(authStateProvider), AuthState.unauthenticated);
    });

    test('重入 logout（连点）→ idempotent，终态 unauthenticated', () async {
      when(
        () => service.logout(),
      ).thenAnswer((_) async => XbResult<void>.success(null));
      c.read(authStateProvider.notifier).markAuthenticated();

      await Future.wait([
        c.read(authStateProvider.notifier).logout(),
        c.read(authStateProvider.notifier).logout(),
      ]);

      expect(c.read(authStateProvider), AuthState.unauthenticated);
      verify(() => service.logout()).called(1); // 同一会话退出共用清理 Future
    });
  });

  group('logout step 4：删 file profile + 外挂索引（数据一致性 § B）', () {
    late _MockService service;
    late _FakePort port;
    late XboardDatabase db;
    late ProviderContainer c;
    const token = 'tokA';

    setUp(() async {
      service = _MockService();
      port = _FakePort();
      db = XboardDatabase(NativeDatabase.memory());
      when(
        () => service.logout(),
      ).thenAnswer((_) async => XbResult<void>.success(null));

      // 预置：当前用户 token=tokA 已同步出一个 profile（id=777）+ 索引。
      final hash = userIdHashFromToken(token);
      await port.putFileProfile(
        profileId: null,
        yamlBytes: Uint8List(0),
        label: '我的套餐',
      );
      await db.putIndex(profileId: 777, flavorId: 'brandA', userIdHash: hash);

      final subService = XboardSubscriptionService(
        service: service,
        encrypted: EncryptedSubscriptionService(
          decryptor: BootstrapDecryptor(aesKey: null),
        ),
        profilePort: port,
        db: db,
        tokenStorage: FakeTokenStorage(initialToken: token),
        flavorId: 'brandA',
      );

      c = ProviderContainer(
        overrides: [
          xboardServiceProvider.overrideWithValue(service),
          subscriptionServiceProvider.overrideWithValue(subService),
        ],
      );
    });
    tearDown(() async {
      c.dispose();
      await db.close();
    });

    test('logout → 删 profile 777 + 清索引 + 切 unauthenticated', () async {
      c.read(authStateProvider.notifier).markAuthenticated();

      await c.read(authStateProvider.notifier).logout();

      // step 4：profile 被删 + 索引清空。
      expect(port.deleted, contains(777));
      expect(
        await db.findProfileId(
          flavorId: 'brandA',
          userIdHash: userIdHashFromToken(token),
        ),
        isNull,
      );
      // step 5：反腐层 logout 调用。
      verify(() => service.logout()).called(1);
      // step 6：切未登录。
      expect(c.read(authStateProvider), AuthState.unauthenticated);
    });
  });

  group('XboardServiceImpl.logout 条件本地清理', () {
    late _MockSdk sdk;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      sdk = _MockSdk();
      when(() => sdk.authSession).thenReturn(
        const AuthSessionSnapshot(
          revision: 7,
          state: sdk_types.AuthState.authenticated,
        ),
      );
      when(() => sdk.getToken()).thenAnswer((_) async => 'test-token');
      when(() => sdk.clearTokenIfSession(7)).thenAnswer((_) async => true);
    });

    test('只清退出时捕获的 revision，不调用服务端或无条件清Token', () async {
      final result = await XboardServiceImpl(sdk: sdk).logout();
      expect(result.isSuccess, isTrue);
      verify(() => sdk.clearTokenIfSession(7)).called(1);
      verifyNever(() => sdk.clearToken());
      verifyNever(() => sdk.auth);
    });

    test('持久化删除失败仍收尾缓存，并保持结果契约', () async {
      when(
        () => sdk.clearTokenIfSession(7),
      ).thenThrow(Exception('storage error'));
      final result = await XboardServiceImpl(sdk: sdk).logout();
      expect(result.isSuccess, isTrue);
      verify(() => sdk.clearTokenIfSession(7)).called(1);
    });
  });
}
