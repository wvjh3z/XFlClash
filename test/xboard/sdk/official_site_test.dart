import 'dart:async';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:mocktail/mocktail.dart';
import '../../_fixtures/fake_xboard_sdk.dart';
import 'order_http_fixture.dart';

class _Config extends Mock implements sdk.ConfigApi {}
class _Sites extends Mock implements sdk.ShareLinkApi {}

void main() {
  const path = '/api/v1/user/getQuickLoginUrl';
  const envelope = {'_preserve_envelope': true};
  const home = 'https://site.example/store/';
  late FakeXBoardSDK instance;
  late OrderFixtureHttp http;
  late _Config config;
  late XboardServiceImpl service;
  setUp(() {
    instance = FakeXBoardSDK()..setupFor(XbScenario.loggedIn);
    http = OrderFixtureHttp(); config = _Config();
    when(() => http.endpointRevision).thenReturn(0);
    when(() => http.currentBaseUrl).thenReturn('https://panel.test/api');
    when(() => instance.httpService).thenReturn(http);
    when(() => instance.config).thenReturn(config);
    when(config.getConfig).thenAnswer((_) async => const sdk.ConfigModel(appUrl: home));
    service = XboardServiceImpl(sdk: instance);
  });
  test('guests use the configured site without minting a login link', () async {
    instance.setupFor(XbScenario.loggedOut);
    when(() => instance.httpService).thenReturn(http);
    when(() => instance.config).thenReturn(config);
    final result = await XboardServiceImpl(sdk:instance).getOfficialSiteUrl(quickLogin:false,isActive:()=>true);
    expect(result.dataOrNull.toString(),home);
    verifyNever(() => http.postRequest(any(),any()));
  });
  test('each signed-in tap gets a fresh same-site login link', () async {
    var calls=0;
    when(() => http.postRequest(path,any(),extra:envelope)).thenAnswer((_) async => {'data':'$home#/login?verify=fixture${++calls}&redirect=dashboard'});
    for(var i=1;i<=2;i++) {
      final result=await service.getOfficialSiteUrl(quickLogin:true,isActive:()=>true);
      expect(result.dataOrNull?.fragment,'/login?verify=fixture$i&redirect=dashboard');
    }
  });
  test('a late response cannot launch after the session changes', () async {
    var active=true;
    final gate=Completer<Map<String,dynamic>>(), started=Completer<void>();
    when(() => http.postRequest(path,any(),extra:envelope)).thenAnswer((_){started.complete();return gate.future;});
    final result=service.getOfficialSiteUrl(quickLogin:true,isActive:()=>active);
    await started.future;active=false;gate.complete({'data':'$home#/login?verify=fixture&redirect=dashboard'});
    expect((await result).dataOrNull,isNull);
  });
  for(final bad in ['https://other.example/#/login?verify=fixture&redirect=dashboard','http://site.example/#/login?verify=fixture&redirect=dashboard',home]) {
    test('reject unexpected login destination $bad',() async {
      when(() => http.postRequest(path,any(),extra:envelope)).thenAnswer((_) async=>{'data':bad});
      expect((await service.getOfficialSiteUrl(quickLogin:true,isActive:()=>true)).dataOrNull,isNull);
    });
  }

  for (final mode in ['verified', 'fallback', 'forged', 'cancel', 'no winner', 'wrong issuer', 'conflict', 'panel changed']) {
    test('quick login to verified site: $mode', () async {
      final api = _Sites();
      when(() => instance.shareLink).thenReturn(api);
      when(api.getLoginSites).thenAnswer((_) async {
        if (mode == 'fallback') throw const FormatException('certificate failure');
        return [
          (region: sdk.OfficialSiteRegion.china, name: '国内站', base: Uri.parse('https://mirror.test/daishu///')),
          (region: sdk.OfficialSiteRegion.overseas, name: '不安全', base: Uri.parse('http://other.test/')),
        ];
      });
      var selected = false, active = true;
      var calls = 0;
      when(() => http.postRequest(path, any(), extra: envelope)).thenAnswer((_) async {
        expect(selected, isTrue);
        calls++;
        final issuer = mode == 'wrong issuer' ? 'https://other.test/' : home;
        return {
          'status': 'success', if (mode == 'conflict') 'success': false,
          'data': '$issuer#/login?verify=fixture&redirect=dashboard&extra=omit',
        };
      });
      final result = await service.getOfficialSiteUrl(quickLogin: true, isActive: () => active, select: (sites) async {
        selected = true;
        expect(sites, hasLength(1));
        expect(sites.single.base.fragment, isEmpty);
        expect(sites.single.base.query, isEmpty);
        if (mode == 'forged') {
          return XbOfficialSite(region: XbSiteRegion.china, name: '假站', base: Uri.parse('https://unknown.test/'));
        }
        if (mode == 'cancel') active = false;
        if (mode == 'panel changed') when(() => http.currentBaseUrl).thenReturn('https://new.test/');
        return mode == 'no winner' ? null : sites.single;
      });
      expect(selected, isTrue);
      if (mode == 'verified' || mode == 'fallback') {
        final base = mode == 'verified' ? 'https://mirror.test/daishu/' : home;
        expect(result.dataOrNull.toString(), '$base#/login?verify=fixture&redirect=dashboard');
      } else {
        expect(result.dataOrNull, isNull);
      }
      expect(calls, ['verified', 'fallback', 'wrong issuer', 'conflict'].contains(mode) ? 1 : 0);
      verifyNever(api.getOfficialSites);
    });
  }
}
