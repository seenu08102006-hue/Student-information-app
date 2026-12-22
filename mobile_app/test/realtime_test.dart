import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/live_feed.dart';
import 'package:studentpulse/core/realtime.dart';

class _FakeSocket implements RealtimeSocket {
  final incoming = StreamController<dynamic>();
  final sent = <Map<String, dynamic>>[];
  bool closed = false;
  @override
  Stream<dynamic> get messages => incoming.stream;
  @override
  void send(String data) => sent.add(jsonDecode(data) as Map<String, dynamic>);
  @override
  Future<void> close() async => closed = true;

  void reply(String topic, String status) => incoming.add(jsonEncode({
        'topic': topic, 'event': 'phx_reply', 'payload': {'status': status, 'response': {}}, 'ref': '1',
      }));
  void broadcast(Map<String, dynamic> body) => incoming.add(jsonEncode({
        'topic': 'realtime:opportunities', 'event': 'broadcast',
        'payload': {'type': 'broadcast', 'event': 'opportunities_changed', 'payload': body}, 'ref': null,
      }));
}

void main() {
  test('joins the private topic with the access token and keeps the line alive', () async {
    final sockets = <_FakeSocket>[];
    Uri? used;
    final client = RealtimeClient(
      baseUrl: 'https://abc.supabase.co',
      anonKey: 'sb_publishable_x',
      accessToken: () async => 'jwt-1',
      heartbeat: const Duration(milliseconds: 20),
      connect: (uri) async {
        used = uri;
        final s = _FakeSocket();
        sockets.add(s);
        return s;
      },
    );
    await client.start();
    expect(used.toString(), 'wss://abc.supabase.co/realtime/v1/websocket?apikey=sb_publishable_x&vsn=1.0.0');
    final join = sockets.single.sent.first;
    expect(join['topic'], 'realtime:opportunities');
    expect(join['event'], 'phx_join');
    expect(join['payload']['access_token'], 'jwt-1');
    expect(join['payload']['config']['private'], isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(sockets.single.sent.where((m) => m['event'] == 'heartbeat'), isNotEmpty);
    await client.dispose();
    expect(sockets.single.closed, isTrue);
  });

  test('broadcasts become updates; junk is ignored; a reconnect asks for a resync', () async {
    final sockets = <_FakeSocket>[];
    final client = RealtimeClient(
      baseUrl: 'https://abc.supabase.co',
      anonKey: 'k',
      accessToken: () async => 'jwt',
      maxBackoff: const Duration(seconds: 1),
      connect: (uri) async {
        final s = _FakeSocket();
        sockets.add(s);
        return s;
      },
    );
    final updates = <OpportunityUpdate>[];
    client.updates.listen(updates.add);
    await client.start();
    sockets.last.reply('realtime:opportunities', 'ok');
    sockets.last.incoming.add('not json');
    sockets.last.broadcast({'kind': 'insert', 'ids': [7, 8], 'categories': ['internship'], 'at': 'x'});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(updates.single.kind, 'insert');
    expect(updates.single.ids, [7, 8]);
    // The connection drops; the client reconnects and, once joined, asks
    // screens to check for anything missed.
    await sockets.last.incoming.close();
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    expect(sockets.length, 2);
    sockets.last.reply('realtime:opportunities', 'ok');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(updates.last.kind, 'resync');
    await client.dispose();
  });

  test('a renewed login is sent to the open channel', () async {
    var token = 'old';
    final socket = _FakeSocket();
    final client = RealtimeClient(
      baseUrl: 'https://abc.supabase.co', anonKey: 'k',
      accessToken: () async => token,
      connect: (_) async => socket,
    );
    await client.start();
    token = 'new';
    await client.refreshToken();
    expect(socket.sent.last['event'], 'access_token');
    expect(socket.sent.last['payload']['access_token'], 'new');
    await client.dispose();
  });

  test('the banner counts each new item once and clears when consumed', () {
    final container = ProviderContainer(overrides: [realtimeProvider.overrideWithValue(null)]);
    addTearDown(container.dispose);
    final feed = container.read(liveFeedProvider.notifier);
    feed.apply(const OpportunityUpdate(kind: 'insert', ids: [1, 2]));
    feed.apply(const OpportunityUpdate(kind: 'insert', ids: [2, 3]));
    expect(container.read(liveFeedProvider).bannerText, '3 new opportunities');
    feed.apply(const OpportunityUpdate(kind: 'update', ids: [9]));
    expect(container.read(liveFeedProvider).updatedIds, {9});
    feed.consume();
    expect(container.read(liveFeedProvider).hasNews, isFalse);
    feed.apply(const OpportunityUpdate(kind: 'resync'));
    expect(container.read(liveFeedProvider).bannerText, 'New updates available');
  });
}
