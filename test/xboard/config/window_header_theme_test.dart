import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/manager/window_manager.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_ui_compatibility.dart';
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => loadAppLocalizations(const Locale('en')));

  for (final brightness in Brightness.values) {
    testWidgets('Prism captions and title with and without the inner Material '
        'theme ($brightness)', (tester) async {
      final caption = ValueNotifier(const WindowCaptionState());
      addTearDown(caption.dispose);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final boundary = GlobalKey();

      Future<Uint8List> pixels() async {
        final layer = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundary),
        );
        final bytes = await tester.runAsync(() async {
          final image = await layer.toImage();
          try {
            return (await image.toByteData())!.buffer.asUint8List();
          } finally {
            image.dispose();
          }
        });
        return bytes!;
      }

      // Exercise both platform layouts on every host. Capture just the bars,
      // including their alpha, before they composite onto the app background.
      Future<List<Uint8List>> render(bool wrapped, double? opacity) async {
        await mouse.moveTo(Offset.zero);
        final bars = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WindowHeaderBar(
              height: getWindowHeaderHeight(isDesktop: true, isMacOS: true),
              title: const Text('Test Client'),
              onDragStart: () {},
            ),
            WindowHeaderBar(
              height: getWindowHeaderHeight(isDesktop: true, isMacOS: false),
              backdropOpacity: opacity,
              onDragStart: () {},
              actions: WindowHeaderActions(
                state: caption,
                onPin: () {},
                onMinimize: () {},
                onMaximize: () {},
                onClose: () {},
              ),
            ),
          ],
        );
        await tester.pumpWidget(
          TestApp(
            includeNavigatorKey: false,
            theme: ThemeData(brightness: brightness),
            child: XbUiCompatibilityHost(
              child: Center(
                child: RepaintBoundary(
                  key: boundary,
                  child: wrapped
                      ? XbBrandTheme(
                          brandColor: const Color(0xFFDE1562),
                          child: bars,
                        )
                      : bars,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final close = find.byWidgetPredicate(
          (w) => w is CaptionIcon && w.glyph == CaptionGlyph.close,
        );
        expect(Theme.of(tester.element(close)).brightness, brightness);
        expect(find.text('Test Client'), findsOneWidget);
        final normal = await pixels();
        await mouse.moveTo(tester.getCenter(close));
        await tester.pumpAndSettle();
        final hovered = await pixels();
        expect(
          listEquals(normal, hovered),
          isFalse,
          reason: 'hover must paint',
        );
        return [normal, hovered];
      }

      Uint8List? opaque;
      for (final opacity in <double?>[null, 0.4]) {
        final reference = await render(true, opacity);
        final actual = await render(false, opacity);
        for (final (index, frame) in actual.indexed) {
          expect(
            listEquals(frame, reference[index]),
            isTrue,
            reason: 'opacity=$opacity hovered=${index == 1}',
          );
        }
        if (opaque != null) {
          expect(listEquals(opaque, actual.first), isFalse);
        }
        opaque = actual.first;
      }
    });
  }
}
