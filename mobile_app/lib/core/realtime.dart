import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// One change to the public catalogue, as broadcast by the database
/// (supabase/migrations/*_realtime.sql). `resync` is sent by this client after
/// a reconnect: changes may have been missed while offline.
class OpportunityUpdate {
  const OpportunityUpdate({required this.kind, this.ids = const [], this.categories = const []});

  factory OpportunityUpdate.fromBroadcast(Map<String, dynamic> payload) => OpportunityUpdate(
        kind: '${payload['kind'] ?? 'update'}',
        ids: [
          for (final id in (payload['ids'] as List? ?? const []))
            if (id is num) id.toInt(),
        ],
        categories: [
          for (final c in (payload['categories'] as List? ?? const [])) '$c',
        ],
      );

  final String kind; // insert | update | resync
  final List<int> ids;
  final List<String> categories;
}

/// The transport, so tests can replace the real WebSocket.
abstract class RealtimeSocket {
  Stream<dynamic> get messages;
  void send(String data);
  Future<void> close();
}

class _IoSocket implements RealtimeSocket {
  _IoSocket(this._ws);
  final WebSocket _ws;
  @override
  Stream<dynamic> get messages => _ws;
  @override
  void send(String data) => _ws.add(data);
  @override
  Future<void> close() => _ws.close();
}

Future<RealtimeSocket> _connectIo(Uri uri) async =>
    _IoSocket(await WebSocket.connect(uri.toString()).timeout(const Duration(seconds: 15)));

/// A minimal Supabase Realtime (Phoenix protocol) client for one private
/// broadcast topic. Joins with the student's access token, keeps the
/// connection alive, refreshes the token, and reconnects with backoff.
class RealtimeClient {
  RealtimeClient({
    required this.baseUrl,
    required this.anonKey,
    required this.accessToken,
    this.topic = 'opportunities',
    Future<RealtimeSocket> Function(Uri uri)? connect,
    this.heartbeat = const Duration(seconds: 25),
    this.maxBackoff = const Duration(seconds: 30),
    this.rejoinBase = const Duration(seconds: 2),
  }) : _connect = connect ?? _connectIo;

  final String baseUrl;
  final String anonKey;
  final Future<String?> Function() accessToken;
  final String topic;
  final Future<RealtimeSocket> Function(Uri uri) _connect;
  final Duration heartbeat;
  final Duration maxBackoff;

  /// First wait before joining again after a refused join (grows each time).
  final Duration rejoinBase;

  /// A public, empty channel. Supabase creates the daily partitions that
  /// database broadcasts are stored in only when a client joins a channel;
  /// a private join cannot do that (its permission check needs a partition),
  /// so after a "MissingPartition" refusal the client joins this one first.
  static const warmupTopic = 'realtime:studentsphere-keepalive';

  final _updates = StreamController<OpportunityUpdate>.broadcast();
  RealtimeSocket? _socket;
  StreamSubscription<dynamic>? _listening;
  Timer? _beat;
  Timer? _retry;
  Timer? _rejoin;
  int _refusals = 0;
  String _joinRef = '1';
  int _ref = 0;
  int _attempt = 0;
  bool _running = false;
  bool _joinedOnce = false;
  String? _lastToken;

  Stream<OpportunityUpdate> get updates => _updates.stream;
  bool get connected => _socket != null;

  Uri get socketUri {
    final base = Uri.parse(baseUrl);
    return base.replace(
      scheme: base.scheme == 'http' ? 'ws' : 'wss',
      path: '/realtime/v1/websocket',
      queryParameters: {'apikey': anonKey, 'vsn': '1.0.0'},
    );
  }

  String get _channel => 'realtime:$topic';

  Future<void> start() async {
    if (_running) return;
    _running = true;
    await _open();
  }

  Future<void> stop() async {
    _running = false;
    _retry?.cancel();
    await _drop();
  }

  Future<void> dispose() async {
    await stop();
    await _updates.close();
  }

  /// Send a fresh access token after the app renewed the login.
  Future<void> refreshToken() async {
    final token = await accessToken();
    if (token == null || token == _lastToken || _socket == null) return;
    _lastToken = token;
    _push(_channel, 'access_token', {'access_token': token});
  }

