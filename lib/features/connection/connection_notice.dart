import 'package:flutter/material.dart';

import '../../app/app_controller.dart';

/// Persistent notice while the recorder connection is down.
class ConnectionNotice extends StatelessWidget {
  const ConnectionNotice({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.connected) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final reason = controller.lastClosedReason;
    final message = reason == null
        ? 'Waiting for the recorder connection. Editing is disabled.'
        : 'Connection lost ($reason). Reconnecting — editing is disabled.';
    return Container(
      key: const Key('connection-notice'),
      width: double.infinity,
      color: theme.colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        message,
        style: TextStyle(color: theme.colorScheme.onErrorContainer),
      ),
    );
  }
}
