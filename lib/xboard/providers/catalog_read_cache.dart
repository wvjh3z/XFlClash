import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/plan_item.dart';
import '../models/xb_result.dart';
import '../services/endpoint_race_controller.dart';
import 'auth_state_provider.dart';
import 'xboard_providers.dart';

/// A process-local cache of display data only. Replacing credentials, service
/// or endpoint discards the owner rather than reusing another panel's data.
final catalogReadCacheProvider = Provider<CatalogReadCache>((ref) {
  ref.watch(authStateProvider);
  ref.watch(apiEndpointProvider);
  ref.watch(xboardServiceProvider);
  final clock = Stopwatch()..start();
  return CatalogReadCache(() => clock.elapsed);
});

/// The SDK retains the previous base as a preference until a request or probe
/// succeeds. A withdrawn base is no longer an owner for any display caches.
void refreshPanelCandidates(ProviderContainer container, EndpointRaceController race) {
  final selected = container.read(apiEndpointProvider);
  if (selected.isNotEmpty && !race.isApiCandidate(selected)) {
    container.read(apiEndpointProvider.notifier).set('');
  }
  container.invalidate(shopPanelScopeProvider);
}

const _unavailablePanel = '[""]';

/// Only routes in the same configured API pool can share shop display prices.
/// A retired SDK base must not be reinterpreted as a standalone panel.
final shopPanelScopeProvider = Provider<String>((ref) {
  final endpoint = ref.watch(apiEndpointProvider);
  final race = ref.watch(injectedRaceControllerProvider);
  if (race == null) return jsonEncode([endpoint]);
  if (!race.isApiCandidate(endpoint)) return _unavailablePanel;
  return jsonEncode(race.apiCandidates.map((e) => e.url).toSet().toList()..sort());
});

/// During bootstrap the seeded local base may be used before its first probe.
/// Once withdrawn it cannot serve as a fallback while awaiting a new winner.
final guestCatalogPendingProvider = Provider<bool>((ref) {
  final scope = ref.watch(shopPanelScopeProvider);
  final race = ref.watch(injectedRaceControllerProvider);
  return race != null && race.currentApiEndpoint == null && scope == _unavailablePanel;
});

final shopReadCacheProvider = Provider<CatalogReadCache>((ref) {
  ref.watch(authStateProvider);
  ref.watch(xboardServiceProvider);
  ref.watch(shopPanelScopeProvider);
  final clock = Stopwatch()..start();
  return CatalogReadCache(() => clock.elapsed);
});

class CatalogReadCache {
  CatalogReadCache(this._now);
  final Duration Function() _now;
  final _entries = <Object, ({Duration until, Object value})>{};
  static const catalogTtl = Duration(hours: 24);
  static const shareLinkTtl = Duration(minutes: 5);

  bool fresh(Object key) {
    final entry = _entries[key];
    return entry != null && _now() < entry.until;
  }

  T? freshValue<T>(Object key) => fresh(key) ? _entries[key]!.value as T : null;

  T? lookup<T>(Ref ref, Object key) {
    if (!ref.isRefresh && fresh(key)) return _entries[key]!.value as T;
    _entries.remove(key);
    return null;
  }

  T remember<T extends Object>(Ref ref, Object key, T value, {Duration ttl = catalogTtl}) {
    if (!ref.mounted) return value;
    final now = _now();
    _entries.removeWhere((_, e) => now >= e.until);
    if (_entries.length >= 64) _entries.remove(_entries.keys.first);
    _entries[key] = (until: now + ttl, value: value);
    return value;
  }
}

typedef PlanNodesRead = Future<XbResult<List<PlanNodeItem>>> Function(int planId);

final planNodesReadProvider = Provider<PlanNodesRead>((ref) {
  final cache = ref.watch(catalogReadCacheProvider);
  final service = ref.watch(xboardServiceProvider);
  final revision = ref.watch(authStateProvider.notifier).sessionRevision;
  final pending = <int, Future<XbResult<List<PlanNodeItem>>>>{};

  return (planId) {
    final key = ('plan-nodes', revision, planId);
    final cached = cache.freshValue<XbSuccess<List<PlanNodeItem>>>(key);
    if (cached != null) return Future.value(cached);
    return pending.putIfAbsent(planId, () async {
      try {
        final result = await Future.sync(() => service.getPlanNodes(planId));
        if (result is XbSuccess<List<PlanNodeItem>>) {
          cache.remember(ref, key, result, ttl: const Duration(minutes: 10));
        }
        return result;
      } finally {
        final _ = pending.remove(planId);
      }
    });
  };
});