  Future<void> _open() async {
    if (!_running) return;
    final token = await accessToken();
    if (token == null || token.isEmpty) {
      _scheduleRetry();
      return;
    }
    try {
      final socket = await _connect(socketUri);
      if (!_running) {
        await socket.close();
        return;
      }
      _socket = socket;
      _lastToken = token;
      _listening = socket.messages.listen(
        _onMessage,
        onError: (_) => _lost(),
        onDone: _lost,
        cancelOnError: true,
      );
      _join(token);
      _beat?.cancel();
      _beat = Timer.periodic(heartbeat, (_) => _push('phoenix', 'heartbeat', const {}));
    } catch (_) {
      _scheduleRetry();
    }
  }

  void _onMessage(dynamic raw) {
    Map<String, dynamic> message;
    try {
      message = Map<String, dynamic>.from(jsonDecode('$raw') as Map);
    } catch (_) {
      return;
    }
    final event = message['event'];
    final payload = message['payload'];
    if (event == 'phx_reply' && message['topic'] == _channel && payload is Map) {
      if (payload['status'] != 'ok') {
        if (message['ref'] == _joinRef) _refused('${payload['response'] ?? ''}');
        return;
      }
      if (message['ref'] == _joinRef) {
        _attempt = 0;
        _refusals = 0;
        // After a reconnect, changes may have been missed: ask screens to
        // check once, instead of replaying anything.
        if (_joinedOnce) _updates.add(const OpportunityUpdate(kind: 'resync'));
        _joinedOnce = true;
      }
      return;
    }
    if (event == 'broadcast' && payload is Map && payload['event'] == 'opportunities_changed') {
      final body = payload['payload'];
      if (body is Map) {
        _updates.add(OpportunityUpdate.fromBroadcast(Map<String, dynamic>.from(body)));
      }
      return;
    }
    if ((event == 'phx_error' || event == 'phx_close') && message['topic'] == _channel) _lost();
  }

  void _join(String token) {
    _joinRef = '${_ref + 1}';
    _push(_channel, 'phx_join', {
      'config': {
        'broadcast': {'self': false, 'ack': false},
        'presence': {'key': ''},
        'private': true,
      },
      'access_token': token,
    });
  }

  /// The server refused the join. A missing message partition is fixed by
  /// joining a public channel first; anything else (an expired token) by a
  /// fresh token. Either way join again after a growing pause, and after
  /// five refusals start over with a new connection.
  void _refused(String reason) {
    _refusals++;
    if (_refusals > 5) {
      _lost();
      return;
    }
    if (reason.contains('MissingPartition')) {
      _push(warmupTopic, 'phx_join', {
        'config': {
          'broadcast': {'self': false, 'ack': false},
          'presence': {'key': ''},
          'private': false,
        },
      });
    }
    _rejoin?.cancel();
    _rejoin = Timer(rejoinBase * _refusals, () async {
      final token = await accessToken();
      if (!_running || _socket == null || token == null || token.isEmpty) return;
      _lastToken = token;
      _join(token);
    });
  }

  void _push(String topic, String event, Map<String, dynamic> payload) {
    final ref = '${++_ref}';
    _socket?.send(jsonEncode({
      'topic': topic,
      'event': event,
      'payload': payload,
      'ref': ref,
      if (topic == _channel) 'join_ref': _joinRef,
    }));
  }

  void _lost() {
    unawaited(_drop());
    _scheduleRetry();
  }

  Future<void> _drop() async {
    _beat?.cancel();
    _beat = null;
    _rejoin?.cancel();
    _rejoin = null;
    final listening = _listening;
    final socket = _socket;
    _listening = null;
    _socket = null;
    await listening?.cancel();
    try {
      await socket?.close();
    } catch (_) {}
  }

  void _scheduleRetry() {
    if (!_running || (_retry?.isActive ?? false)) return;
    final seconds = min(maxBackoff.inSeconds, pow(2, _attempt).toInt());
    _attempt = min(_attempt + 1, 10);
    _retry = Timer(Duration(seconds: seconds), _open);
  }
}
