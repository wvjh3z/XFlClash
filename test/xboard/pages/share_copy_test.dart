import 'dart:async';

import 'package:fl_clash/ui/icons/icons.dart' show AppGlyphs, GlyphIcon;
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/pages/invite_commission_page.dart';
import 'package:fl_clash/xboard/pages/share_friend_page.dart';
import 'package:fl_clash/xboard/pages/xb_about_page.dart';
import 'package:fl_clash/xboard/providers/invite_provider.dart';
import 'package:fl_clash/xboard/providers/share_link_provider.dart';
import 'package:fl_clash/xboard/util/app_version.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbCard;
import 'package:fl_clash/xboard/widgets/xb_copy_action.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show buildXbTheme, XbTokens;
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
      expect(site.invitationText('AbC98'), '$prefix/account/create/?code=AbC98');
      for (final invalid in [null, '', 'abc&key=1', 'a b', 'a' * 33]) {
        expect(site.invitationText(invalid), isEmpty);
      }
    });
  }

  for (final brand in ['brand_a', 'brand_b']) {
    for (final width in [390.0, 1100.0]) {
      testWidgets('$brand $width 官网邀请仅显示站名、手动复制、换码与禁用', (tester) async {
        _setup(tester, brand, width);
        final writes = <String>[];
        final delayed = Completer<void>();
        _clipboard(tester, (text) async {
          writes.add(text);
          if (writes.length == 1) throw PlatformException(code: 'denied');
          if (writes.length == 4) await delayed.future;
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
            XbOfficialSite(
              region: XbSiteRegion.hongKong,
              name: width < 760 ? 'hk.test/path/' : 'hk.test',
              base: Uri.parse('https://hk.test/path/'),
            ),
          ] : []),
        ]);
        addTearDown(scope.dispose);
        await tester.pumpWidget(UncontrolledProviderScope(
          container: scope,
          child: MaterialApp(
            theme: buildXbTheme(
              brandColor: const Color(0xffce311f),
              brightness: brand == 'brand_a' ? Brightness.dark : Brightness.light,
            ),
            home: const InviteCommissionPage(),
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.text('官网邀请链接'), findsOneWidget);
        for (final name in ['官网邀请链接', '国内站', '主要地址']) {
          final text = find.text(name);
          final tokens = XbTokens.of(tester.element(text));
          expect(tester.widget<Text>(text).style!.color, tokens.on);
          expect((tokens.on.computeLuminance() - tokens.card.computeLuminance()).abs(), greaterThan(.5));
        }
        final globe = find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == AppGlyphs.proxies);
        expect(globe, findsOneWidget);
        expect(find.textContaining('邀请码不可删除修改。'), findsOneWidget);
        for (final region in XbSiteRegion.values) {
          expect(find.text(region.label), findsNothing);
        }
        expect(find.textContaining('.test'), findsNothing);
        final middle = tester.getTopLeft(find.text('官网 2')).dy;
        expect(tester.getTopLeft(find.text('国内站')).dy, lessThan(middle));
        expect(tester.getTopLeft(find.text('全球一站')).dy, greaterThan(middle));
        final link = find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == AppGlyphs.link);
        for (final label in ['国内站邀请链接', '官网 2邀请链接', '全球一站邀请链接', '主要地址', '备用地址']) {
          expect(find.descendant(of: _action(label), matching: link), findsOneWidget);
        }
        const label = '国内站邀请链接';
        Rect cardRect(String text) => tester.getRect(
          find.ancestor(of: find.text(text), matching: find.byType(XbCard)).first,
        );
        final official = cardRect('官网邀请链接');
        final downloads = cardRect('主要地址');
        expect(downloads.left, official.left);
        expect(downloads.right, official.right);
        expect(downloads.top - official.bottom, 40);
        expect(downloads.height, 131);
        expect(official.height, closeTo(381 - 2 * 57, 1));
        expect(tester.getCenter(find.text('官网 2')).dy - tester.getCenter(find.text('国内站')).dy, 57);
        final button = find.descendant(of: _action(label), matching: find.byType(TextButton));
        expect(tester.getSize(button), const Size(64, 48));
        expect(tester.widget<TextButton>(button).style!.minimumSize!.resolve({}), const Size(64, 38));
        await _tap(tester, label);
        expect(find.text('复制未成功，请${width >= 760 ? '选中' : '长按'}下方邀请链接手动复制。'), findsOneWidget);
        expect(writes.single, 'https://cn.test/daishu/account/create/?code=aB2');
        expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, writes.single);
        final fallback = tester.getRect(find.byType(SelectableText));
        expect(fallback.left, tester.getTopLeft(find.text('国内站')).dx);
        expect(fallback.right, lessThan(tester.getTopLeft(button).dx));
        expect(fallback.top, greaterThan(tester.getBottomLeft(find.text('国内站')).dy));
        await _tap(tester, label);
        expect(writes.last, writes.first);
        expect(find.text('国内站已复制，可以发给好友。'), findsOneWidget);
        expect(cardRect('官网邀请链接').height, official.height - 18);
        expect(find.byType(SelectableText), findsNothing);
        await _tap(tester, '官网 2邀请链接');
        expect(writes.last, 'https://hk.test/path/account/create/?code=aB2');
        expect(find.text('官网 2已复制，可以发给好友。'), findsOneWidget);
        expect(find.text('已复制'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(find.textContaining('邀请码不可删除修改。'), findsOneWidget);
        expect(find.text('已复制'), findsNothing);
        await _tap(tester, label);
        expect(find.text('正在复制…'), findsOneWidget);
        await _tap(tester, '官网 2邀请链接');
        expect(writes, hasLength(4));
        code = 'NewCode9';
        scope.invalidate(inviteInfoProvider);
        await tester.pumpAndSettle();
        expect(find.text('已复制'), findsNothing);
        expect(find.textContaining('可以发给好友。'), findsNothing);
        await _tap(tester, '全球一站邀请链接');
        expect(writes.last, 'https://global.test/account/create/?code=NewCode9');
        delayed.completeError(PlatformException(code: 'late'));
        await tester.pump();
        expect(find.text('全球一站已复制，可以发给好友。'), findsOneWidget);
        expect(find.byType(SelectableText), findsNothing);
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
        const hint = '温馨提示：请勿在微信 / QQ 等 App 内直接打开，请复制链接到浏览器中打开下载。';
        expect(writes.single, '下载地址：${_links.primaryUrl}\n$hint');
        await _tap(tester, '主要地址');
        expect(find.byType(SelectableText), findsNothing);
        expect(writes.last, writes.first);
        await tester.pump(const Duration(seconds: 1));
        await _tap(tester, '备用地址');
        expect(writes.last, '下载地址：${_links.backupUrl}\n$hint');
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

  testWidgets('窄屏双倍字号下长站名成功提示保持按钮位置，地址型名称不外露', (tester) async {
    _setup(tester, 'brand_b', 320);
    tester.view.physicalSize = const Size(320, 2600);
    final longName = '官网名称很长用于模拟显示测试' * 3;
    final writes = <String>[];
    _clipboard(tester, (text) async => writes.add(text));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        inviteInfoProvider.overrideWith((_) async => const XbInviteInfo(
          code: 'Ab2', registeredCount: 0, pendingYuan: 0, totalYuan: 0,
          commissionRate: 10, commissionBalanceYuan: 0, accountBalanceYuan: 0,
        )),
        commissionRecordsProvider.overrideWith((_) async => []),
        shareLinkProvider.overrideWith((_) async => _links),
        officialSitesProvider.overrideWith((_) async => [
          for (final (index, name) in [
            longName, 'other.test:8080/sub/', '//alias.test/path', 'HTTPS://alias.test', '官网 2.0',
            '国内站 https://cn.example.org/', '备用站（cn.example.org）', '示例.测试/入口',
            'cn.example.org./', '示例。测试', '01.国内站',
          ].indexed)
            XbOfficialSite(
              region: XbSiteRegion.china, name: name, base: Uri.parse('https://site.test/$index/'),
            ),
        ]),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const InviteCommissionPage(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('.test'), findsNothing);
    for (final name in [
      '官网 2', '官网 3', '官网 4', '官网 2.0',
      '官网 6', '官网 7', '官网 8', '官网 9', '官网 10', '01.国内站',
    ]) {
      expect(find.text(name), findsOneWidget);
    }
    final next = find.text('官网 2');
    final before = tester.getTopLeft(next);
    final button = find.descendant(of: _action('$longName邀请链接'), matching: find.byType(TextButton));
    await tester.tap(button);
    await tester.pump();
    expect(writes.single, 'https://site.test/0/account/create/?code=Ab2');
    expect(find.text('邀请链接已复制。'), findsOneWidget);
    expect(tester.getTopLeft(next), before);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('邀请链接已复制。'), findsNothing);
    expect(tester.getTopLeft(next), before);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale, count, pathLength) in [
    (const Size(320, 640), 2.0, 5, 5),
    (const Size(375, 667), 1.0, 20, 500),
    (const Size(954, 720), 1.0, 20, 5),
  ]) {
    testWidgets('$size 官网列表底部复制失败：提示、完整数据和重试同在当前行', (tester) async {
      _setup(tester, 'brand_b', size.width);
      tester.view.physicalSize = size;
      final path = 'a' * pathLength;
      final writes = <String>[];
      _clipboard(tester, (text) async {
        writes.add(text);
        if (writes.length == 1) throw PlatformException(code: 'denied');
      });
      await tester.pumpWidget(ProviderScope(
        overrides: [
          inviteInfoProvider.overrideWith((_) async => const XbInviteInfo(
            code: 'Ab2', registeredCount: 0, pendingYuan: 0, totalYuan: 0,
            commissionRate: 10, commissionBalanceYuan: 0, accountBalanceYuan: 0,
          )),
          commissionRecordsProvider.overrideWith((_) async => []),
          shareLinkProvider.overrideWith((_) async => _links),
          officialSitesProvider.overrideWith((_) async => [
            for (var i = 1; i <= count; i++)
              XbOfficialSite(region: XbSiteRegion.china, name: '站点$i', base: Uri.parse('https://s$i.test/$path/')),
          ]),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const InviteCommissionPage(),
        ),
      ));
      await tester.pumpAndSettle();
      final row = _action('站点$count邀请链接');
      final button = find.descendant(of: row, matching: find.byType(TextButton));
      if (button.evaluate().isEmpty) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -550));
        await tester.pumpAndSettle();
      }
      final scroll = Scrollable.of(tester.element(button)).position;
      final offset = scroll.pixels + tester.getCenter(button).dy - (size.height - 40);
      scroll.jumpTo(offset.clamp(0, scroll.maxScrollExtent));
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      final tip = find.descendant(of: row, matching: find.textContaining('复制未成功'));
      final link = find.descendant(of: row, matching: find.byType(SelectableText));
      expect(tester.widget<SelectableText>(link).data, 'https://s$count.test/$path/account/create/?code=Ab2');
      for (final target in [tip, link, button]) {
        expect(tester.getRect(target).top, greaterThanOrEqualTo(56));
        expect(tester.getRect(target).bottom, lessThanOrEqualTo(size.height));
      }
      expect(button.hitTestable(), findsOneWidget);
      // Do not call ensureVisible here: the user must be able to retry directly.
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(writes, [writes.first, writes.first]);
      expect(find.byType(SelectableText), findsNothing);
      expect(find.textContaining('复制未成功'), findsNothing);
      expect(tester.takeException(), isNull);
    });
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
