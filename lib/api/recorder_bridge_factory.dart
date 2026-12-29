import 'bridge_factory_stub.dart'
    if (dart.library.js_interop) 'bridge_factory_web.dart'
    as implementation;
import 'bridge_transport.dart';
import 'recorder_bridge.dart';

/// Creates the browser-backed recorder bridge.
RecorderBridge createRecorderBridge() {
  final BridgeTransport transport = implementation.createBridgeTransport();
  return RecorderBridgeClient(transport);
}
