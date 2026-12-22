import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';
import 'realtime.dart';

/// The live connection, open while a student is signed in and the build has
/// a server configured. Null otherwise (tests, signed out).
final realtimeProvider = Provider<RealtimeClient?>((ref) {
  final userId = ref.watch(sessionProvider.select((s) => s.user?.id));
  if (userId == null) return null;
  final api = ref.read(apiProvider);
  if (api.baseUrl.isEmpty || api.anonKey.isEmpty) return null;
  final client = RealtimeClient(
    baseUrl: api.baseUrl,
    anonKey: api.anonKey,
    accessToken: () => ref.read(apiProvider).freshAccessToken(),
  );
  unawaited(client.start());
  // The app renews the login about hourly; hand the new token to the channel.
  ref.listen(sessionProvider.select((s) => s.token), (_, _) => unawaited(client.refreshToken()));
  ref.onDispose(() => unawaited(client.dispose()));
  return client;
});

/// What changed since the student last refreshed.
class LiveFeed {
  const LiveFeed({this.newIds = const {}, this.updatedIds = const {}, this.resync = false});

  final Set<int> newIds;
  final Set<int> updatedIds;

  /// The connection came back after a gap: something may have been missed.
  final bool resync;

  bool get hasNews => newIds.isNotEmpty || resync;

  /// "5 new opportunities", or "New updates available" after a gap.
  String get bannerText {
    if (newIds.isEmpty) return 'New updates available';
    return newIds.length == 1 ? '1 new opportunity' : '${newIds.length} new opportunities';
  }
}

class LiveFeedNotifier extends Notifier<LiveFeed> {
  StreamSubscription<OpportunityUpdate>? _sub;

  @override
  LiveFeed build() {
    final client = ref.watch(realtimeProvider);
    _sub?.cancel();
    _sub = client?.updates.listen(apply);
    ref.onDispose(() => _sub?.cancel());
    return const LiveFeed();
  }

  /// Fold one broadcast into the state. Ids are de-duplicated, so a repeated
  /// broadcast never double-counts.
  void apply(OpportunityUpdate update) {
    switch (update.kind) {
      case 'insert':
        state = LiveFeed(
          newIds: {...state.newIds, ...update.ids},
          updatedIds: state.updatedIds,
          resync: state.resync,
        );
      case 'update':
        state = LiveFeed(newIds: state.newIds, updatedIds: {...update.ids}, resync: state.resync);
      case 'resync':
        state = LiveFeed(newIds: state.newIds, updatedIds: state.updatedIds, resync: true);
    }
  }

  /// The student looked at the latest results.
  void consume() => state = const LiveFeed();
}

final liveFeedProvider = NotifierProvider<LiveFeedNotifier, LiveFeed>(LiveFeedNotifier.new);
