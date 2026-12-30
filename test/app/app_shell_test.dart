import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/api/bridge_events.dart';
import 'package:trp_quick_edit/api/models.dart';
import 'package:trp_quick_edit/app/app.dart';
import 'package:trp_quick_edit/app/app_controller.dart';
import 'package:trp_quick_edit/app/app_shell.dart';
import 'package:trp_quick_edit/app/app_version.dart';

import '../support/fake_recorder_bridge.dart';
import '../support/test_catalogue.dart';

Icon _statusIcon(WidgetTester tester) {
  return tester.widget<Icon>(find.byKey(const Key('connection-status')));
}

void main() {
  testWidgets('shows a single-line header with connection status', (
    tester,
  ) async {
    final bridge = FakeRecorderBridge();
    await tester.pumpWidget(TrpQuickEditApp(bridge: bridge));
    expect(bridge.connectCalls, 1);
    expect(find.text('TRP Quick Edit'), findsOneWidget);
    expect(find.byKey(const Key('app-version')), findsOneWidget);
    expect(find.text('v$appVersion'), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);
    final issuesLink = find.byKey(const Key('github-issues-link'));
    expect(issuesLink, findsOneWidget);
    expect(find.byTooltip('GitHub issues'), findsOneWidget);
    expect(tester.widget<IconButton>(issuesLink).onPressed, isNotNull);
    expect(
      tester.getCenter(issuesLink).dx,
      lessThan(tester.getCenter(find.byKey(const Key('connection-status'))).dx),
    );
    expect(find.text('Recent calls'), findsWidgets);
    expect(find.text('Live / Recent'), findsNothing);
    expect(_statusIcon(tester).icon, Icons.cloud_sync);
    expect(_statusIcon(tester).semanticLabel, 'Connecting to the recorder…');
    expect(find.byTooltip('Recorder unknown'), findsOneWidget);
    expect(find.textContaining('Access:'), findsNothing);
    expect(find.textContaining('User:'), findsNothing);

    bridge.setHello(
      RecorderHello.fromMessage(<String, dynamic>{
        'type': 'hello',
        'version': '0.9.0',
        'access': 'control',
      }),
    );
    bridge.setConnection(connected: true, access: 'control', user: 'operator');
    await tester.pump();
    await tester.pump();

    expect(_statusIcon(tester).icon, Icons.cloud_done);
    expect(_statusIcon(tester).semanticLabel, 'Connected');
    expect(find.byTooltip('Recorder 0.9.0'), findsOneWidget);
    expect(find.text('Access: control'), findsNothing);
    expect(find.text('User: operator'), findsNothing);
  });

  testWidgets('shows disconnected status and keeps connection errors visible', (
    tester,
  ) async {
    final bridge = FakeRecorderBridge();
    await tester.pumpWidget(TrpQuickEditApp(bridge: bridge));
    bridge.setHello(
      RecorderHello.fromMessage(<String, dynamic>{
        'type': 'hello',
        'version': '0.9.0',
        'access': 'control',
      }),
    );
    bridge.setConnection(connected: true, access: 'control');
    await tester.pump();
    await tester.pump();

    bridge.emit(const RecorderClosed('network'));
    bridge.emitMessage(<String, dynamic>{
      'type': 'error',
      'message': 'permission denied',
    });
    await tester.pump();
    await tester.pump();

    expect(_statusIcon(tester).icon, Icons.cloud_off);
    expect(_statusIcon(tester).semanticLabel, 'Disconnected');
    expect(find.byTooltip('Recorder 0.9.0'), findsOneWidget);
    expect(
      find.text(
        'Connection lost (network). Reconnecting — editing is disabled.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('last-error')), findsOneWidget);
    expect(find.text('permission denied'), findsOneWidget);
  });

  testWidgets('space pauses playing audio once and ignores text focus or '
      'modifiers', (tester) async {
    final bridge = FakeRecorderBridge();
    final controller = AppController(
      bridge,
      initialCatalogue: buildTestCatalogue(),
    );
    addTearDown(controller.dispose);
    controller.start();
    bridge.setConnection(connected: true, access: 'control');
    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        <String, dynamic>{
          'path': 'space-call',
          'audio': true,
          'json': true,
          'record': <String, dynamic>{
            'call_num': 1,
            'transmission_id': 'test-101-1000',
            'system_id': 7,
            'short_name': 'test',
            'start_time_ms': 1000,
            'stop_time_ms': 5000,
            'call_length_ms': 4000,
            'talkgroup': 101,
            'talkgroup_tag': 'Fire Dispatch',
            'srcList': <Map<String, dynamic>>[
              <String, dynamic>{'src': 123, 'pos': 0},
            ],
          },
        },
      ],
    });
    await tester.pumpWidget(AppShell(controller: controller));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byKey(const Key('call-play-space-call')));
    await tester.pump();
    expect(controller.playback.isPlayingPath('space-call'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(controller.playback.isPlaying, isFalse);
    final pauseCount = bridge.audioCalls
        .where((call) => call['command'] == 'pause')
        .length;
    expect(pauseCount, 1);

    // A second space while paused neither resumes nor sends another pause.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(controller.playback.isPlaying, isFalse);
    expect(
      bridge.audioCalls.where((call) => call['command'] == 'pause').length,
      pauseCount,
    );

    // Modified space does not pause.
    await tester.tap(find.byKey(const Key('call-play-space-call')));
    await tester.pump();
    expect(controller.playback.isPlaying, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(controller.playback.isPlaying, isTrue);

    // Space typed into a text field does not pause playback.
    await tester.tap(find.text('All Units'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search-field')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(controller.playback.isPlaying, isTrue);
  });
}
