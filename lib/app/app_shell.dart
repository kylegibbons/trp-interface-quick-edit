import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../features/all_units/all_units_view.dart';
import '../features/connection/access_notice.dart';
import '../features/connection/connection_notice.dart';
import '../features/live_recent/live_recent_view.dart';
import '../features/shared/external_navigation.dart';
import 'app_controller.dart';
import 'app_theme.dart';
import 'app_version.dart';

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TRP Quick Edit',
      theme: buildAppTheme(),
      home: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          return DefaultTabController(
            length: 2,
            initialIndex: 0,
            child: _AppKeyboardHandler(
              controller: controller,
              child: Scaffold(
                appBar: AppBar(
                  title: const FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('TRP Quick Edit'),
                        SizedBox(width: 8),
                        Text(
                          'v$appVersion',
                          key: Key('app-version'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Color(0xCCFFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    IconButton(
                      key: const Key('github-issues-link'),
                      tooltip: 'GitHub issues',
                      onPressed: () => openExternalUrl(
                        'https://github.com/kylegibbons/trp-interface-quick-edit/issues',
                      ),
                      icon: const Icon(Icons.bug_report_outlined),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _ConnectionStatusIcon(controller: controller),
                    ),
                  ],
                ),
                body: Column(
                  children: [
                    if (controller.lastError != null)
                      _LastErrorBanner(message: controller.lastError!),
                    ConnectionNotice(controller: controller),
                    AccessNotice(controller: controller),
                    const TabBar(
                      tabs: [
                        Tab(text: 'Recent calls'),
                        Tab(text: 'All Units'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          LiveRecentView(controller: controller),
                          AllUnitsView(controller: controller),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AppKeyboardHandler extends StatefulWidget {
  const _AppKeyboardHandler({required this.controller, required this.child});

  final AppController controller;
  final Widget child;

  @override
  State<_AppKeyboardHandler> createState() => _AppKeyboardHandlerState();
}

class _AppKeyboardHandlerState extends State<_AppKeyboardHandler> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.space) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return false;
    }
    if (_isTextInputFocused()) {
      return false;
    }
    final playback = widget.controller.playback;
    if (!playback.isPlaying) {
      return false;
    }
    playback.pause();
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool _isTextInputFocused() {
  final focusContext = FocusManager.instance.primaryFocus?.context;
  if (focusContext == null) {
    return false;
  }
  if (focusContext.widget is EditableText) {
    return true;
  }
  return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
}

enum _HeaderConnectionState { connected, connecting, disconnected }

class _ConnectionStatusIcon extends StatelessWidget {
  const _ConnectionStatusIcon({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final state = controller.connected
        ? _HeaderConnectionState.connected
        : controller.lastClosedReason == null
        ? _HeaderConnectionState.connecting
        : _HeaderConnectionState.disconnected;
    final version = controller.hello?.version?.trim();
    final recorderVersion = (version == null || version.isEmpty)
        ? 'unknown'
        : version;

    final (icon, color, semanticLabel) = switch (state) {
      _HeaderConnectionState.connected => (
        Icons.cloud_done,
        Colors.white,
        'Connected',
      ),
      _HeaderConnectionState.connecting => (
        Icons.cloud_sync,
        AppPalette.linkBlue,
        'Connecting to the recorder…',
      ),
      _HeaderConnectionState.disconnected => (
        Icons.cloud_off,
        AppPalette.signalRed,
        'Disconnected',
      ),
    };

    return Tooltip(
      message: 'Recorder $recorderVersion',
      child: Icon(
        icon,
        key: const Key('connection-status'),
        color: color,
        semanticLabel: semanticLabel,
      ),
    );
  }
}

class _LastErrorBanner extends StatelessWidget {
  const _LastErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        message,
        key: const Key('last-error'),
        style: TextStyle(color: theme.colorScheme.onErrorContainer),
      ),
    );
  }
}
