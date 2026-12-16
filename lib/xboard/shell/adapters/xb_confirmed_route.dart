import 'package:fl_clash/enum/enum.dart' show GroupType, Mode;
import 'package:fl_clash/models/models.dart' show Group, GroupsExt;
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Follow the home route's entry group, but only trust the Core's `now`
/// readback. The optimistic selectedMap (and the first member fallback) are
/// useful for UI, not evidence that the egress changed successfully.
String? xbConfirmedRouteLeaf(List<Group> groups, Mode mode) =>
    xbConfirmedRouteHop(groups, mode)?.node;

/// Without a visibility filter only an actual leaf counts. The list can
/// instead show a visible parent of hidden or non-selectable children.
({String group, String node})? xbConfirmedRouteHop(
  List<Group> groups,
  Mode mode, {
  bool firstHopOnly = false,
  bool Function(Group group, String member)? visible,
}) {
  if (mode == Mode.direct) return null;
  var group = mode == Mode.global
      ? groups.getGroup('GLOBAL')
      : groups.where((g) => g.name != 'GLOBAL' && g.hidden != true).firstOrNull;
  final seen = <String>{};
  ({String group, String node})? lastVisible;
  while (group != null && seen.add(group.name)) {
    if (group.type == GroupType.LoadBalance || group.type == GroupType.Relay) {
      return visible == null ? null : lastVisible;
    }
    final next = group.now;
    if (next == null || next.trim().isEmpty || !group.all.any((p) => p.name == next)) {
      return null;
    }
    if (visible == null || visible(group, next)) {
      lastVisible = (group: group.name, node: next);
    }
    if (firstHopOnly) return lastVisible;
    group = groups.getGroup(next);
    if (group == null) return lastVisible;
  }
  return null;
}

typedef XbConfirmedRoute = ({int? profile, Mode mode, String leaf});

final xbConfirmedRouteProvider = Provider<XbConfirmedRoute?>((ref) {
  if (!ref.watch(isStartProvider) || ref.watch(suspendProvider)) return null;
  final mode = ref.watch(patchClashConfigProvider.select((p) => p.mode));
  final leaf = xbConfirmedRouteLeaf(ref.watch(groupsProvider), mode);
  if (leaf == null) return null;
  return (profile: ref.watch(currentProfileIdProvider), mode: mode, leaf: leaf);
});

ProviderSubscription<XbConfirmedRoute?> listenConfirmedNodeChanges(
  ProviderContainer container, {
  required void Function() onChange,
  required void Function() onReset,
}) => container.listen(xbConfirmedRouteProvider, (previous, next) {
  if (previous == null ||
      next == null ||
      previous.profile != next.profile ||
      previous.mode != next.mode) {
    onReset();
  } else if (previous.leaf != next.leaf) {
    onChange();
  }
}, fireImmediately: true);
