import 'bridge_transport.dart';

BridgeTransport createBridgeTransport() {
  throw UnsupportedError(
    'The browser bridge is only available on the web platform.',
  );
}
