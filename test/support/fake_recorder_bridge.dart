import 'dart:async';

import 'package:trp_quick_edit/api/bridge_events.dart';
import 'package:trp_quick_edit/api/models.dart';
import 'package:trp_quick_edit/api/recorder_bridge.dart';

class FakeRecorderBridge implements RecorderBridge {
  final StreamController<RecorderEvent> _events =
      StreamController<RecorderEvent>.broadcast();

  RecorderConnectionSnapshot _connection = const RecorderConnectionSnapshot();
  RecorderHello? _hello;

  int connectCalls = 0;
  int disconnectCalls = 0;
  int disposeCalls = 0;
  final List<Map<String, dynamic>> setUnitNameCalls = <Map<String, dynamic>>[];
  final List<CallsQuery> callsQueries = <CallsQuery>[];
  Future<CallsQueryResult> Function(CallsQuery query)? callsQueryHandler;
  final List<Map<String, dynamic>> radioQueries = <Map<String, dynamic>>[];
  Map<String, dynamic> Function(Map<String, dynamic> query)? radioQueryHandler;
  final List<Map<String, dynamic>> callUrlCalls = <Map<String, dynamic>>[];
  final List<String> callUrlFormats = <String>[];
  final List<Map<String, dynamic>> audioCalls = <Map<String, dynamic>>[];
  SessionInfo sessionResult = const SessionInfo();
  String callUrlResult = '/calls/example.wav';

  void emit(RecorderEvent event) {
    _events.add(event);
  }

  void emitMessage(Map<String, dynamic> message) {
    emit(RecorderMessageReceived(message, type: message['type'] as String?));
  }

  void setConnection({required bool connected, String? access, String? user}) {
    _connection = RecorderConnectionSnapshot(
      connected: connected,
      access: access,
      user: user,
    );
    emit(
      RecorderConnectionChanged(
        connected: connected,
        access: access,
        user: user,
      ),
    );
  }

  void setHello(RecorderHello hello) {
    _hello = hello;
  }

  @override
  Stream<RecorderEvent> get events => _events.stream;

  @override
  RecorderConnectionSnapshot get connection => _connection;

  @override
  RecorderHello? get hello => _hello;

  @override
  void connect() {
    connectCalls += 1;
  }

  @override
  void disconnect() {
    disconnectCalls += 1;
  }

  @override
  void setUnitName({
    required String system,
    required int unit,
    required String name,
  }) {
    setUnitNameCalls.add(<String, dynamic>{
      'system': system,
      'unit': unit,
      'name': name,
    });
  }

  @override
  Future<CallsQueryResult> callsQuery(CallsQuery query) async {
    callsQueries.add(query);
    final handler = callsQueryHandler;
    if (handler != null) {
      return handler(query);
    }
    return const CallsQueryResult();
  }

  @override
  Future<Map<String, dynamic>> radioQuery(Map<String, dynamic> query) async {
    radioQueries.add(Map<String, dynamic>.from(query));
    final handler = radioQueryHandler;
    if (handler != null) {
      return handler(Map<String, dynamic>.from(query));
    }
    final what = query['what'];
    if (what == 'summary') {
      return <String, dynamic>{
        'type': 'radioResult',
        'what': 'summary',
        'caps': <String, dynamic>{},
        'systems': <String, dynamic>{},
      };
    }
    if (what == 'units') {
      return <String, dynamic>{
        'type': 'radioResult',
        'what': 'units',
        'system': query['system'],
        'rows': <Map<String, dynamic>>[],
        'total': 0,
      };
    }
    return <String, dynamic>{
      'type': 'radioResult',
      'what': what,
      'system': query['system'],
      'row': null,
    };
  }

  @override
  Future<SessionInfo> session() async => sessionResult;

  @override
  String callUrl(Map<String, dynamic> entry, {String format = 'wav'}) {
    callUrlCalls.add(Map<String, dynamic>.from(entry));
    callUrlFormats.add(format);
    return callUrlResult;
  }

  @override
  void playAudio({required String callId, required String url}) {
    audioCalls.add(<String, dynamic>{
      'command': 'play',
      'callId': callId,
      'url': url,
    });
  }

  @override
  void pauseAudio() {
    audioCalls.add(<String, dynamic>{'command': 'pause'});
  }

  @override
  void seekAudio(double seconds, {bool play = true}) {
    audioCalls.add(<String, dynamic>{
      'command': 'seek',
      'seconds': seconds,
      'play': play,
    });
  }

  @override
  void stopAudio() {
    audioCalls.add(<String, dynamic>{'command': 'stop'});
  }

  @override
  void dispose() {
    disposeCalls += 1;
    _events.close();
  }
}
