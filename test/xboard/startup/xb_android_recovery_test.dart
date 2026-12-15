@TestOn('linux || windows')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/bootstrap.dart' show xbDataDirectoryLock;
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/main.dart' as app;
import 'package:fl_clash/pages/error.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/sdk/secure_storage_token_storage.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' show TokenStorage;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _Preferences extends InMemorySharedPreferencesStore {
  _Preferences() : super.empty();
  bool loseMarker = false;
  bool rejectClear = false;
  bool throwAfterClear = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (loseMarker && !key.startsWith('flutter.')) return true;
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> clear() async {
    if (rejectClear) return false;
    final result = await super.clear();
    if (throwAfterClear) throw StateError('Lost clear reply');
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group(
    'Android startup recovery',
    _recoveryTests,
    skip: const String.fromEnvironment('XB_NATIVE_ID') != '',
  );
}

void _recoveryTests() {
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final brand = XboardConfig.fromEnvironment().flavorId;
  final other = brand == 'brand_a' ? 'brand_b' : 'brand_a';
  late _Preferences store;
  late File db;
  late File profile;
  late InitErrorApp page;
  final native = <String, String>{};
  var offline = false;
  var readOnly = false;
  var legacyReads = 0;

  Future<TokenStorage> cold([String? namespace]) async {
    SharedPreferences.resetStatic();
    return SecureStorageTokenStorage.create(
      namespace: namespace ?? brand,
      fallbackAesKey: Uint8List(32),
    );
  }

  setUpAll(() async {
    final root = await Directory.systemTemp.createTemp('xb-android-recovery-');
    final support = AppPath.supportDirectory;
    final cache = AppPath.cacheDirectory;
    final platform = SharedPreferencesStorePlatform.instance;
    AppPath.supportDirectory = AppPath.cacheDirectory = () async => root;
    addTearDown(() async {
      await xbDataDirectoryLock.release();
      AppPath.supportDirectory = support;
      AppPath.cacheDirectory = cache;
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = platform;
      await root.delete(recursive: true);
    });
    db = File(await appPath.databasePath);
    profile = File('${await appPath.profilesPath}/fixture.yaml');
    for (final path in [db.path, await appPath.lockFilePath, profile.path]) {
      expect(path, startsWith('${root.path}${Platform.pathSeparator}'));
    }
    // The host lock still protects the real clearAppData callback in this test.
    expect(await xbDataDirectoryLock.acquire(), isTrue);
  });

  setUp(() async {
    SharedPreferences.resetStatic();
    store = _Preferences();
    SharedPreferencesStorePlatform.instance = store;
    await preferences.rebind();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    native.clear();
    offline = readOnly = false;
    legacyReads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      if (key == kXbAccessTokenKey && call.method == 'read') legacyReads++;
      if (offline || (readOnly && call.method != 'read')) {
        throw PlatformException(code: 'fixture_unavailable');
      }
      switch (call.method) {
        case 'read':
          return native[key];
        case 'write':
          native[key] = args['value'] as String;
          return null;
        case 'delete':
          native.remove(key);
          return null;
        default:
          throw StateError('Unexpected platform call');
      }
    });
    await db.writeAsString('fixture');
    await profile.parent.create(recursive: true);
    await profile.writeAsString('profile');
    page =
        app.initFailureApp(
              StateError('fixture'),
              StackTrace.current,
              isAndroid: true,
            )
            as InitErrorApp;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final source in ['v2', 'v1', 'v1-read-only']) {
    test('$source stays signed out after confirmed recovery', () async {
      if (source != 'v2') native[kXbAccessTokenKey] = 'fixture';
      readOnly = source == 'v1-read-only';
      final first = await cold();
      if (source == 'v2') await first.writeToken('fixture');
      expect(await first.readToken() == 'fixture', isTrue);
      expect(await (await cold()).readToken() == 'fixture', isTrue);
      final before = legacyReads;
      offline = true;
      await page.onClearData();
      expect(await db.exists(), isFalse);
      expect(await profile.exists(), isFalse);
      expect((await store.getAll()).isEmpty, isTrue);
      offline = readOnly = false;
      final guest = await cold();
      expect(await guest.readToken() == null, isTrue);
      expect(legacyReads, before);
      await guest.writeToken('new-fixture');
      expect(await (await cold()).readToken() == 'new-fixture', isTrue);
      expect(legacyReads, before);
    });
  }

  test(
    'reset before migration blocks only this brand even after fallback',
    () async {
      native[kXbAccessTokenKey] = 'fixture';
      await page.onClearData();
      offline = true;
      final guest = await cold();
      expect(await guest.readToken() == null, isTrue);
      await guest.writeToken('new-fixture');
      offline = false;
      expect(await (await cold()).readToken() == 'new-fixture', isTrue);
      expect(legacyReads, 0);
      native[kXbAccessTokenKey] = 'other-fixture';
      expect(await (await cold(other)).readToken() == 'other-fixture', isTrue);
      expect(legacyReads, 1);
    },
  );

  for (final encrypted in [false, true]) {
    for (final markerCommitted in [false, true]) {
      test(
        'no v2: encrypted=$encrypted, reset marker committed=$markerCommitted',
        () async {
          native[kXbAccessTokenKey] = 'native-fixture';
          if (encrypted) {
            await AesEncryptedSharedPrefsTokenStorage(
              aesKey: Uint8List(32),
            ).writeToken('encrypted-fixture');
          }
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('keep', true);
          store.loseMarker = !markerCommitted;
          store.rejectClear = markerCommitted;
          await expectLater(page.onClearData(), throwsStateError);
          expect(await db.readAsString(), 'fixture');
          expect(await profile.readAsString(), 'profile');
          expect(prefs.getBool('keep'), isTrue);
          final expected = markerCommitted
              ? null
              : encrypted
              ? 'encrypted-fixture'
              : 'native-fixture';
          expect(await (await cold()).readToken() == expected, isTrue);
          expect(legacyReads, markerCommitted || encrypted ? 0 : 1);
        },
      );
    }
  }

  test('lost clear reply never reimports v1 after v2 removal', () async {
    native[kXbAccessTokenKey] = 'old-fixture';
    await (await cold()).writeToken('current-fixture');
    final before = legacyReads;
    store.throwAfterClear = true;
    await expectLater(page.onClearData(), throwsStateError);
    expect(await db.readAsString(), 'fixture');
    expect(await profile.readAsString(), 'profile');
    expect((await store.getAll()).isEmpty, isTrue);
    expect(await (await cold()).readToken() == null, isTrue);
    expect(legacyReads, before);
  });

  test(
    'lost marker or rejected clear retains current v2 until retry',
    () async {
      native[kXbAccessTokenKey] = 'old-fixture';
      await (await cold()).writeToken('current-fixture');
      final before = legacyReads;
      store.loseMarker = true;
      await expectLater(page.onClearData(), throwsStateError);
      expect(await db.exists(), isTrue);
      expect(await (await cold()).readToken() == 'current-fixture', isTrue);
      store.loseMarker = false;
      store.rejectClear = true;
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getKeys();
      await expectLater(page.onClearData(), throwsStateError);
      expect(await db.readAsString(), 'fixture');
      expect(await profile.readAsString(), 'profile');
      expect(prefs.getKeys(), keys);
      expect(await (await cold()).readToken() == 'current-fixture', isTrue);
      expect(legacyReads, before);
      store.rejectClear = false;
      await page.onClearData();
      expect(await db.exists(), isFalse);
      expect(await profile.exists(), isFalse);
      expect(await (await cold()).readToken() == null, isTrue);
      expect(legacyReads, before);
    },
  );
}
