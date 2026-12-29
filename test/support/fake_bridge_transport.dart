import 'dart:async';
import 'dart:convert';

import 'package:trp_quick_edit/api/bridge_transport.dart';

class RecordedQuery {
  RecordedQuery(this.id, this.query);

  final String id;
  final Map<String, dynamic> query;
}

class FakeBridgeTransport implements BridgeTransport {
  void Function(String eventJson)? _listener;

  int connectCalls = 0;
  int disconnectCalls = 0;
  int disposeCalls = 0;
  final List<String> rawEvents = <String>[];
  final List<Map<String, dynamic>> setUnitNameCalls = <Map<String, dynamic>>[];
  final List<RecordedQuery> callsQueries = <RecordedQuery>[];
  final List<RecordedQuery> radioQueries = <RecordedQuery>[];
  final List<Map<String, dynamic>> callUrlCalls = <Map<String, dynamic>>[];
  final List<String> callUrlFormats = <String>[];
  final List<Map<String, dynamic>> audioCalls = <Map<String, dynamic>>[];

  Map<String, dynamic> sessionValue = <String, dynamic>{};
  Object? sessionError;
  String callUrlResult = '/calls/example.wav';

  @override
  void addEventListener(void Function(String eventJson) listener) {
    _listener = listener;
  }

  void emitRaw(String eventJson) {
    rawEvents.add(eventJson);
    _listener?.call(eventJson);
  }

  void emit(Map<String, dynamic> event) {
    emitRaw(jsonEncode(event));
  }

  void emitMessage(Map<String, dynamic> message) {
    emit(<String, dynamic>{'type': 'message', 'message': message});
  }

  @override
  void connect() {
    connectCalls += 1;
  }

  @override
  void disconnect() {
    disconnectCalls += 1;
  }

  @override
  void setUnitName(String system, int unit, String name) {
    setUnitNameCalls.add(<String, dynamic>{
      'system': system,
      'unit': unit,
      'name': name,
    });
  }

  @override
  void callsQuery(String id, Map<String, dynamic> query) {
    callsQueries.add(RecordedQuery(id, Map<String, dynamic>.from(query)));
  }

  @override
  void radioQuery(String id, Map<String, dynamic> query) {
    radioQueries.add(RecordedQuery(id, Map<String, dynamic>.from(query)));
  }

  @override
  Future<Map<String, dynamic>> session() async {
    final error = sessionError;
    if (error != null) {
      throw error;
    }
    return Map<String, dynamic>.from(sessionValue);
  }

  @override
  String callUrl(Map<String, dynamic> entry, String format) {
    callUrlCalls.add(Map<String, dynamic>.from(entry));
    callUrlFormats.add(format);
    return callUrlResult;
  }

  @override
  void playAudio(String callId, String url) {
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
  void seekAudio(double seconds, bool play) {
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
  }
}
