import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'bridge_transport.dart';

@JS('trpBridge')
external _TrunkBridge get _bridge;

extension type _TrunkBridge._(JSObject _) implements JSObject {
  external void connect();
  external void disconnect();
  external void setUnitName(JSString system, JSNumber unit, JSString name);
  external void callsQuery(JSString id, JSString queryJson);
  external void radioQuery(JSString id, JSString queryJson);
  external JSPromise<JSString> session();
  external JSString callUrl(JSString entryJson, JSString format);
  external void playAudio(JSString callId, JSString url);
  external void pauseAudio();
  external void seekAudio(JSNumber seconds, JSBoolean play);
  external void stopAudio();
  external JSFunction addEventListener(JSFunction listener);
  external void dispose();
}

/// Browser implementation backed by `window.trpBridge`.
class WebBridgeTransport implements BridgeTransport {
  @override
  void addEventListener(void Function(String eventJson) listener) {
    void callback(JSAny? eventJson) {
      if (eventJson == null) {
        return;
      }
      listener((eventJson as JSString).toDart);
    }

    _bridge.addEventListener(callback.toJS);
  }

  @override
  void connect() {
    _bridge.connect();
  }

  @override
  void disconnect() {
    _bridge.disconnect();
  }

  @override
  void setUnitName(String system, int unit, String name) {
    _bridge.setUnitName(system.toJS, unit.toJS, name.toJS);
  }

  @override
  void callsQuery(String id, Map<String, dynamic> query) {
    _bridge.callsQuery(id.toJS, jsonEncode(query).toJS);
  }

  @override
  void radioQuery(String id, Map<String, dynamic> query) {
    _bridge.radioQuery(id.toJS, jsonEncode(query).toJS);
  }

  @override
  Future<Map<String, dynamic>> session() async {
    final result = await _bridge.session().toDart;
    final decoded = jsonDecode(result.toDart);
    if (decoded is! Map) {
      throw const FormatException('session answer was not a JSON object');
    }
    final envelope = decoded.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    if (envelope['ok'] != true) {
      throw StateError(
        envelope['error']?.toString() ?? 'session request failed',
      );
    }
    final session = envelope['session'];
    if (session is Map) {
      return session.map((key, value) => MapEntry(key.toString(), value));
    }
    return <String, dynamic>{};
  }

  @override
  String callUrl(Map<String, dynamic> entry, String format) {
    return _bridge.callUrl(jsonEncode(entry).toJS, format.toJS).toDart;
  }

  @override
  void playAudio(String callId, String url) {
    _bridge.playAudio(callId.toJS, url.toJS);
  }

  @override
  void pauseAudio() {
    _bridge.pauseAudio();
  }

  @override
  void seekAudio(double seconds, bool play) {
    _bridge.seekAudio(seconds.toJS, play.toJS);
  }

  @override
  void stopAudio() {
    _bridge.stopAudio();
  }

  @override
  void dispose() {
    _bridge.dispose();
  }
}
