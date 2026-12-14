@TestOn('linux')
library;

import 'dart:io';

import 'package:fl_clash/common/window.dart';
import 'package:fl_clash/models/config.dart';
import 'package:fl_clash/xboard/config/desktop_policy.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';

import '../../helpers/fake_desktop_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const display = DesktopDisplay(
    bounds: Rect.fromLTWH(0, 0, 1600, 1000),
    workArea: Rect.fromLTWH(0, 0, 1600, 1000),
    isPrimary: true,
  );
  for (final brand in ['brand_a', 'brand_b']) {
    for (final formA in [false, true]) {
      for (final saved in [false, true]) {
        test(
          '$brand formA=$formA saved=$saved sets size and limits before placement',
          () async {
            final config = XboardConfig(
              subscribeUserAgent: 'fixture',
              devApiEndpoint: '',
              devSubscriptionEndpoint: '',
              debug: false,
              kIsTest: true,
              flavorId: brand,
              formA: formA,
            );
            final size = saved
                ? const Size(1140, 720)
                : formA
                ? const Size(1280, 800)
                : defaultWindowSize;
            final desktop = FakeDesktopWindow(
              (call) => switch (call.method) {
                'isPositionSupported' => true,
                'getDisplays' => const [display],
                'getBounds' => Offset.zero & size,
                'getCursorPosition' => Offset.zero,
                _ => null,
              },
            )..install();
            // The unbranded branch normally writes a desktop entry. Stop it
            // before any filesystem mutation or invocation of xdg-mime.
            await IOOverrides.runZoned(
              () => Window().init(
                11,
                saved
                    ? const WindowProps(
                        width: 1140,
                        height: 720,
                        left: 40,
                        top: 50,
                      )
                    : const WindowProps(),
                sizes: config.desktopWindowSizes,
              ),
              createFile: (_) => throw const FileSystemException('fixture'),
            );
            final geometry = desktop.calls
                .where(
                  (c) =>
                      c.method == 'setBounds' || c.method == 'setMinimumSize',
                )
                .toList();
            expect(geometry.map((c) => c.method), [
              'setBounds',
              'setMinimumSize',
              'setBounds',
            ]);
            expect(geometry.first.arguments, {
              'width': size.width,
              'height': size.height,
            });
            expect(
              geometry[1].arguments,
              formA
                  ? {'width': 1000, 'height': 680}
                  : {'width': 380, 'height': 400},
            );
            expect(
              geometry.last.arguments,
              saved
                  ? {'x': 40, 'y': 50}
                  : {
                      'x': (1600 - size.width) / 2,
                      'y': (1000 - size.height) / 2,
                    },
            );
            expect(config.disableDesktopShortcuts, formA);
          },
        );
      }
    }
  }
}
