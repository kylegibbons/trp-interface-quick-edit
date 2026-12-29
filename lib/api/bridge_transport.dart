/// Low-level bridge used by the Dart wrapper. The browser implementation talks
/// to `window.trpBridge`; tests use a fake transport.
abstract class BridgeTransport {
  void addEventListener(void Function(String eventJson) listener);

  void connect();

  void disconnect();

  void setUnitName(String system, int unit, String name);

  void callsQuery(String id, Map<String, dynamic> query);

  void radioQuery(String id, Map<String, dynamic> query);

  Future<Map<String, dynamic>> session();

  String callUrl(Map<String, dynamic> entry, String format);

  void playAudio(String callId, String url);

  void pauseAudio();

  void seekAudio(double seconds, bool play);

  void stopAudio();

  void dispose();
}
