import 'package:meow_client/models/subscription.dart';

/// Tracks only snapshots produced by the latency-only snapshot construction below.
/// Weak keys avoid retaining old subscriptions or their outbound lists.
final _pingSnapshotStructures = Expando<Object>();

bool subscriptionPingSnapshotsHaveSameStructure(
  Subscription? previous,
  Subscription? current,
) {
  if (previous == null || current == null) return false;
  if (identical(previous, current)) return true;
  final structure = _pingSnapshotStructures[previous];
  return structure != null &&
      identical(structure, _pingSnapshotStructures[current]);
}

/// Refresh a previously prepared exclusion projection of [previous].
/// Both exclusion projections preserve the input's outbound order and can
/// append hidden embedded leaves. Only the original rows can acquire pings.
Subscription refreshSubscriptionProjectionPings(
  Subscription projection,
  Subscription previous,
  Subscription current,
) {
  if (!subscriptionPingSnapshotsHaveSameStructure(previous, current)) {
    throw ArgumentError('Expected latency-only subscription snapshots');
  }
  if (identical(projection, previous)) return current;
  List<Outbound>? updated;
  for (var i = 0; i < previous.outbounds.length; i++) {
    final old = previous.outbounds[i];
    final next = current.outbounds[i];
    if (identical(old, next) || old.info.latestPing == next.info.latestPing) {
      continue;
    }
    final projected = projection.outbounds[i];
    updated ??= List<Outbound>.of(projection.outbounds);
    updated[i] = identical(projected, old)
        ? next
        : projected.copyWith(info: next.info);
  }
  return updated == null ? projection : projection.copyWith(outbounds: updated);
}

// The validator must verify the endpoint and any generation before accepting a
// positive measurement. Unchanged and invalid pings bypass validation.
Subscription? updateSubscriptionPingSnapshot(
  Subscription subscription,
  Map<String, int> pings,
  bool Function(Outbound) acceptsPing,
) {
  List<Outbound>? updated;
  for (var i = 0; i < subscription.outbounds.length; i++) {
    final outbound = subscription.outbounds[i];
    final ping = pings[outbound.tag];
    if (ping == null ||
        ping <= 0 ||
        outbound.info.latestPing == ping ||
        !acceptsPing(outbound)) {
      continue;
    }
    updated ??= List<Outbound>.of(subscription.outbounds);
    updated[i] = outbound.copyWith(
      info: outbound.info.copyWith(latestPing: ping),
    );
  }
  if (updated == null) return null;
  final next = subscription.copyWith(outbounds: updated);
  final structure = _pingSnapshotStructures[subscription] ??= Object();
  _pingSnapshotStructures[next] = structure;
  return next;
}
