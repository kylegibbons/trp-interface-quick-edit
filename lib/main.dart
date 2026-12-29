import 'package:flutter/material.dart';

import 'api/recorder_bridge_factory.dart';
import 'app/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final bridge = createRecorderBridge();
  runApp(TrpQuickEditApp(bridge: bridge));
}
