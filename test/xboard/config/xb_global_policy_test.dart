import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/xboard/config/xb_global_policy.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/data/xboard_database.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  for (final flavor in ['brand_a', 'brand_b']) {
    test(
      '$flavor: only managed subscriptions get a runtime selector',
      () async {
        XboardConfig.bind(
          XboardConfig(
            subscribeUserAgent: 'test',
            devApiEndpoint: '',
            devSubscriptionEndpoint: '',
            debug: false,
            kIsTest: true,
            formA: true,
            flavorId: flavor,
          ),
        );
        addTearDown(XboardConfig.resetForTest);
        final db = XboardDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final container = ProviderContainer(
          overrides: [xboardDatabaseProvider.overrideWithValue(db)],
        );
        addTearDown(container.dispose);
        await db.putIndex(profileId: 1, flavorId: flavor, userIdHash: 'owner');
        await db.putIndex(profileId: 2, flavorId: 'other', userIdHash: 'other');
        for (final id in [2, 3]) {
          expect(await xbGlobalProfile(container, id), isNull);
        }
        final template = (await xbGlobalProfile(container, 1))!;
        final fixture = loadYaml(
          await File('core/testdata/xboard_global.yaml').readAsString(),
        );
        expect(fixture['x-xboard-global'], template);
        expect(template['name'], 'GLOBAL');
        expect(template['icon'], xbGlobalIcon);
        expect(template['type'], 'select');
        expect(template['hidden'], true);
        expect(template.containsKey('include-all-providers'), isFalse);
        expect(template.containsKey('filter'), isFalse);
        expect(
          xbGlobalIcon,
          startsWith('data:image/svg+xml;name=xb-global-v1;base64,'),
        );
        expect(template['empty-fallback'], 'REJECT');
        expect(template['exclude-filter'], xbGlobalExclude);
        expect(
          (template['exclude-type'] as String).split('|'),
          containsAll(['Direct', 'Reject', 'Dns', 'Rematch']),
        );
      },
    );
  }

  test(
    'subscription metadata is excluded, capacity and genuine Telegram lines survive',
    () {
      final exclude = RegExp(
        xbGlobalExclude.substring(4),
        caseSensitive: false,
      );
      for (final name in [
        '   ',
        'DIRECT',
        'REJECT',
        '剩余流量 100 GB',
        '日本套餐到期',
        '香港官网',
        '🇭🇰 流量 100GB',
        '🇺🇸 100 GB | 500 GB',
        '🇯🇵 账户余额：50元',
        '流量已耗尽',
        '还剩 3 天',
        'Traffic Left: 50 GB',
        '本月可用 100GB',
        '可用额度 23 GB',
        '30 days left',
        'Data left: 3GB',
        '12.5 GB of 90 GB',
      ]) {
        expect(exclude.hasMatch(name), isTrue, reason: name);
      }
      for (final name in [
        '普通线路 100GB',
        '香港 Telegram 专线',
        '香港-不计流量',
        '日本 01',
        'Z',
        'A',
      ]) {
        expect(exclude.hasMatch(name), isFalse, reason: name);
      }
    },
  );
}
