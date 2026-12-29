import 'dart:async';
import 'dart:convert';

import 'bridge_events.dart';
import 'bridge_transport.dart';
import 'models.dart';

/// The recorder API exposed to the app. Widget tests can replace this with a
/// fake recorder.
abstract class RecorderBridge {
  Stream<RecorderEvent> get events;

  RecorderConnectionSnapshot get connection;

  /// Latest `hello` received, if any.
  RecorderHello? get hello;

  void connect();

  void disconnect();

  /// Fire-and-observe: success is `unitNameEdited`; errors arrive as an
  /// `error` message.
  void setUnitName({
    required String system,
    required int unit,
    required String name,
  });

  /// Assigns a local query id and completes when its `callsResult` arrives.
  Future<CallsQueryResult> callsQuery(CallsQuery query);

  /// Sends a `radioQuery` and completes with the raw `radioResult` message.
  Future<Map<String, dynamic>> radioQuery(Map<String, dynamic> query);

  Future<SessionInfo> session();

  /// Formats a recorded call URL through `TrunkClient.callUrl`.
  String callUrl(Map<String, dynamic> entry, {String format = 'wav'});

  void playAudio({required String callId, required String url});

  void pauseAudio();

  void seekAudio(double seconds, {bool play = true});

  void stopAudio();

  void dispose();
}

class RecorderBridgeException implements Exception {
  const RecorderBridgeException(this.message);

  final String message;

  @override
  String toString() => 'RecorderBridgeException: $message';
}

/// Dart-side wrapper around a [BridgeTransport].
///
/// It assigns query ids, correlates `callsResult` messages, keeps the latest
/// connection/`hello` snapshot, and turns bridge callbacks into a stream of
/// typed events.
class RecorderBridgeClient implements RecorderBridge {
  RecorderBridgeClient(this._transport) {
    _transport.addEventListener(_onTransportEvent);
  }

  final BridgeTransport _transport;

  final StreamController<RecorderEvent> _eventsController =
      StreamController<RecorderEvent>.broadcast();

  final Map<String, Completer<CallsQueryResult>> _pendingQueries =
      <String, Completer<CallsQueryResult>>{};
  final Map<String, Completer<Map<String, dynamic>>> _pendingRadioQueries =
      <String, Completer<Map<String, dynamic>>>{};

  RecorderConnectionSnapshot _connection = const RecorderConnectionSnapshot();
  RecorderHello? _hello;
  int _nextQueryId = 1;
  bool _disposed = false;

  @override
  Stream<RecorderEvent> get events => _eventsController.stream;

  @override
  RecorderConnectionSnapshot get connection => _connection;

  @override
  RecorderHello? get hello => _hello;

  @override
  void connect() {
    _transport.connect();
  }

  @override
  void disconnect() {
    _transport.disconnect();
    if (_connection.connected) {
      _emitConnection(false, access: null, user: null);
    }
    _failPendingQueries('Disconnected');
  }

  @override
  void setUnitName({
    required String system,
    required int unit,
    required String name,
  }) {
    _transport.setUnitName(system, unit, name);
  }

  @override
  Future<CallsQueryResult> callsQuery(CallsQuery query) {
    final id = '${_nextQueryId++}';
    final completer = Completer<CallsQueryResult>();
    _pendingQueries[id] = completer;
    try {
      _transport.callsQuery(id, query.toJson());
    } on Object catch (error, stackTrace) {
      _pendingQueries.remove(id);
      completer.completeError(error, stackTrace);
    }
    return completer.future;
  }

  @override
  Future<Map<String, dynamic>> radioQuery(Map<String, dynamic> query) {
    final id = '${_nextQueryId++}';
    final completer = Completer<Map<String, dynamic>>();
    _pendingRadioQueries[id] = completer;
    try {
      _transport.radioQuery(id, query);
    } on Object catch (error, stackTrace) {
      _pendingRadioQueries.remove(id);
      completer.completeError(error, stackTrace);
    }
    return completer.future;
  }

  @override
  Future<SessionInfo> session() async {
    final json = await _transport.session();
    return SessionInfo.fromJson(json);
  }

  @override
  String callUrl(Map<String, dynamic> entry, {String format = 'wav'}) {
    return _transport.callUrl(entry, format);
  }

  @override
  void playAudio({required String callId, required String url}) {
    _transport.playAudio(callId, url);
  }

  @override
  void pauseAudio() {
    _transport.pauseAudio();
  }

  @override
  void seekAudio(double seconds, {bool play = true}) {
    _transport.seekAudio(seconds, play);
  }

  @override
  void stopAudio() {
    _transport.stopAudio();
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _failPendingQueries('Recorder bridge disposed');
    _transport.dispose();
    _eventsController.close();
  }

  void _onTransportEvent(String eventJson) {
    if (_disposed) {
      return;
    }
    final event = parseBridgeEvent(eventJson);
    if (event == null) {
      return;
    }
    switch (event) {
      case RecorderConnectionChanged():
        final access = event.connected ? event.access ?? _hello?.access : null;
        final user = event.connected ? event.user ?? _hello?.user : null;
        _emitConnection(event.connected, access: access, user: user);
        if (!event.connected) {
          _failPendingQueries('Connection closed');
        }
      case RecorderMessageReceived():
        if (event.type == 'hello') {
          _hello = RecorderHello.fromMessage(event.message);
          if (_connection.connected) {
            _connection = RecorderConnectionSnapshot(
              connected: true,
              access: _hello!.access,
              user: _hello!.user,
            );
          }
        }
        if (event.type == 'callsResult') {
          _completeQuery(event.message);
        }
        if (event.type == 'radioResult') {
          _completeRadioQuery(event.message);
        }
        _eventsController.add(event);
      case RecorderClosed():
        _failPendingQueries('Connection closed');
        _eventsController.add(event);
      case RecorderAudioChanged():
        _eventsController.add(event);
    }
  }

  void _emitConnection(bool connected, {String? access, String? user}) {
    _connection = RecorderConnectionSnapshot(
      connected: connected,
      access: access,
      user: user,
    );
    _eventsController.add(
      RecorderConnectionChanged(
        connected: connected,
        access: access,
        user: user,
      ),
    );
  }

  void _completeQuery(Map<String, dynamic> message) {
    final id = asString(message['id']) ?? message['id']?.toString();
    if (id == null) {
      return;
    }
    final pending = _pendingQueries.remove(id);
    if (pending == null || pending.isCompleted) {
      return;
    }
    try {
      pending.complete(CallsQueryResult.fromMessage(message));
    } on Object catch (error, stackTrace) {
      pending.completeError(error, stackTrace);
    }
  }

  void _completeRadioQuery(Map<String, dynamic> message) {
    final id = asString(message['id']) ?? message['id']?.toString();
    if (id == null) {
      return;
    }
    final pending = _pendingRadioQueries.remove(id);
    if (pending == null || pending.isCompleted) {
      return;
    }
    pending.complete(message);
  }

  void _failPendingQueries(String reason) {
    if (_pendingQueries.isEmpty && _pendingRadioQueries.isEmpty) {
      return;
    }
    final pending = _pendingQueries.values.toList(growable: false);
    _pendingQueries.clear();
    final pendingRadio = _pendingRadioQueries.values.toList(growable: false);
    _pendingRadioQueries.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(RecorderBridgeException(reason));
      }
    }
    for (final completer in pendingRadio) {
      if (!completer.isCompleted) {
        completer.completeError(RecorderBridgeException(reason));
      }
    }
  }
}

/// Encodes a map for the JSON-string transport boundary.
String encodeBridgeJson(Object? value) => jsonEncode(value);
