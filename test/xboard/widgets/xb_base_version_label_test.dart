import 'package:fl_clash/xboard/util/app_version.dart';
import 'package:fl_clash/xboard/widgets/xb_base_version_label.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  testWidgets('关于页读已安装底座版本，构建时间仅用于产品展示', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Fixture',
      packageName: 'test.fixture',
      version: '0.9.5',
      buildNumber: '60',
      buildSignature: '',
    );
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: XbBaseVersionLabel(style: TextStyle()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('内核 0.9.5'), findsOneWidget);
    expect(
      xbDisplayVersionLabel(),
      kBuildTag.isEmpty ? 'v$kProductVersion' : 'v$kBuildTag',
    );
  });
}
