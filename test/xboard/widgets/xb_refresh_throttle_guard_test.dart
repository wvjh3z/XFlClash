import 'package:fl_clash/xboard/widgets/xb_refresh_throttle_guard.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _Page extends StatefulWidget {
  const _Page();

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with XbRefreshThrottleGuard {
  int builds = 0;
  int duration = 60;

  @override
  int get throttleSeconds => duration;

  @override
  Widget build(BuildContext context) {
    builds++;
    return ValueListenableBuilder<int>(
      valueListenable: cooldownSeconds,
      builder: (_, seconds, _) => Text('$seconds', textDirection: TextDirection.ltr),
    );
  }
}

void main() {
  testWidgets('only the refresh button ticks; hidden time does not reset its gate', (tester) async {
    await tester.pumpWidget(const _Page());
    final page = tester.state<_PageState>(find.byType(_Page));
    page.startThrottle();
    await tester.pump();
    expect(find.text('60'), findsOneWidget);
    // Vary the limit deterministically without relying on elapsed host time.
    page.duration = 40;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('40'), findsOneWidget);
    page.setThrottleVisible(false);
    page.duration = 20;
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('40'), findsOneWidget);
    expect(page.throttled, isTrue);
    page.setThrottleVisible(true);
    await tester.pump();
    expect(find.text('20'), findsOneWidget);
    page.resetThrottle();
    await tester.pump();
    expect(page.throttled, isFalse);
    expect(find.text('0'), findsOneWidget);
    expect(page.builds, 1);
  });
}
