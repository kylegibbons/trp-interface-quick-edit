import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/api/bridge_events.dart';
import 'package:trp_quick_edit/api/models.dart';
import 'package:trp_quick_edit/app/app_controller.dart';
import 'package:trp_quick_edit/domain/talkgroups.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';
import 'package:trp_quick_edit/features/live_recent/live_recent_view.dart';
import 'package:trp_quick_edit/storage/avoided_talkgroups.dart';
import 'package:trp_quick_edit/storage/preferences.dart';

import '../support/fake_recorder_bridge.dart';
import '../support/test_catalogue.dart';

Map<String, dynamic> readFixture(String name) {
  final source = File('test/fixtures/$name').readAsStringSync();
  return jsonDecode(source) as Map<String, dynamic>;
}

Map<String, dynamic> makeEntryJson({
  required String path,
  required int startMs,
  int callNum = 1,
  String? transmissionId,
  bool audio = true,
  int lengthMs = 4000,
  int talkgroupId = 101,
  String talkgroupTag = 'Dispatch',
  List<Map<String, dynamic>> sources = const <Map<String, dynamic>>[],
}) {
  return <String, dynamic>{
    'path': path,
    'audio': audio,
    'json': true,
    'record': <String, dynamic>{
      'call_num': callNum,
      'transmission_id': transmissionId ?? 'test-$talkgroupId-$startMs',
      'system_id': 7,
      'short_name': 'test',
      'start_time_ms': startMs,
      'stop_time_ms': startMs + lengthMs,
      'call_length_ms': lengthMs,
      'talkgroup': talkgroupId,
      'talkgroup_tag': talkgroupTag,
      'srcList': sources,
    },
  };
}

class Harness {
  Harness({
    required this.controller,
    required this.bridge,
    required this.storage,
  });

  final AppController controller;
  final FakeRecorderBridge bridge;
  final MemoryPreferenceStorage storage;
}

Future<Harness> pumpLiveRecent(
  WidgetTester tester, {
  List<Map<String, dynamic>>? history,
  String? nextCursor,
  List<Map<String, dynamic>> dropped = const <Map<String, dynamic>>[],
  String? access = 'control',
  bool connected = true,
  MemoryPreferenceStorage? storage,
}) async {
  final bridge = FakeRecorderBridge();
  final actualStorage = storage ?? MemoryPreferenceStorage();
  final controller = AppController(
    bridge,
    storage: actualStorage,
    initialCatalogue: buildTestCatalogue(),
  );
  addTearDown(controller.dispose);
  controller.start();
  if (connected) {
    bridge.setConnection(connected: true, access: access);
  }
  if (history != null) {
    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': history,
      'next': ?nextCursor,
      'dropped': dropped,
    });
  }
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: LiveRecentView(controller: controller)),
    ),
  );
  await tester.pump();
  await tester.pump();
  return Harness(
    controller: controller,
    bridge: bridge,
    storage: actualStorage,
  );
}

