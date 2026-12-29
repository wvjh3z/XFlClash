import 'package:fl_clash/common/constant.dart' show maxDnsQueriesLength;
import 'package:fl_clash/common/fixed.dart';
import 'package:fl_clash/core/event.dart' show coreEventManager;
import 'package:fl_clash/enum/enum.dart' show CoreEventType;
import 'package:fl_clash/manager/core_manager.dart' show CoreManager;
import 'package:fl_clash/models/models.dart' show CoreEvent, DnsQuery;
import 'package:fl_clash/providers/action.dart' show SetupAction, setupActionProvider;
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_macos_dns_queries.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Setup extends SetupAction {
  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async => true;
}

DnsQuery _query(int id) => DnsQuery(
  id: id,
  domain: 'fixture.invalid',
  type: 'A',
  time: DateTime.utc(2026),
);

void main() {
  late ProviderContainer container;
  late DnsQueries notifier;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        dnsQueriesProvider.overrideWith(XbMacDnsQueries.new),
        setupActionProvider.overrideWith(_Setup.new),
      ],
    );
    addTearDown(container.dispose);
    notifier = container.read(dnsQueriesProvider.notifier);
  });

  testWidgets('Core events keep the full count and fullSetup clears both histories', (tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const CoreManager(child: SizedBox.shrink()),
    ));
    void send(int id) => coreEventManager.sendEvent(
      CoreEvent(type: CoreEventType.dns, data: _query(id).toJson()),
    );
    for (var id = 0; id <= maxDnsQueriesLength; id++) {
      send(id);
    }
    await tester.pump();
    expect(container.read(dnsQueryCountProvider), maxDnsQueriesLength + 1);
    final before = notifier.value.list;
    expect(before.first.id, 1);
    expect(before.last.id, maxDnsQueriesLength);
    container.read(initProvider.notifier).value = true;
    expect(await container.read(setupActionProvider.notifier).fullSetup(), isTrue);
    expect(container.read(dnsQueryCountProvider), 0);
    expect(notifier.value.length, 0);
    send(42);
    await tester.pump();
    expect(notifier.value.list.single.id, 42);
    expect(notifier.value.revision, 1);
    expect(container.read(dnsQueryCountProvider), 1);
    expect(before.first.id, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('full buffer preserves each revision, snapshot and reverse lookup', () {
    final events = List.generate(maxDnsQueriesLength * 3 + 17, _query);
    var notifications = 0;
    container.listen(dnsQueriesProvider, (_, next) {
      notifications++;
      expect(next.revision, notifications);
      expect(next[next.length - 1], same(events[notifications - 1]));
    });
    for (final event in events.take(maxDnsQueriesLength)) {
      notifier.addQuery(event);
    }
    final paused = notifier.value.list;
    expect(notifier.value.list, same(paused));
    for (final event in events.skip(maxDnsQueriesLength)) {
      notifier.addQuery(event);
    }
    final latest = notifier.value;
    expect(notifications, events.length);
    expect(latest.length, maxDnsQueriesLength);
    expect(paused, events.take(maxDnsQueriesLength));
    expect(() => paused.clear(), throwsUnsupportedError);
    expect(latest.list, events.skip(events.length - maxDnsQueriesLength));
    for (var i = 0; i < latest.length; i++) {
      expect(latest[latest.length - i - 1], same(events[events.length - i - 1]));
    }
    expect(() => latest[-1], throwsRangeError);
    expect(() => latest[latest.length], throwsRangeError);
  });

  test('setup resets discard old entries; paused head and copies stay independent', () {
    for (final cap in [1, 2, 7, 8, 31, 32, 60]) {
      notifier.value = FixedList<DnsQuery>(cap);
      expect(notifier.value.revision, 0);
      expect(notifier.value.list, isEmpty);
      final events = List.generate(4 * cap + 1, _query);
      for (final event in events.take(4 * cap)) {
        notifier.addQuery(event);
      }
      final paused = notifier.value.list;
      final copy = notifier.value.copyWith();
      notifier.addQuery(events.last);
      expect(copy.list, paused);
      expect(retainTrimmedHead(paused, notifier.value.list, cap * 2), events.skip(3 * cap));
      final before = notifier.value.list;
      notifier.value = notifier.value.replace({0: events.first});
      expect(notifier.value[0], same(events.first));
      expect(before.first, same(events[3 * cap + 1]));
      notifier.value = notifier.value.appendAll(events);
      expect(notifier.value.list, events.skip(events.length - cap));
      notifier.value.clear();
      expect(notifier.value.length, 0);
    }
  });

  test('preserves externally supplied history; invalidation starts fresh', () {
    final seed = FixedList<DnsQuery>(2, list: [_query(10), _query(11)]);
    notifier.value = seed;
    expect(notifier.value, same(seed));
    notifier.addQuery(_query(12));
    expect(notifier.value.list.map((q) => q.id), [11, 12]);
    container.invalidate(dnsQueriesProvider);
    final fresh = container.read(dnsQueriesProvider);
    expect(fresh.maxLength, maxDnsQueriesLength);
    expect(fresh.revision, 0);
    expect(fresh.list, isEmpty);
  });
}
