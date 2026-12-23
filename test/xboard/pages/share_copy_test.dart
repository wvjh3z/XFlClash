import 'dart:async';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/pages/invite_commission_page.dart';
import 'package:fl_clash/xboard/pages/share_friend_page.dart';
import 'package:fl_clash/xboard/pages/xb_about_page.dart';
import 'package:fl_clash/xboard/providers/invite_provider.dart';
import 'package:fl_clash/xboard/providers/share_link_provider.dart';
import 'package:fl_clash/xboard/util/app_version.dart';
import 'package:fl_clash/xboard/widgets/xb_copy_action.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _links = XbShareLink(
  enabled: true,
  primaryUrl: 'https://download.example/',
  backupUrl: 'https://backup.example/',
);

Finder _action(String label) => find.byWidgetPredicate(
  (widget) => widget is XbCopyAction && widget.label == label,
);

Future<void> _tap(WidgetTester tester, String label) async {
  final icon = find
      .descendant(of: _action(label), matching: find.byType(Icon))
      .last;
  await tester.ensureVisible(icon);
  await tester.tap(icon);
  await tester.pump();
}

void _clipboard(WidgetTester tester, Future<void> Function(String) write) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      await write((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

void _setup(WidgetTester tester, String brand, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1200);
  addTearDown(tester.view.reset);
  XboardConfig.bind(
    XboardConfig(
      appName: brand,
      flavorId: brand,
      debug: true,
      formA: true,
      kIsTest: true,
      subscribeUserAgent: 'fixture',
      devApiEndpoint: '',
      devSubscriptionEndpoint: '',
    ),
  );
  addTearDown(XboardConfig.resetForTest);
}

void main() {
  for (final (base, prefix) in [
    ('https://site.test', 'https://site.test'),
    ('https://site.test/', 'https://site.test'),
    ('https://site.test/daishu', 'https://site.test/daishu'),
    ('https://site.test/daishu/', 'https://site.test/daishu'),
    ('https://site.test/daishu///', 'https://site.test/daishu'),
    ('https://site.test/a%2Bb/v2/?old=1#test', 'https://site.test/a%2Bb/v2'),
    ('http://[::1]:8080/sub/', 'http://[::1]:8080/sub'),
  ]) {
    test('website registration preserves the exact base: $base', () {
      final site = XbOfficialSite(region: XbSiteRegion.china, name: '站点', base: Uri.parse(base));
      expect(site.invitationText('AbC98'), '$prefix/account/create/?code=AbC98\n\n邀您使用，登录注册，然后下载APP即可用');
      for (final invalid in [null, '', 'abc&key=1', 'a b', 'a' * 33]) {
        expect(site.invitationText(invalid), isEmpty);
      }
    });
  }

  for (final brand in ['brand_a', 'brand_b']) {
    for (final width in [390.0, 1100.0]) {
      testWidgets('$brand $width 官网邀请分组、手动复制、换码与禁用', (tester) async {
        _setup(tester, brand, width);
        final writes = <String>[];
        _clipboard(tester, (text) async {
          writes.add(text);
          if (writes.length == 1) throw PlatformException(code: 'denied');
        });
        var code = 'aB2';
        var enabled = true;
        final scope = ProviderContainer(overrides: [
          inviteInfoProvider.overrideWith((_) async => XbInviteInfo(
            code: code, registeredCount: 0, pendingYuan: 0, totalYuan: 0,
            commissionRate: 10, commissionBalanceYuan: 0, accountBalanceYuan: 0,
          )),
          commissionRecordsProvider.overrideWith((_) async => []),
          shareLinkProvider.overrideWith((_) async => _links),
          officialSitesProvider.overrideWith((_) async => enabled ? [
            XbOfficialSite(region: XbSiteRegion.overseas, name: '全球一站', base: Uri.parse('https://global.test')),
            XbOfficialSite(region: XbSiteRegion.china, name: '国内站', base: Uri.parse('https://cn.test/daishu/')),
          ] : []),
        ]);
        addTearDown(scope.dispose);
        await tester.pumpWidget(UncontrolledProviderScope(
          container: scope, child: const MaterialApp(home: InviteCommissionPage()),
        ));
        await tester.pumpAndSettle();
        expect(find.text('官网邀请链接'), findsOneWidget);
        expect(find.text('香港'), findsNothing);
        expect(tester.getTopLeft(find.text('国内')).dy, lessThan(tester.getTopLeft(find.text('海外')).dy));
        const label = '国内站邀请链接和邀请语';
        await _tap(tester, label);
        expect(writes.single, 'https://cn.test/daishu/account/create/?code=aB2\n\n邀您使用，登录注册，然后下载APP即可用');
        expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, writes.single);
        await _tap(tester, label);
        expect(writes.last, writes.first);
        code = 'NewCode9';
        scope.invalidate(inviteInfoProvider);
        await tester.pumpAndSettle();
        expect(find.text('已复制'), findsNothing);
        await _tap(tester, '全球一站邀请链接和邀请语');
        expect(writes.last, 'https://global.test/account/create/?code=NewCode9\n\n邀您使用，登录注册，然后下载APP即可用');
        enabled = false;
        scope.invalidate(officialSitesProvider);
        await tester.pumpAndSettle();
        expect(find.text('官网邀请链接'), findsNothing);
        expect(_action('主要地址'), findsOneWidget);
        expect(_action('邀请码'), findsOneWidget);
      });

      testWidgets('$brand $width 邀请码未就绪时不提供普通下载链接', (tester) async {
        _setup(tester, brand, width);
        final writes = <String>[];
        _clipboard(tester, (text) async => writes.add(text));
        await tester.pumpWidget(ProviderScope(
          overrides: [
            inviteInfoProvider.overrideWith((_) async => const XbInviteInfo(
              code: null, registeredCount: 0, pendingYuan: 0, totalYuan: 0,
              commissionRate: 10, commissionBalanceYuan: 0, accountBalanceYuan: 0,
            )),
            commissionRecordsProvider.overrideWith((_) async => []),
            shareLinkProvider.overrideWith((_) async => _links),
          ],
          child: const MaterialApp(home: InviteCommissionPage()),
        ));
        await tester.pumpAndSettle();
        expect(find.text('取得有效邀请码后，才可复制邀请链接。'), findsOneWidget);
        expect(_action('主要地址'), findsNothing);
        expect(_action('备用地址'), findsNothing);
        expect(find.text('重新获取邀请码'), findsOneWidget);
        expect(writes, isEmpty);
      });

      testWidgets('$brand $width 主备分享和邀请码独立计时，失败可选取并重试', (tester) async {
        _setup(tester, brand, width);
        final writes = <String>[];
        _clipboard(tester, (text) async {
          writes.add(text);
          if (writes.length == 1) throw PlatformException(code: 'denied');
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              inviteInfoProvider.overrideWith(
                (_) async => const XbInviteInfo(
                  code: 'Ab2',
                  registeredCount: 0,
                  pendingYuan: 0,
                  totalYuan: 0,
                  commissionRate: 10,
                  commissionBalanceYuan: 0,
                  accountBalanceYuan: 0,
                ),
              ),
              commissionRecordsProvider.overrideWith((_) async => []),
              shareLinkProvider.overrideWith((_) async => _links),
            ],
            child: const MaterialApp(home: InviteCommissionPage()),
          ),
        );
        await tester.pumpAndSettle();
        await _tap(tester, '主要地址');
        expect(find.text('重试'), findsOneWidget);
        expect(
          tester.widget<SelectableText>(find.byType(SelectableText)).data,
          writes.single,
        );
        expect(writes.single, startsWith('下载地址：${_links.primaryUrl}\n温馨提示：'));
        expect(writes.single, endsWith('\n注册时填写我的邀请码：Ab2'));
        await _tap(tester, '主要地址');
        expect(find.byType(SelectableText), findsNothing);
        expect(writes.last, writes.first);
        await tester.pump(const Duration(seconds: 1));
        await _tap(tester, '备用地址');
        expect(writes.last, contains(_links.backupUrl));
        await tester.pump(const Duration(seconds: 1));
        await _tap(tester, '邀请码');
        expect(writes.last, 'Ab2');
        expect(find.text('已复制'), findsNWidgets(3));
        for (final remaining in [2, 1, 0]) {
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('已复制'), findsNWidgets(remaining));
        }
      });
    }
  }

  testWidgets('游客分享保留提示；刷新、换号和离页丢弃迟到结果', (tester) async {
    _setup(tester, 'brand_a', 390);
    final pending = <Completer<void>>[];
    final writes = <String>[];
    _clipboard(tester, (text) {
      writes.add(text);
      pending.add(Completer<void>());
      return pending.last.future;
    });
    var link = _links;
    final container = ProviderContainer(
      overrides: [
        shareLinkProvider.overrideWith((_) async => link),
        commissionReadOwnerProvider.overrideWith(
          (_) => (CommissionSession(1), null),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ShareFriendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, '主要地址');
    expect(writes.single, contains('请复制链接到浏览器中打开下载'));
    expect(writes.single, isNot(contains('邀请码')));
    link = const XbShareLink(
      enabled: true,
      primaryUrl: 'https://new.example/',
      backupUrl: '',
    );
    container.invalidate(shareLinkProvider);
    await tester.pumpAndSettle();
    await _tap(tester, '主要地址');
    expect(writes.last, contains(link.primaryUrl));
    pending.first.completeError(PlatformException(code: 'late'));
    await tester.pump();
    expect(find.text('正在复制…'), findsOneWidget);
    container.invalidate(commissionReadOwnerProvider);
    await tester.pumpAndSettle();
    pending[1].complete();
    await tester.pump();
    expect(find.text('已复制'), findsNothing);
    await _tap(tester, '主要地址');
    await tester.pumpWidget(const SizedBox.shrink());
    pending.last.completeError(PlatformException(code: 'late'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面内核版本失败可重试，获取成功前不提供复制', (tester) async {
    _setup(tester, 'brand_b', 1100);
    final retry = Completer<String>();
    var reads = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        aboutBaseVersionProvider.overrideWith((_) async {
          if (++reads == 1) throw StateError('unavailable');
          return retry.future;
        }),
      ],
      child: const MaterialApp(home: XbAboutPage()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('无法读取内核版本'), findsOneWidget);
    expect(_action('内核版本'), findsNothing);
    await tester.ensureVisible(find.text('重试'));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('正在读取内核版本…'), findsOneWidget);
    expect(_action('内核版本'), findsNothing);
    retry.complete('0.9.5');
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(tester.widget<XbCopyAction>(_action('内核版本')).text, '0.9.5');
  });

  testWidgets('关于页桌面复制两个实际版本，失败可选取；手机只展示', (tester) async {
    _setup(tester, 'brand_b', 1100);
    PackageInfo.setMockInitialValues(
      appName: 'Fixture',
      packageName: 'test.fixture',
      version: '0.9.5',
      buildNumber: '60',
      buildSignature: '',
    );
    final writes = <String>[];
    _clipboard(tester, (text) async {
      writes.add(text);
      if (writes.length == 2) throw PlatformException(code: 'denied');
    });
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: XbAboutPage())),
    );
    await tester.pumpAndSettle();
    await _tap(tester, '客户端版本');
    await _tap(tester, '内核版本');
    expect(writes, [xbDisplayVersionLabel(), '0.9.5']);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      '0.9.5',
    );
    await _tap(tester, '内核版本');
    expect(find.text('已复制'), findsNWidgets(2));
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byType(XbCopyAction), findsNothing);
    expect(find.text('内核 0.9.5'), findsOneWidget);
  });
}