Future<void> pumpEvents(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

void setSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('status and dropped calls are not rendered as on-air or dropped '
      'sections', (tester) async {
    setSurface(tester, const Size(1200, 1000));
    final harness = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'completed-call',
          startMs: 1000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
      ],
    );

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'status',
      'status': <String, dynamic>{
        'nowS': 120.5,
        'calls': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 5,
            'system': 0,
            'system_id': 7,
            'short_name': 'test',
            'talkgroup': 101,
            'alphaTag': 'Dispatch',
            'startS': 100,
            'state': 'recording',
            'sources': <int>[123, 291],
          },
        ],
      },
    });
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'callDropped',
      'callNum': 9,
      'system': 'test',
      'talkgroup': 102,
      'alphaTag': 'Ops',
      'stage': 'notSaved',
      'why': 'short',
    });
    await pumpEvents(tester);

    expect(find.byKey(const Key('active-calls-section')), findsNothing);
    expect(find.byKey(const Key('active-call-5')), findsNothing);
    expect(find.byKey(const Key('dropped-calls')), findsNothing);
    expect(find.byKey(const Key('dropped-call-0')), findsNothing);
    expect(find.text('On the air'), findsNothing);
    expect(find.text('Dropped calls'), findsNothing);
    expect(
      find.byKey(const Key('completed-call-completed-call')),
      findsOneWidget,
    );
    expect(harness.controller.calls.active, hasLength(1));
    expect(harness.controller.calls.dropped, hasLength(1));
  });

  testWidgets('completed calls are ordered newest first with repeated talker '
      'blocks and missing audio disables controls', (tester) async {
    setSurface(tester, const Size(1200, 1400));
    final history = readFixture('greeting-history.json');
    final entries = (history['entries'] as List)
        .map((entry) => Map<String, dynamic>.from(entry as Map))
        .toList();
    final harness = await pumpLiveRecent(tester, history: entries);

    const newest = 'test/2026/12/28/102-1798464335_851037500';
    const duplicate = 'test/2026/12/28/101-1798463736_851012500';
    const older = 'test/2026/12/28/101-1798463735_851012500';

    final newestY = tester
        .getTopLeft(find.byKey(const Key('completed-call-$newest')))
        .dy;
    final duplicateY = tester
        .getTopLeft(find.byKey(const Key('completed-call-$duplicate')))
        .dy;
    final olderY = tester
        .getTopLeft(find.byKey(const Key('completed-call-$older')))
        .dy;
    expect(newestY, lessThan(duplicateY));
    expect(duplicateY, lessThan(olderY));

    // The JSON-only call has no audio or source timing.
    expect(find.byKey(const Key('call-audio-failed-$newest')), findsOneWidget);
    expect(find.text('Recording failed'), findsOneWidget);
    final disabledPlay = tester.widget<IconButton>(
      find.byKey(const Key('call-play-$newest')),
    );
    expect(disabledPlay.onPressed, isNull);
    expect(find.byKey(const Key('call-no-timing-$newest')), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('call-timeline-axis-$newest')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(harness.bridge.audioCalls, isEmpty);

    // The 101 call has two blocks for the repeated talker 7187 in one row.
    expect(
      find.byKey(const Key('call-unit-row-$duplicate-7187')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('call-unit-row-$duplicate-1795')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('timeline-block-$duplicate-0')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('timeline-block-$duplicate-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('timeline-block-$duplicate-2')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('call-unit-label-$duplicate-7187')),
          )
          .data,
      'OTA 7187',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('timeline-block-label-$duplicate-0')),
          )
          .data,
      'OTA 7187',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('timeline-block-label-$duplicate-1')),
          )
          .data,
      '1795',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('timeline-block-label-$duplicate-2')),
          )
          .data,
      'OTA 7187',
    );
  });

  testWidgets('missing audio keeps timing blocks while disabling play and '
      'seek', (tester) async {
    setSurface(tester, const Size(1200, 1000));
    final entry = makeEntryJson(
      path: 'missing-call',
      startMs: 1000,
      audio: false,
      lengthMs: 4000,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{'src': 123, 'pos': 0, 'time': 1000},
        <String, dynamic>{'src': 291, 'pos': 2.0, 'time': 1002},
      ],
    );
    final harness = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[entry],
    );

    expect(
      find.byKey(const Key('call-audio-failed-missing-call')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('timeline-block-missing-call-0')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('timeline-block-missing-call-1')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('call-play-missing-call')))
          .onPressed,
      isNull,
    );
    await tester.tap(
      find.byKey(const Key('call-timeline-axis-missing-call')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(harness.bridge.audioCalls, isEmpty);

    // A load error reported by the audio element disables an otherwise valid
    // entry while keeping its blocks.
    final good = makeEntryJson(
      path: 'good-call',
      startMs: 2000,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{'src': 123, 'pos': 0},
      ],
    );
    final harness2 = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[good],
    );
    await tester.tap(find.byKey(const Key('call-play-good-call')));
    await pumpEvents(tester);
    expect(harness2.bridge.audioCalls.single['command'], 'play');
    harness2.bridge.emit(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.error,
        callId: 'good-call',
        error: 'HTTP 404',
      ),
    );
    await pumpEvents(tester);
    expect(
      find.byKey(const Key('call-audio-failed-good-call')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('timeline-block-good-call-0')), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('call-play-good-call')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('concluded call updates the catalogue and completed list while '
      'active and dropped calls stay hidden', (tester) async {
    setSurface(tester, const Size(1200, 1000));
    final harness = await pumpLiveRecent(tester);
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        makeEntryJson(
          path: 'existing-call',
          startMs: 5000,
          callNum: 1,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 291, 'pos': 0},
          ],
        ),
      ],
    });
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'status',
      'status': <String, dynamic>{
        'nowS': 10,
        'calls': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 22,
            'system_id': 7,
            'talkgroup': 101,
            'alphaTag': 'Dispatch',
            'startS': 6,
            'state': 'recording',
            'transmission_id': 'test-101-6000',
            'sources': <int>[123],
          },
        ],
      },
    });
    await pumpEvents(tester);
    expect(find.byKey(const Key('active-call-22')), findsNothing);
    expect(harness.controller.calls.active, hasLength(1));

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': makeEntryJson(
        path: 'concluded-call',
        startMs: 6000,
        callNum: 22,
        transmissionId: 'test-101-6000',
        sources: <Map<String, dynamic>>[
          <String, dynamic>{'src': 123, 'pos': 0},
        ],
      ),
    });
    await pumpEvents(tester);

    expect(find.byKey(const Key('active-call-22')), findsNothing);
    expect(harness.controller.calls.active, isEmpty);
    expect(
      find.byKey(const Key('completed-call-concluded-call')),
      findsNothing,
    );
    expect(find.byKey(const Key('call-load-new')), findsOneWidget);
    expect(find.text('Load 1 Call'), findsOneWidget);
    expect(
      find.byKey(const Key('completed-call-existing-call')),
      findsOneWidget,
    );
    expect(
      harness.controller.catalogue
          .resolveName(const UnitKey(7, 123))
          .currentName,
      'Medic 13',
    );
    expect(
      harness.controller.catalogue.unit(const UnitKey(7, 123))!.transmissions,
      6,
    );

    await tester.tap(find.byKey(const Key('call-load-new')));
    await pumpEvents(tester);
    expect(find.byKey(const Key('call-load-new')), findsNothing);
    expect(
      find.byKey(const Key('completed-call-concluded-call')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('call-unit-label-concluded-call-123')),
          )
          .data,
      'Medic 13',
    );

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'callDropped',
      'callNum': 23,
      'system': 'test',
      'talkgroup': 102,
      'alphaTag': 'Ops',
      'stage': 'notSaved',
      'why': 'short',
    });
    await pumpEvents(tester);
    expect(find.byKey(const Key('dropped-calls')), findsNothing);
    expect(find.byKey(const Key('dropped-call-0')), findsNothing);
    expect(harness.controller.calls.dropped, hasLength(1));
    expect(
      find.byKey(const Key('completed-call-concluded-call')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('completed-call-existing-call')),
      findsOneWidget,
    );
  });

  testWidgets('Load older queries the cursor, deduplicates pages, disables '
      'while loading and keeps calls on error', (tester) async {
    setSurface(tester, const Size(1200, 1200));
    final harness = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'newer',
          startMs: 3000,
          callNum: 3,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
      ],
      nextCursor: 'cursor-1',
    );

    final completer = Completer<CallsQueryResult>();
    harness.bridge.callsQueryHandler = (query) => completer.future;

    await tester.tap(find.byKey(const Key('call-load-older')));
    await tester.pump();
    expect(harness.bridge.callsQueries, hasLength(1));
    expect(harness.bridge.callsQueries.single.cursor, 'cursor-1');
    expect(harness.bridge.callsQueries.single.limit, 100);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('call-load-older')))
          .onPressed,
      isNull,
    );
    expect(find.byKey(const Key('call-load-older-progress')), findsOneWidget);

    completer.complete(
      CallsQueryResult(
        entries: <Map<String, dynamic>>[
          makeEntryJson(
            path: 'newer',
            startMs: 3000,
            callNum: 3,
            sources: <Map<String, dynamic>>[
              <String, dynamic>{'src': 123, 'pos': 0},
            ],
          ),
          makeEntryJson(
            path: 'older',
            startMs: 1000,
            callNum: 2,
            sources: <Map<String, dynamic>>[
              <String, dynamic>{'src': 291, 'pos': 0},
            ],
          ),
        ],
        next: 'cursor-2',
      ),
    );
    await pumpEvents(tester);
    expect(harness.controller.calls.completed.visible, hasLength(2));
    expect(harness.controller.calls.completed.cursor, 'cursor-2');
    expect(find.byKey(const Key('completed-call-newer')), findsOneWidget);
    expect(find.byKey(const Key('completed-call-older')), findsOneWidget);

    harness.bridge.callsQueryHandler = (query) async {
      return const CallsQueryResult(error: 'the call store is off');
    };
    await tester.tap(find.byKey(const Key('call-load-older')));
    await pumpEvents(tester);

    expect(find.byKey(const Key('calls-older-error')), findsOneWidget);
    expect(find.textContaining('the call store is off'), findsOneWidget);
    expect(harness.controller.calls.completed.cursor, 'cursor-2');
    expect(harness.controller.calls.completed.visible, hasLength(2));
    expect(find.byKey(const Key('completed-call-newer')), findsOneWidget);
    expect(find.byKey(const Key('completed-call-older')), findsOneWidget);
  });

  testWidgets('play, pause, click-to-seek cursor and switching calls use the '
      'shared bridge audio', (tester) async {
    setSurface(tester, const Size(1200, 1200));
    final harness = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'call-a',
          startMs: 2000,
          callNum: 2,
          lengthMs: 4000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
            <String, dynamic>{'src': 291, 'pos': 2.0},
          ],
        ),
        makeEntryJson(
          path: 'call-b',
          startMs: 1000,
          callNum: 1,
          lengthMs: 4000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
      ],
    );
    final bridge = harness.bridge;
    final playback = harness.controller.playback;

    await tester.tap(find.byKey(const Key('call-play-call-a')));
    await pumpEvents(tester);
    expect(bridge.audioCalls.single, <String, dynamic>{
      'command': 'play',
      'callId': 'call-a',
      'url': bridge.callUrlResult,
    });
    expect(playback.isPlayingPath('call-a'), isTrue);

    bridge.emit(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.loadedMetadata,
        callId: 'call-a',
        duration: 4,
      ),
    );
    bridge.emit(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.timeUpdate,
        callId: 'call-a',
        position: 1,
        duration: 4,
      ),
    );
    await pumpEvents(tester);
    expect(playback.durationSeconds, 4);
    expect(playback.positionSeconds, 1);
    expect(
      find.byKey(const Key('call-timeline-cursor-call-a')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('call-playback-time-call-a')))
          .data,
      '0:01 / 0:04',
    );

    await tester.tap(find.byKey(const Key('call-play-call-a')));
    await pumpEvents(tester);
    expect(bridge.audioCalls.last, <String, dynamic>{'command': 'pause'});
    expect(playback.isPlaying, isFalse);

    await tester.tap(find.byKey(const Key('call-play-call-a')));
    await pumpEvents(tester);
    expect(bridge.audioCalls.last, <String, dynamic>{
      'command': 'seek',
      'seconds': 1.0,
      'play': true,
    });

    // Click-to-seek at 75% of the 4 second timeline seeks to 3 seconds and
    // starts playback.
    final axis = find.byKey(const Key('call-timeline-axis-call-a'));
    final rect = tester.getRect(axis);
    await tester.tapAt(Offset(rect.left + rect.width * 0.75, rect.center.dy));
    await pumpEvents(tester);
    expect(bridge.audioCalls.last, <String, dynamic>{
      'command': 'seek',
      'seconds': 3.0,
      'play': true,
    });
    expect(playback.positionSeconds, 3);
    expect(playback.isPlaying, isTrue);

    // Switching calls stops the previous call before starting the next one.
    await tester.tap(find.byKey(const Key('call-play-call-b')));
    await pumpEvents(tester);
    final commands = bridge.audioCalls
        .map((call) => call['command'] as String)
        .toList();
    final stopIndex = commands.lastIndexOf('stop');
    expect(stopIndex, greaterThan(0));
    expect(bridge.audioCalls[stopIndex + 1]['command'], 'play');
    expect(bridge.audioCalls[stopIndex + 1]['callId'], 'call-b');
    expect(playback.activePath, 'call-b');
    expect(playback.isPlayingPath('call-b'), isTrue);
    expect(playback.isPlayingPath('call-a'), isFalse);
  });

  testWidgets('clicking a timeline unit opens the shared editor', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 1000));
    final harness = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'call-edit',
          startMs: 1000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
      ],
    );

    await tester.tap(find.byKey(const Key('call-play-call-edit')));
    await pumpEvents(tester);
    expect(harness.controller.playback.isPlayingPath('call-edit'), isTrue);

    await tester.tap(find.byKey(const Key('call-unit-row-call-edit-123')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unit-editor-sheet')), findsOneWidget);
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
    expect(harness.controller.playback.isPlaying, isFalse);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'Medic 13',
    );

    await tester.enterText(
      find.byKey(const Key('editor-field')),
      'Timeline Name',
    );
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls.single, <String, dynamic>{
      'system': 'test',
      'unit': 123,
      'name': 'Timeline Name',
    });

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'Timeline Name',
    });
    await pumpEvents(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unit-editor-sheet')), findsNothing);
    expect(harness.controller.playback.isPlayingPath('call-edit'), isTrue);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('call-unit-label-call-edit-123')))
          .data,
      'Timeline Name',
    );
  });

  testWidgets('edit sheet cancel resumes a playing call but not a paused one', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 1000));
    final harness = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'call-edit-cancel',
          startMs: 1000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
      ],
    );

    await tester.tap(find.byKey(const Key('call-play-call-edit-cancel')));
    await pumpEvents(tester);
    expect(
      harness.controller.playback.isPlayingPath('call-edit-cancel'),
      isTrue,
    );
    await tester.tap(
      find.byKey(const Key('call-unit-row-call-edit-cancel-123')),
    );
    await tester.pumpAndSettle();
    expect(harness.controller.playback.isPlaying, isFalse);

    await tester.tap(find.byKey(const Key('editor-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unit-editor-sheet')), findsNothing);
    expect(
      harness.controller.playback.isPlayingPath('call-edit-cancel'),
      isTrue,
    );

    // Pausing before opening the sheet keeps playback paused on cancel.
    await tester.tap(find.byKey(const Key('call-play-call-edit-cancel')));
    await pumpEvents(tester);
    expect(
      harness.controller.playback.isPlayingPath('call-edit-cancel'),
      isFalse,
    );
    await tester.tap(
      find.byKey(const Key('call-unit-row-call-edit-cancel-123')),
    );
    await tester.pumpAndSettle();
    final commandsBefore = harness.bridge.audioCalls.length;
    await tester.tap(find.byKey(const Key('editor-cancel')));
    await tester.pumpAndSettle();
    expect(harness.controller.playback.isPlaying, isFalse);
    expect(harness.bridge.audioCalls, hasLength(commandsBefore));
  });

  testWidgets('pending call count matches multiple new calls', (tester) async {
    setSurface(tester, const Size(1200, 1000));
    final harness = await pumpLiveRecent(tester);
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': makeEntryJson(
        path: 'pending-one',
        startMs: 2000,
        callNum: 1,
        sources: <Map<String, dynamic>>[
          <String, dynamic>{'src': 123, 'pos': 0},
        ],
      ),
    });
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': makeEntryJson(
        path: 'pending-two',
        startMs: 3000,
        callNum: 2,
        sources: <Map<String, dynamic>>[
          <String, dynamic>{'src': 123, 'pos': 0},
        ],
      ),
    });
    await pumpEvents(tester);

    expect(find.text('Load 2 Calls'), findsOneWidget);
    expect(find.byKey(const Key('completed-call-pending-one')), findsNothing);
    expect(find.byKey(const Key('completed-call-pending-two')), findsNothing);
    expect(find.text('Recent calls'), findsOneWidget);
    expect(find.text('2'), findsNothing);

    await tester.tap(find.byKey(const Key('call-load-new')));
    await pumpEvents(tester);
    expect(find.byKey(const Key('call-load-new')), findsNothing);
    expect(find.byKey(const Key('completed-call-pending-one')), findsOneWidget);
    expect(find.byKey(const Key('completed-call-pending-two')), findsOneWidget);
  });

  testWidgets('Recent calls header stays fixed with a shadow above the list', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 600));
    await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        for (var index = 0; index < 8; index += 1)
          makeEntryJson(
            path: 'header-scroll-$index',
            startMs: 9000 - index * 1000,
            callNum: index + 1,
            lengthMs: 40000,
            sources: <Map<String, dynamic>>[
              <String, dynamic>{'src': 123, 'pos': 0},
            ],
          ),
      ],
    );

    final header = find.byKey(const Key('completed-calls-section'));
    final headerSurface = tester.widget<DecoratedBox>(
      find.byKey(const Key('recent-calls-header-surface')),
    );
    final decoration = headerSurface.decoration as BoxDecoration;
    expect(decoration.boxShadow, isNotEmpty);
    final headerTopBefore = tester.getTopLeft(header).dy;
    final listTopBefore = tester
        .getTopLeft(find.byKey(const Key('live-recent-view')))
        .dy;
    expect(
      listTopBefore,
      greaterThanOrEqualTo(tester.getBottomLeft(header).dy),
    );

    final scrollView = tester.widget<CustomScrollView>(
      find.byKey(const Key('live-recent-view')),
    );
    scrollView.controller!.jumpTo(320);
    await tester.pump();

    expect(scrollView.controller!.offset, greaterThan(0));
    expect(tester.getTopLeft(header).dy, headerTopBefore);
    expect(
      tester.getTopLeft(find.byKey(const Key('live-recent-view'))).dy,
      listTopBefore,
    );
    expect(header, findsOneWidget);
  });

  testWidgets('avoiding a talkgroup from a call or picker filters calls, '
      'shows chips and persists', (tester) async {
    setSurface(tester, const Size(1200, 1000));
    final storage = MemoryPreferenceStorage();
    await pumpLiveRecent(
      tester,
      storage: storage,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'fire-call',
          startMs: 3000,
          talkgroupId: 101,
          talkgroupTag: 'Fire Dispatch',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
        makeEntryJson(
          path: 'ops-call',
          startMs: 2000,
          talkgroupId: 102,
          talkgroupTag: 'Ops',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 291, 'pos': 0},
          ],
        ),
      ],
    );
    expect(find.byKey(const Key('completed-call-fire-call')), findsOneWidget);
    expect(find.byKey(const Key('completed-call-ops-call')), findsOneWidget);

    await tester.tap(find.byKey(const Key('call-avoid-fire-call')));
    await pumpEvents(tester);
    expect(find.byKey(const Key('completed-call-fire-call')), findsNothing);
    expect(find.byKey(const Key('completed-call-ops-call')), findsOneWidget);
    expect(
      find.byKey(const Key('avoided-talkgroup-chip-7-101')),
      findsOneWidget,
    );
    expect(
      decodeAvoidedTalkgroups(storage.readString(avoidedTalkgroupsStorageKey)),
      <TalkgroupKey>{const TalkgroupKey(7, 101)},
    );

    final avoidField = find.descendant(
      of: find.byKey(const Key('avoid-talkgroup-picker')),
      matching: find.byType(TextField),
    );
    await tester.tap(avoidField);
    await tester.pump();
    expect(find.text('Ops · test').hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('avoid-talkgroup-option-7-101')), findsNothing);
    expect(
      find.byKey(const Key('avoid-talkgroup-option-7-102')),
      findsOneWidget,
    );
    final fieldRect = tester.getRect(avoidField);
    final optionRect = tester.getRect(
      find.byKey(const Key('avoid-talkgroup-option-7-102')),
    );
    expect(optionRect.top, greaterThanOrEqualTo(fieldRect.bottom));
    await tester.pumpAndSettle();
    await tester.enterText(avoidField, 'fire');
    await tester.pumpAndSettle();
    expect(find.text('Ops · test').hitTestable(), findsNothing);
    await tester.enterText(avoidField, 'ops');
    await tester.pumpAndSettle();
    expect(find.text('Ops · test').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Ops · test').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('completed-call-ops-call')), findsNothing);
    expect(
      find.byKey(const Key('avoided-talkgroup-chip-7-102')),
      findsOneWidget,
    );
    expect(
      decodeAvoidedTalkgroups(storage.readString(avoidedTalkgroupsStorageKey)),
      <TalkgroupKey>{const TalkgroupKey(7, 101), const TalkgroupKey(7, 102)},
    );

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('avoided-talkgroup-chip-7-101')),
        matching: find.byTooltip('Allow talkgroup'),
      ),
    );
    await pumpEvents(tester);
    expect(find.byKey(const Key('avoided-talkgroup-chip-7-101')), findsNothing);
    expect(find.byKey(const Key('completed-call-fire-call')), findsNothing);
    expect(
      find.byKey(const Key('avoided-talkgroup-chip-7-102')),
      findsOneWidget,
    );
    expect(
      decodeAvoidedTalkgroups(storage.readString(avoidedTalkgroupsStorageKey)),
      <TalkgroupKey>{const TalkgroupKey(7, 102)},
    );
  });

  testWidgets('avoid dropdown supports arrow keys and space and overlays the '
      'call list', (tester) async {
    setSurface(tester, const Size(1200, 1000));
    final storage = MemoryPreferenceStorage();
    await pumpLiveRecent(
      tester,
      storage: storage,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'fire-call',
          startMs: 3000,
          talkgroupId: 101,
          talkgroupTag: 'Fire Dispatch',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
        makeEntryJson(
          path: 'ops-call',
          startMs: 2000,
          talkgroupId: 102,
          talkgroupTag: 'Ops',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 291, 'pos': 0},
          ],
        ),
      ],
    );

    final field = find.descendant(
      of: find.byKey(const Key('avoid-talkgroup-picker')),
      matching: find.byType(TextField),
    );
    final opsCall = find.byKey(const Key('completed-call-ops-call'));
    final opsTopBefore = tester.getTopLeft(opsCall).dy;

    await tester.tap(field);
    await tester.pump();
    expect(
      find.byKey(const Key('avoid-talkgroup-option-7-101')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('avoid-talkgroup-option-7-102')),
      findsOneWidget,
    );
    expect(tester.getTopLeft(opsCall).dy, opsTopBefore);
    expect(
      tester.getRect(find.byKey(const Key('avoid-talkgroup-option-7-102'))).top,
      greaterThanOrEqualTo(tester.getRect(field).bottom),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('completed-call-ops-call')), findsNothing);
    expect(find.byKey(const Key('completed-call-fire-call')), findsOneWidget);
    expect(
      find.byKey(const Key('avoided-talkgroup-chip-7-102')),
      findsOneWidget,
    );
    expect(
      decodeAvoidedTalkgroups(storage.readString(avoidedTalkgroupsStorageKey)),
      <TalkgroupKey>{const TalkgroupKey(7, 102)},
    );
  });

  testWidgets('avoid dropdown excludes an avoided talkgroup after reopening', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 1000));
    await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'fire-call',
          startMs: 3000,
          talkgroupId: 101,
          talkgroupTag: 'Fire Dispatch',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
        makeEntryJson(
          path: 'ops-call',
          startMs: 2000,
          talkgroupId: 102,
          talkgroupTag: 'Ops',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 291, 'pos': 0},
          ],
        ),
        makeEntryJson(
          path: 'ems-call',
          startMs: 1000,
          talkgroupId: 103,
          talkgroupTag: 'EMS',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 657, 'pos': 0},
          ],
        ),
      ],
    );
    final field = find.descendant(
      of: find.byKey(const Key('avoid-talkgroup-picker')),
      matching: find.byType(TextField),
    );

    await tester.tap(field);
    await tester.pump();
    expect(
      find.byKey(const Key('avoid-talkgroup-option-7-101')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('avoid-talkgroup-option-7-101')));
    await tester.pumpAndSettle();

    await tester.tap(field);
    await tester.pump();
    expect(find.byKey(const Key('avoid-talkgroup-option-7-101')), findsNothing);
    expect(
      find.byKey(const Key('avoid-talkgroup-option-7-102')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('avoid-talkgroup-option-7-103')),
      findsOneWidget,
    );

    // An already-open overlay also drops options avoided elsewhere.
    final controller = tester
        .widget<LiveRecentView>(find.byType(LiveRecentView))
        .controller;
    controller.avoidTalkgroup(const TalkgroupKey(7, 102));
    await tester.pump();
    expect(find.byKey(const Key('avoid-talkgroup-option-7-102')), findsNothing);
    expect(
      find.byKey(const Key('avoid-talkgroup-option-7-103')),
      findsOneWidget,
    );
  });

  testWidgets('avoid dropdown excludes talkgroups loaded as already avoided', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 1000));
    final storage = MemoryPreferenceStorage();
    await storage.writeString(
      avoidedTalkgroupsStorageKey,
      encodeAvoidedTalkgroups(<TalkgroupKey>{const TalkgroupKey(7, 101)}),
    );
    await pumpLiveRecent(
      tester,
      storage: storage,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'fire-call',
          startMs: 3000,
          talkgroupId: 101,
          talkgroupTag: 'Fire Dispatch',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
        makeEntryJson(
          path: 'ops-call',
          startMs: 2000,
          talkgroupId: 102,
          talkgroupTag: 'Ops',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 291, 'pos': 0},
          ],
        ),
      ],
    );
    final field = find.descendant(
      of: find.byKey(const Key('avoid-talkgroup-picker')),
      matching: find.byType(TextField),
    );
    await tester.tap(field);
    await tester.pump();
    expect(find.byKey(const Key('avoid-talkgroup-option-7-101')), findsNothing);
    expect(
      find.byKey(const Key('avoid-talkgroup-option-7-102')),
      findsOneWidget,
    );
  });

  testWidgets('avoid dropdown enter selects the highlighted option', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 1000));
    final storage = MemoryPreferenceStorage();
    await pumpLiveRecent(
      tester,
      storage: storage,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'fire-call',
          startMs: 3000,
          talkgroupId: 101,
          talkgroupTag: 'Fire Dispatch',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
        makeEntryJson(
          path: 'ops-call',
          startMs: 2000,
          talkgroupId: 102,
          talkgroupTag: 'Ops',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 291, 'pos': 0},
          ],
        ),
      ],
    );
    final field = find.descendant(
      of: find.byKey(const Key('avoid-talkgroup-picker')),
      matching: find.byType(TextField),
    );

    await tester.tap(field);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('completed-call-ops-call')), findsNothing);
    expect(find.byKey(const Key('completed-call-fire-call')), findsOneWidget);
    expect(
      find.byKey(const Key('avoided-talkgroup-chip-7-102')),
      findsOneWidget,
    );
    expect(
      decodeAvoidedTalkgroups(storage.readString(avoidedTalkgroupsStorageKey)),
      <TalkgroupKey>{const TalkgroupKey(7, 102)},
    );
  });

  testWidgets('new avoided chip fades its background in and out', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 1000));
    await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'fire-call',
          startMs: 1000,
          talkgroupId: 101,
          talkgroupTag: 'Fire Dispatch',
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
      ],
    );

    await tester.tap(find.byKey(const Key('call-avoid-fire-call')));
    await tester.pump();
    Color chipColor() {
      final inputChip = tester.widget<InputChip>(
        find.descendant(
          of: find.byKey(const Key('avoided-talkgroup-chip-7-101')),
          matching: find.byType(InputChip),
        ),
      );
      return inputChip.backgroundColor!;
    }

    final restingColor = chipColor();
    await tester.pump(const Duration(milliseconds: 300));
    expect(chipColor(), isNot(restingColor));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(chipColor(), restingColor);
  });

  testWidgets('call subtitle shows the short system name with a full-name '
      'tooltip', (tester) async {
    setSurface(tester, const Size(1200, 1000));
    await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'system-call',
          startMs: 1000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
      ],
    );
    final systemText = tester.widget<Text>(
      find.byKey(const Key('call-system-system-call')),
    );
    expect(systemText.data, 'test');
    final tooltip = tester.widget<Tooltip>(
      find
          .ancestor(
            of: find.byKey(const Key('call-system-system-call')),
            matching: find.byType(Tooltip),
          )
          .first,
    );
    expect(tooltip.message, 'Test System');
  });

  testWidgets('timeline shows end time and active current time above the '
      'scrubber', (tester) async {
    setSurface(tester, const Size(1200, 1000));
    final harness = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[
        makeEntryJson(
          path: 'timed-call',
          startMs: 1000,
          lengthMs: 4000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
      ],
    );

    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('call-timeline-end-time-timed-call')),
          )
          .data,
      '0:04',
    );
    expect(
      find.byKey(const Key('call-timeline-current-time-timed-call')),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('call-play-timed-call')));
    await pumpEvents(tester);
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('call-timeline-current-time-timed-call')),
          )
          .data,
      '0:00',
    );

    harness.bridge.emit(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.timeUpdate,
        callId: 'timed-call',
        position: 2,
        duration: 4,
      ),
    );
    await pumpEvents(tester);
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('call-timeline-current-time-timed-call')),
          )
          .data,
      '0:02',
    );

    await tester.tap(find.byKey(const Key('call-play-timed-call')));
    await pumpEvents(tester);
    expect(harness.controller.playback.isPlaying, isFalse);
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('call-timeline-current-time-timed-call')),
          )
          .data,
      '0:02',
    );
  });

  testWidgets('prepended calls keep the scrolled anchor call in place', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 800));
    final history = <Map<String, dynamic>>[
      for (var index = 0; index < 8; index += 1)
        makeEntryJson(
          path: 'scroll-call-$index',
          startMs: 9000 - index * 1000,
          callNum: index + 1,
          lengthMs: 40000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
    ];
    final harness = await pumpLiveRecent(tester, history: history);
    final scrollView = tester.widget<CustomScrollView>(
      find.byKey(const Key('live-recent-view')),
    );
    final scrollController = scrollView.controller!;
    scrollController.jumpTo(320);
    await tester.pump();

    const anchorPath = 'scroll-call-2';
    final beforeScroll = scrollController.offset;
    expect(beforeScroll, greaterThan(0));
    final beforeTop = tester
        .getTopLeft(find.byKey(const Key('completed-call-$anchorPath')))
        .dy;

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': makeEntryJson(
        path: 'brand-new-call',
        startMs: 20000,
        callNum: 30,
        lengthMs: 40000,
        sources: <Map<String, dynamic>>[
          <String, dynamic>{'src': 123, 'pos': 0},
        ],
      ),
    });
    await pumpEvents(tester);
    await tester.pump();

    expect(harness.controller.calls.completed.pending, hasLength(1));
    expect(
      find.byKey(const Key('completed-call-brand-new-call')),
      findsNothing,
    );
    harness.controller.loadNewCalls();
    await pumpEvents(tester);
    await tester.pump();

    expect(
      harness.controller.calls.completed.visible.first.path,
      'brand-new-call',
    );
    expect(find.byKey(const Key('completed-call-$anchorPath')), findsOneWidget);
    final afterTop = tester
        .getTopLeft(find.byKey(const Key('completed-call-$anchorPath')))
        .dy;
    expect(afterTop, closeTo(beforeTop, 0.5));
    expect(scrollController.offset, greaterThan(beforeScroll));
  });

  testWidgets('prepended calls appear normally when the list is at the top', (
    tester,
  ) async {
    setSurface(tester, const Size(1200, 800));
    final history = <Map<String, dynamic>>[
      for (var index = 0; index < 4; index += 1)
        makeEntryJson(
          path: 'top-call-$index',
          startMs: 9000 - index * 1000,
          callNum: index + 1,
          lengthMs: 40000,
          sources: <Map<String, dynamic>>[
            <String, dynamic>{'src': 123, 'pos': 0},
          ],
        ),
    ];
    final harness = await pumpLiveRecent(tester, history: history);
    final scrollView = tester.widget<CustomScrollView>(
      find.byKey(const Key('live-recent-view')),
    );
    final scrollController = scrollView.controller!;
    expect(scrollController.offset, 0);

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': makeEntryJson(
        path: 'top-new-call',
        startMs: 20000,
        callNum: 30,
        lengthMs: 40000,
        sources: <Map<String, dynamic>>[
          <String, dynamic>{'src': 123, 'pos': 0},
        ],
      ),
    });
    await pumpEvents(tester);
    await tester.pump();

    expect(find.byKey(const Key('call-load-new')), findsOneWidget);
    expect(find.byKey(const Key('completed-call-top-new-call')), findsNothing);
    await tester.tap(find.byKey(const Key('call-load-new')));
    await pumpEvents(tester);
    await tester.pump();

    expect(scrollController.offset, 0);
    expect(
      find.byKey(const Key('completed-call-top-new-call')),
      findsOneWidget,
    );
    expect(
      tester
          .getTopLeft(find.byKey(const Key('completed-call-top-new-call')))
          .dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const Key('completed-call-top-call-0')))
            .dy,
      ),
    );
  });

  testWidgets('phone width fits timelines, keeps unit labels reachable and '
      'opens a full-width editor sheet', (tester) async {
    setSurface(tester, const Size(400, 844));
    final entry = makeEntryJson(
      path: 'phone-call',
      startMs: 1000,
      lengthMs: 5000,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{'src': 123, 'pos': 0},
        <String, dynamic>{'src': 291, 'pos': 1.75},
        <String, dynamic>{'src': 657, 'pos': 3.25},
      ],
      talkgroupTag: 'Dispatch',
    );
    final harness = await pumpLiveRecent(
      tester,
      history: <Map<String, dynamic>>[entry],
    );

    expect(find.byKey(const Key('completed-call-phone-call')), findsOneWidget);
    expect(
      find.byKey(const Key('call-unit-row-phone-call-123')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('call-unit-row-phone-call-291')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('call-unit-row-phone-call-657')),
      findsOneWidget,
    );
    final axisRect = tester.getRect(
      find.byKey(const Key('call-timeline-axis-phone-call')),
    );
    expect(axisRect.left, greaterThanOrEqualTo(0));
    expect(axisRect.right, lessThanOrEqualTo(400));
    expect(axisRect.width, greaterThan(0));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('call-unit-row-phone-call-123')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unit-editor-sheet')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('unit-editor-sheet'))).width,
      400,
    );
    expect(harness.controller.canStartEdit, isTrue);
  });
}
