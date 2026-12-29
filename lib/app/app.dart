import 'package:flutter/material.dart';

import '../api/recorder_bridge.dart';
import '../storage/preference_storage_factory.dart';
import 'app_controller.dart';
import 'app_shell.dart';

class TrpQuickEditApp extends StatefulWidget {
  const TrpQuickEditApp({super.key, required this.bridge});

  final RecorderBridge bridge;

  @override
  State<TrpQuickEditApp> createState() => _TrpQuickEditAppState();
}

class _TrpQuickEditAppState extends State<TrpQuickEditApp> {
  late final AppController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AppController(
      widget.bridge,
      storage: createPreferenceStorage(),
    )..start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(controller: _controller);
  }
}
