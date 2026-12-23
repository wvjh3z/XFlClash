import 'dart:convert';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/enum/enum.dart' show GeneralOverrideKey;
import 'package:fl_clash/models/models.dart';
import 'xboard_config.dart';

/// Kept until the brand default is durably saved, before any UI can change it.
String get xbInitialTlsPendingKey =>
    'xb_initial_tls_pending_v1_${XboardConfig.current.flavorId}';

const kXbIpv6DefaultAppliedKey = 'xb_ipv6_default_applied_v1';

Future<Config> xbMigrateWithInitialTlsDefault({
  required Future<Config> Function() migrate,
  required Future<bool> Function(Config) save,
}) async {
  if (!XboardConfig.current.formA) return migrate();
  final prefs = await SharedPreferences.getInstance();
  // A failed write can mutate SharedPreferences' cache. Always read persisted
  // state for retries; a corrupt existing config is never a fresh install.
  await prefs.reload();
  final key = xbInitialTlsPendingKey;
  var pending = prefs.getBool(key) == true;
  if (!pending &&
      !prefs.containsKey(configKey) &&
      !prefs.containsKey(clashConfigKey)) {
    if (!await prefs.setBool(key, true)) {
      throw StateError('Failed to record initial brand TLS preference');
    }
    await prefs.reload();
    if (prefs.getBool(key) != true) {
      throw StateError('Initial brand TLS preference marker was not persisted');
    }
    pending = true;
  }
  final config = await migrate();
  if (!pending) return config;
  // Share the durable first-install boundary. An existing configuration,
  // even without the legacy marker, may contain an explicit user choice.
  final applyIpv6 = prefs.getBool(kXbIpv6DefaultAppliedKey) != true;
  // The upstream runtime ticker also runs while hidden if the menu bar
  // displays speed. Only seed this choice inside the fresh-install boundary.
  final mac = defaultTargetPlatform == TargetPlatform.macOS;
  final patch = config.patchClashConfig;
  final initial = config.copyWith(
    appSettingProps: config.appSettingProps.copyWith(
      checkCertificate: false,
      showTrayTitle: mac ? false : config.appSettingProps.showTrayTitle,
    ),
    patchClashConfig: applyIpv6
        ? patch.copyWith(
            ipv6: true,
            generalOverrideKeys: {...patch.generalOverrideKeys, GeneralOverrideKey.ipv6},
          )
        : patch,
  );
  if (!await save(initial)) {
    throw StateError('Failed to save initial brand TLS preference');
  }
  await prefs.reload();
  final raw = prefs.getString(configKey);
  final stored = raw == null ? null : jsonDecode(raw);
  if (stored is! Map ||
      stored['appSettingProps'] is! Map ||
      (stored['appSettingProps'] as Map)['checkCertificate'] != false) {
    throw StateError('Initial brand TLS preference was not persisted');
  }
  if (mac && (stored['appSettingProps'] as Map)['showTrayTitle'] != false) {
    throw StateError('Initial menu bar speed preference was not persisted');
  }
  if (applyIpv6) {
    final saved = stored['patchClashConfig'];
    if (saved is! Map ||
        saved['ipv6'] != true ||
        saved['general-override-keys'] is! List ||
        !(saved['general-override-keys'] as List).contains('ipv6')) {
      throw StateError('Initial IPv6 preference was not persisted');
    }
    if (!await prefs.setBool(kXbIpv6DefaultAppliedKey, true)) {
      throw StateError('Failed to mark initial IPv6 preference');
    }
    await prefs.reload();
    if (prefs.getBool(kXbIpv6DefaultAppliedKey) != true) {
      throw StateError('Initial IPv6 marker was not persisted');
    }
  }
  if (!await prefs.remove(key)) {
    throw StateError('Failed to complete initial brand TLS preference');
  }
  await prefs.reload();
  if (prefs.containsKey(key)) {
    throw StateError('Initial brand TLS completion was not persisted');
  }
  return initial;
}
