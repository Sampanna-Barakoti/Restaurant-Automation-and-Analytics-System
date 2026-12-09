import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';

/// Server push over `WS /ws?token=…`. Reconnects with backoff and a fresh token; after each
/// (re)connect it emits `{'type': 'connected'}` so listeners re-sync anything they missed over REST.
class LiveUpdates {
  LiveUpdates._(this._api, this._token);

  /// Staff: the token comes from storage, after a cheap call that refreshes it if expired.
  factory LiveUpdates.staff(ApiClient api) => LiveUpdates._(api, () async {
        await api.dio.get<dynamic>('/auth/me');
        return api.tokens.accessToken;
      });

  /// Customer: the anonymous visit token.
  factory LiveUpdates.customer(ApiClient api, Future<String?> Function() token) => LiveUpdates._(api, token);

  /// Tests: events from a plain stream, no socket.
  LiveUpdates.fromStream(Stream<Map<String, dynamic>> stream)
      : _api = null,
        _token = null {
    _sub = stream.listen(_events.add);
  }

  final ApiClient? _api;
  final Future<String?> Function()? _token;
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<dynamic>? _sub;
  WebSocketChannel? _channel;
  Timer? _retry;
  var _attempt = 0;
  var _closed = false;

  Stream<Map<String, dynamic>> get events => _events.stream;

  void start() {
    if (_api != null) unawaited(_connect());
  }

  Future<void> _connect() async {
    if (_closed) return;
    try {
      final token = await _token!();
      if (token == null || _closed) return;
      final url = Uri.parse(_api!.dio.options.baseUrl.replaceFirst(RegExp('^http'), 'ws'));
      final channel = WebSocketChannel.connect(url.replace(
        path: '${url.path}/ws',
        queryParameters: {'token': token},
      ));
      await channel.ready;
      if (_closed) {
        await channel.sink.close();
        return;
      }
      _channel = channel;
      _attempt = 0;
      _events.add(const {'type': 'connected'});
      _sub = channel.stream.listen(
        (msg) {
          if (msg is String) _events.add(_decode(msg));
        },
        onDone: _scheduleRetry,
        onError: (_) => _scheduleRetry(),
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleRetry();
    }
  }

  static Map<String, dynamic> _decode(String s) => (jsonDecode(s) as Map).cast<String, dynamic>();

  void _scheduleRetry() {
    if (_closed) return;
    _retry?.cancel();
    _attempt++;
    final seconds = [1, 2, 5, 10, 30][(_attempt - 1).clamp(0, 4)];
    _retry = Timer(Duration(seconds: seconds), _connect);
  }

  /// Reconnect now (e.g. the customer started a new visit, so the token changed).
  void restart() {
    if (_api == null || _closed) return;
    _retry?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    _channel = null;
    _attempt = 0;
    unawaited(_connect());
  }

  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    await _sub?.cancel();
    await _channel?.sink.close();
    await _events.close();
  }
}
