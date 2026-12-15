import 'dart:async';
import 'dart:convert';
import 'package:fl_clash/xboard/models/plan_item.dart';
import 'package:fl_clash/xboard/providers/catalog_read_cache.dart';
import 'package:fl_clash/xboard/providers/display_snapshot.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _RejectOneEviction extends InMemorySharedPreferencesStore {
  _RejectOneEviction() : super.empty();
  bool reject = true;
  final removals = <String>[];

  @override
  Future<bool> remove(String key) async {
    removals.add(key);
    if (!reject) return super.remove(key);
    reject = false;
    return false;
  }
}

void main() {
  testWidgets('a failed eviction does not free a phantom disk slot', (t) async {
    SharedPreferences.resetStatic();
    final store = _RejectOneEviction();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferences.setMockInitialValues({}));
    final prefs = await SharedPreferences.getInstance();
    for (var i = 0; i < 32; i++) {
      await prefs.setString('xb_display_v1_old$i', '[]');
    }
    final cache = CatalogReadCache(() => Duration.zero);
    final c = ProviderContainer(overrides: [
      displaySnapshotKeyProvider.overrideWithValue('xb_display_v1_owner'),
    ]);
    addTearDown(c.dispose);
    final read = FutureProvider.family<List<PlanItem>, int>((ref, id) =>
        readDisplaySnapshot(ref, cache, id, 'article_$id', planSnapshots,
            () async => [PlanItem(id: id, name: 'fixture', transferEnableGb: 1, prices: [])]));
    expect((await c.read(read(1).future)).single.id, 1);
    final reload = prefs.reload();
    expect((await c.read(read(2).future)).single.id, 2);
    await reload;
    expect(store.removals, [store.removals.first, store.removals.first]);
    await prefs.reload();
    expect(prefs.getKeys(), hasLength(32));
    expect(prefs.getKeys().singleWhere((k) => k.startsWith('xb_display_v1_owner_')),
        endsWith('article_2'));
  });

  testWidgets('concurrent snapshot commits share the 32-entry limit', (t) async {
    SharedPreferences.setMockInitialValues({
      for (var i = 0; i < 32; i++) 'xb_display_v1_old$i': '[]',
      'unrelated': 'keep',
    });
    final prefs = await SharedPreferences.getInstance();
    final cache = CatalogReadCache(() => Duration.zero);
    final c = ProviderContainer(overrides: [
      displaySnapshotKeyProvider.overrideWithValue('xb_display_v1_owner'),
    ]);
    addTearDown(c.dispose);
    final read = FutureProvider.family<List<PlanItem>, int>((ref, id) =>
        readDisplaySnapshot(ref, cache, id, 'article_$id', planSnapshots,
            () async => [PlanItem(id: id, name: 'fixture', transferEnableGb: 1, prices: [])]));
    await Future.wait([for (var i = 0; i < 4; i++) c.read(read(i).future)]);
    await prefs.reload();
    final keys = prefs.getKeys().where((k) => k.startsWith('xb_display_v1_'));
    expect(keys, hasLength(32));
    expect(keys.where((k) => k.startsWith('xb_display_v1_owner_')), hasLength(4));
    expect(prefs.getString('unrelated'), 'keep');
  });

  testWidgets('cold start reads fresh disk data; stale data precedes refresh and is scoped', (t) async {
    SharedPreferences.setMockInitialValues({});
    var calls = 0;
    final response = Completer<List<PlanItem>>();
    List<PlanItem> plans(int id) => [PlanItem(id: id, name: '套餐$id', transferEnableGb: 12, prices: [])];
    final fetched = FutureProvider<List<PlanItem>>((ref) => readDisplaySnapshot(
      ref, ref.watch(shopReadCacheProvider), 'shop', 'plans', planSnapshots, () async {
        calls++;
        return calls == 2 ? response.future : plans(calls);
      },
    ));
    ProviderContainer open(String owner) => ProviderContainer(overrides: [
      displaySnapshotKeyProvider.overrideWithValue(owner),
      shopReadCacheProvider.overrideWithValue(CatalogReadCache(() => Duration.zero)),
    ]);
    var c = open('first');
    expect((await c.read(fetched.future)).single.id, 1);
    c.dispose();
    c = open('first');
    expect((await c.read(fetched.future)).single.id, 1);
    expect(calls, 1);
    c.dispose();
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getKeys().single;
    final stored = jsonDecode(prefs.getString(key)!) as List;
    stored[0] = DateTime.now().subtract(const Duration(hours: 25)).millisecondsSinceEpoch;
    await prefs.setString(key, jsonEncode(stored));
    c = open('first');
    c.listen(fetched, (_, _) {});
    expect((await c.read(fetched.future)).single.id, 1);
    await t.pump();
    final refresh = c.read(fetched.future);
    response.complete(plans(2));
    expect((await refresh).single.id, 2);
    c.dispose();
    c = open('second');
    expect((await c.read(fetched.future)).single.id, 3);
    c.dispose();
  });
}
