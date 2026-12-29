import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/calls.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';

Map<String, dynamic> readFixture(String name) {
  final source = File('test/fixtures/$name').readAsStringSync();
  return jsonDecode(source) as Map<String, dynamic>;
}

List<CallEntry> historyEntries() {
  final history = readFixture('greeting-history.json');
  return (history['entries'] as List)
      .map((entry) => CallEntry.fromJson(entry as Map<String, dynamic>))
      .toList();
}

CallEntry makeEntry({
  required String path,
  int startMs = 0,
  int? callNum,
  String? transmissionId,
  bool audio = true,
  int? talkgroupId,
  String talkgroupTag = '',
  List<CallSource> sources = const <CallSource>[],
}) {
  return CallEntry(
    path: path,
    audioAvailable: audio,
    record: CallRecord(
      callNum: callNum,
      transmissionId: transmissionId,
      systemId: 7,
      shortName: 'test',
      startTimeMs: startMs,
      callLengthMs: 1000,
      talkgroupId: talkgroupId,
      talkgroupTag: talkgroupTag,
      srcList: sources,
    ),
  );
}

void main() {
  group('call records', () {
    test('parses greeting history, fields and availability flags', () {
      final entries = historyEntries();
      expect(entries, hasLength(3));

      final jsonOnly = entries.first;
      expect(jsonOnly.path, 'test/2026/12/28/102-1798464335_851037500');
      expect(jsonOnly.audioAvailable, isFalse);
      expect(jsonOnly.jsonAvailable, isTrue);
      expect(jsonOnly.record.srcList, isEmpty);
      expect(jsonOnly.record.callNum, 3);
      expect(jsonOnly.record.systemId, 7);
      expect(jsonOnly.record.talkgroupId, 102);
      expect(jsonOnly.record.lengthMs, 4000);

      final duplicate = entries[1];
      expect(duplicate.audioAvailable, isTrue);
      expect(duplicate.record.transmissionId, 'test-101-7187-1798463735000');
      expect(duplicate.record.srcList, hasLength(3));
      expect(duplicate.record.srcList.first.src, 7187);
      expect(duplicate.record.srcList.first.signalSystem, 'MDC1200');
      expect(duplicate.record.srcList.first.tagOta, 'OTA 7187');
      expect(duplicate.record.srcList[1].posSeconds, 1.75);
      expect(duplicate.record.srcList[2].src, 7187);
      expect(duplicate.record.srcList[2].emergency, isTrue);
      expect(duplicate.record.srcList[2].posSeconds, 3.25);
    });

    test('length uses call_length_ms, then call_length, then stop span', () {
      expect(
        CallRecord.fromJson(<String, dynamic>{
          'call_length_ms': 4321,
          'call_length': 9,
          'start_time_ms': 1000,
          'stop_time_ms': 2000,
        }).lengthMs,
        4321,
      );
      expect(
        CallRecord.fromJson(<String, dynamic>{
          'call_length_ms': 0,
          'call_length': 5,
          'start_time_ms': 1000,
          'stop_time_ms': 9000,
        }).lengthMs,
        5000,
      );
      expect(
        CallRecord.fromJson(<String, dynamic>{
          'start_time_ms': 1000,
          'stop_time_ms': 3500,
        }).lengthMs,
        2500,
      );
      expect(
        CallRecord.fromJson(<String, dynamic>{
          'call_length_ms': 0,
          'call_length': 0,
          'start_time_ms': 1000,
          'stop_time_ms': 1000,
        }).lengthMs,
        0,
      );
      expect(CallRecord.fromJson(<String, dynamic>{}).lengthMs, 0);
    });

    test('sort is newest first, then path', () {
      final entries = <CallEntry>[
        makeEntry(path: 'c', startMs: 1000),
        makeEntry(path: 'a', startMs: 2000),
        makeEntry(path: 'b', startMs: 2000),
      ];
      entries.sort(compareCallsNewestFirst);
      expect(entries.map((entry) => entry.path).toList(), <String>[
        'a',
        'b',
        'c',
      ]);
    });
  });

  group('pagination', () {
    List<CallEntry> history(int count) {
      return <CallEntry>[
        for (var index = 0; index < count; index += 1)
          makeEntry(path: 'call-$index', startMs: 100000 - index),
      ];
    }

    test('starts with the newest 100 and reveals remaining history', () {
      final state = CallsState.fromGreeting(
        history(250),
        nextCursor: 'cursor-1',
      );
      expect(state.completed.visible, hasLength(100));
      expect(state.completed.historyQueue, hasLength(150));
      expect(state.completed.cursor, 'cursor-1');
      expect(state.completed.hasMore, isTrue);
      expect(state.completed.queryCursor, isNull);

      final second = state.revealOlderHistory();
      expect(second.completed.visible, hasLength(200));
      expect(second.completed.historyQueue, hasLength(50));

      final third = second.revealOlderHistory();
      expect(third.completed.visible, hasLength(250));
      expect(third.completed.historyQueue, isEmpty);
      expect(third.completed.queryCursor, 'cursor-1');
    });

    test('queries the history cursor after history is exhausted', () {
      final state = CallsState.fromGreeting(
        history(100),
        nextCursor: 'cursor-1',
        pageSize: 100,
      );
      expect(state.completed.queryCursor, 'cursor-1');

      final loading = state.beginOlderQuery();
      expect(loading.completed.loadingOlder, isTrue);
      expect(loading.completed.queryCursor, isNull);
      expect(loading.completed.canLoadOlder, isFalse);

      final page = loading.applyOlderPage(
        entries: <CallEntry>[
          makeEntry(path: 'old-1', startMs: 10),
          makeEntry(path: 'call-0', startMs: 100000),
        ],
        next: 'cursor-2',
      );
      expect(page.completed.visible, hasLength(101));
      expect(page.completed.cursor, 'cursor-2');
      expect(page.completed.loadingOlder, isFalse);
      expect(page.completed.olderError, isNull);
      expect(
        page.completed.visible.map((entry) => entry.path).toSet(),
        contains('old-1'),
      );
    });

    test('query error leaves the list and cursor intact', () {
      final state = CallsState.fromGreeting(
        history(100),
        nextCursor: 'cursor-1',
      ).beginOlderQuery();
      final failed = state.applyOlderPage(error: 'the call store is off');
      expect(failed.completed.visible, hasLength(100));
      expect(failed.completed.cursor, 'cursor-1');
      expect(failed.completed.loadingOlder, isFalse);
      expect(failed.completed.olderError, 'the call store is off');
      expect(failed.completed.queryCursor, 'cursor-1');
    });
  });

  group('pending calls, cap and filtering', () {
    test('concluded calls stay pending until Load new calls merges them', () {
      final greeting = CallsState.fromGreeting(<CallEntry>[
        makeEntry(path: 'existing', startMs: 1000),
      ]);
      final first = makeEntry(path: 'new-1', startMs: 3000);
      final second = makeEntry(path: 'new-2', startMs: 2000);

      var state = greeting.applyConcluded(first).applyConcluded(second);
      expect(state.completed.visible.map((entry) => entry.path), <String>[
        'existing',
      ]);
      expect(state.completed.pending.map((entry) => entry.path), <String>[
        'new-1',
        'new-2',
      ]);

      // Repeating a pending call does not duplicate it.
      state = state.applyConcluded(first);
      expect(state.completed.pending, hasLength(2));

      state = state.loadNewCalls();
      expect(state.completed.pending, isEmpty);
      expect(state.completed.visible.map((entry) => entry.path), <String>[
        'new-1',
        'new-2',
        'existing',
      ]);
    });

    test('load new calls trims the visible list to 100 newest unless the '
        'user requested older calls', () {
      final history = <CallEntry>[
        for (var index = 0; index < 100; index += 1)
          makeEntry(path: 'call-$index', startMs: 100000 - index),
      ];
      var state = CallsState.fromGreeting(history, nextCursor: 'cursor-1');
      state = state.applyConcluded(
        makeEntry(path: 'live-new', startMs: 200000),
      );
      state = state.loadNewCalls();

      expect(state.completed.visible, hasLength(100));
      expect(state.completed.visible.first.path, 'live-new');
      expect(
        state.completed.visible.map((entry) => entry.path),
        isNot(contains('call-99')),
      );
      expect(
        state.completed.historyQueue.map((entry) => entry.path),
        contains('call-99'),
      );
      expect(state.completed.requestedMoreCalls, isFalse);

      // Loading older explicitly allows the list to exceed 100 thereafter.
      state = state.revealOlderHistory();
      expect(state.completed.requestedMoreCalls, isTrue);
      expect(state.completed.visible, hasLength(101));
      state = state.applyConcluded(
        makeEntry(path: 'live-newer', startMs: 300000),
      );
      state = state.loadNewCalls();
      expect(state.completed.visible, hasLength(102));
      expect(state.completed.visible.first.path, 'live-newer');
    });

    test(
      'displaced calls remain revealable and reset clears pending state',
      () {
        final history = <CallEntry>[
          for (var index = 0; index < 100; index += 1)
            makeEntry(path: 'call-$index', startMs: 100000 - index),
        ];
        var state = CallsState.fromGreeting(history);
        state = state.applyConcluded(
          makeEntry(path: 'overflow', startMs: 200000),
        );
        state = state.loadNewCalls();
        state = state.revealOlderHistory();
        expect(
          state.completed.visible.map((entry) => entry.path),
          contains('call-99'),
        );

        state = state.applyConcluded(
          makeEntry(path: 'after-reset', startMs: 300000),
        );
        final fresh = state.resetForGreeting();
        expect(fresh.completed.pending, isEmpty);
        expect(fresh.completed.visible, isEmpty);
        expect(fresh.completed.requestedMoreCalls, isFalse);
      },
    );

    test('avoid filtering removes matches from visible, pending and queue', () {
      final history = <CallEntry>[
        makeEntry(path: 'tg-101-old', startMs: 1000, talkgroupId: 101),
        for (var index = 0; index < 100; index += 1)
          makeEntry(
            path: 'tg-102-$index',
            startMs: 100000 - index,
            talkgroupId: 102,
          ),
      ];
      var state = CallsState.fromGreeting(history);
      state = state.applyConcluded(
        makeEntry(path: 'tg-101-pending', startMs: 200000, talkgroupId: 101),
      );
      state = state.filterOutCalls((entry) => entry.record.talkgroupId == 101);
      expect(
        state.completed.visible.any((entry) => entry.record.talkgroupId == 101),
        isFalse,
      );
      expect(state.completed.pending, isEmpty);
      expect(
        state.completed.historyQueue.any(
          (entry) => entry.record.talkgroupId == 101,
        ),
        isFalse,
      );
    });
  });

  group('active and concluded calls', () {
    final directory = SystemDirectory.empty
        .withConfig(<String, dynamic>{
          'systems': <Map<String, dynamic>>[
            <String, dynamic>{'id': 7, 'shortName': 'test'},
          ],
        })
        .withStatus(<String, dynamic>{
          'systemNames': <String>['test'],
          'systemIds': <int>[7],
        });

    Map<String, dynamic> statusMessage(List<Map<String, dynamic>> calls) {
      return <String, dynamic>{
        'type': 'status',
        'status': <String, dynamic>{'nowS': 100, 'calls': calls},
      };
    }

    test('keeps recording calls and drops monitoring calls', () {
      final state = CallsState().applyStatusMessage(
        statusMessage(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': 10,
            'system': 0,
            'system_id': 7,
            'short_name': 'test',
            'talkgroup': 101,
            'alphaTag': 'Dispatch',
            'startS': 12.5,
            'state': 'recording',
            'sources': <int>[7187, 1795],
          },
          <String, dynamic>{
            'id': 11,
            'system': 0,
            'talkgroup': 102,
            'startS': 13,
            'state': 'monitoring',
            'reason': 'encrypted',
            'sources': <int>[3002],
          },
        ]),
        directory,
      );

      expect(state.active, hasLength(1));
      final call = state.active.single;
      expect(call.callId, 10);
      expect(call.systemId, 7);
      expect(call.talkgroupTag, 'Dispatch');
      expect(call.startS, 12.5);
      expect(call.sources, <int>[7187, 1795]);
      expect(call.isRecording, isTrue);
    });

    test('concluded replaces its active call and buffers once by path', () {
      var state = CallsState().applyStatusMessage(
        statusMessage(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': 2,
            'system': 0,
            'transmission_id': 'test-101-7187-1798463735000',
            'state': 'recording',
            'startS': 5,
            'sources': <int>[7187],
          },
        ]),
        directory,
      );
      expect(state.active, hasLength(1));

      final entry = historyEntries()[1];
      state = state.applyConcluded(entry);
      expect(state.active, isEmpty);
      expect(state.completed.visible, isEmpty);
      expect(state.completed.pending, hasLength(1));
      expect(state.completed.pending.single.path, entry.path);

      // Loading new calls merges the pending row into the visible list.
      state = state.loadNewCalls();
      expect(state.completed.pending, isEmpty);
      expect(state.completed.visible, hasLength(1));
      expect(state.completed.visible.single.path, entry.path);

      // A repeated conclusion of the same path stays one entry.
      state = state.applyConcluded(entry);
      expect(state.completed.pending, isEmpty);
      expect(state.completed.visible, hasLength(1));

      // Stale status snapshots containing the concluded call do not revive it.
      state = state.applyStatusMessage(
        statusMessage(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': 2,
            'system': 0,
            'transmission_id': 'test-101-7187-1798463735000',
            'state': 'recording',
            'startS': 5,
          },
        ]),
        directory,
      );
      expect(state.active, isEmpty);
    });

    test('new greeting resets call state', () {
      final state = CallsState.fromGreeting(
        historyEntries(),
        nextCursor: 'cursor-1',
      );
      final fresh = state.resetForGreeting();
      expect(fresh.completed.visible, isEmpty);
      expect(fresh.completed.cursor, isNull);
      expect(fresh.active, isEmpty);
    });
  });
}
