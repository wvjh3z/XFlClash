import 'dart:io';

import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/util/unix_update_abi.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart';
import 'package:flutter_xboard_sdk/src/core/http/http_service.dart';
import 'package:mocktail/mocktail.dart';

import '../_fixtures/fake_xboard_sdk.dart';

class _Updates extends Mock implements AppUpdateApi {}
class _Http extends Mock implements HttpService {}

/// Keep the production check and its endpoint validation; only stub the API.
Future<void> installUpdateCheck(
  WidgetTester tester,
  ProviderContainer container,
  Future<AppUpdateModel?> Function() respond,
) async {
  if (Platform.isLinux || Platform.isMacOS) {
    await tester.runAsync(unixUpdateAbi);
  }
  final instance = FakeXBoardSDK();
  final api = _Updates();
  final http = _Http();
  when(() => instance.httpService).thenReturn(http);
  when(() => http.endpointRecoveryEnabled).thenReturn(true);
  when(() => instance.authSession).thenReturn(
    const AuthSessionSnapshot(revision: 1, state: AuthState.authenticated),
  );
  when(instance.getToken).thenAnswer((_) async => 'fixture');
  when(() => instance.baseUrl).thenReturn('https://panel.invalid');
  when(() => instance.appUpdate).thenReturn(api);
  when(() => api.checkUpdate(
    platform: any(named: 'platform'),
    abi: any(named: 'abi'),
    currentVersionCode: any(named: 'currentVersionCode'),
  )).thenAnswer((_) => respond());
  final race = EndpointRaceController(probe: (_) async => true);
  addTearDown(race.dispose);
  await race.raceApi([const BootstrapEndpoint(url: 'https://panel.invalid')]);
  container.read(injectedRaceControllerProvider.notifier).set(race);
  container.read(xboardSdkProvider.notifier).set(instance);
}
