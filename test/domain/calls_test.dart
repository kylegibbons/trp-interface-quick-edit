import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/calls.dart';
import 'package:trp_quick_edit/domain/talkgroups.dart';
import 'package:trp_quick_edit/domain/unit_catalogue.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';

import '../support/test_catalogue.dart';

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

  group('clear calls', () {
    test('clears visible, queue, cursor and older error but keeps pending', () {
      final pending = makeEntry(path: 'pending', startMs: 5000);
      final completed = CompletedCalls(
        visible: <CallEntry>[makeEntry(path: 'visible', startMs: 4000)],
        pending: <CallEntry>[pending],
        historyQueue: <CallEntry>[makeEntry(path: 'queued', startMs: 1000)],
        cursor: 'cursor-1',
        loadingOlder: true,
        olderError: 'older failed',
        requestedMoreCalls: true,
      );

      final cleared = completed.clear();
      expect(cleared.visible, isEmpty);
      expect(cleared.historyQueue, isEmpty);
      expect(cleared.cursor, isNull);
      expect(cleared.loadingOlder, isFalse);
      expect(cleared.olderError, isNull);
      expect(cleared.requestedMoreCalls, isFalse);
      expect(cleared.pending.map((entry) => entry.path), <String>['pending']);
    });

    test(
      'CallsState.clearCalls keeps pending, active, dropped and concluded',
      () {
        final state =
            CallsState.fromGreeting(
                  <CallEntry>[
                    makeEntry(path: 'visible', startMs: 2000),
                    makeEntry(path: 'queued', startMs: 1000),
                  ],
                  nextCursor: 'cursor-1',
                  dropped: const <DroppedCall>[
                    DroppedCall(callNum: 9, talkgroupId: 101),
                  ],
                )
                .applyConcluded(
                  makeEntry(path: 'pending', callNum: 5, startMs: 3000),
                )
                .beginOlderQuery()
                .applyOlderPage(error: 'store off');

        final cleared = state.clearCalls();
        expect(cleared.completed.visible, isEmpty);
        expect(cleared.completed.historyQueue, isEmpty);
        expect(cleared.completed.cursor, isNull);
        expect(cleared.completed.olderError, isNull);
        expect(cleared.completed.loadingOlder, isFalse);
        expect(cleared.completed.requestedMoreCalls, isFalse);
        expect(cleared.completed.pending.map((entry) => entry.path), <String>[
          'pending',
        ]);
        expect(cleared.dropped, hasLength(1));
        expect(cleared.active, isEmpty);
      },
    );
  });

  group('talkgroup labels and named calls', () {
    test('call label prefers tag, then catalogue name, then numeric id', () {
      final catalogue = buildTestCatalogue();

      final tagged = CallEntry(
        path: 'tagged',
        record: const CallRecord(
          systemId: 7,
          shortName: 'test',
          startTimeMs: 1000,
          talkgroupId: 101,
          talkgroupTag: '  Dispatch  ',
        ),
      );
      expect(talkgroupLabelForCall(tagged, catalogue), 'Dispatch');

      final catalogueOnly = CallEntry(
        path: 'catalogue-only',
        record: const CallRecord(
          systemId: 7,
          shortName: 'test',
          startTimeMs: 1000,
          talkgroupId: 102,
        ),
      );
      expect(talkgroupLabelForCall(catalogueOnly, catalogue), 'Ops');

      final idOnly = CallEntry(
        path: 'id-only',
        record: const CallRecord(
          systemId: 7,
          shortName: 'test',
          startTimeMs: 1000,
          talkgroupId: 999,
        ),
      );
      expect(talkgroupLabelForCall(idOnly, catalogue), 'Talkgroup 999');

      const unknown = CallEntry(
        path: 'unknown',
        record: CallRecord(systemId: 7, shortName: 'test', startTimeMs: 1000),
      );
      expect(talkgroupLabelForCall(unknown, catalogue), 'Unknown talkgroup');

      final unknownSystem = CallEntry(
        path: 'unknown-system',
        record: const CallRecord(
          shortName: 'missing',
          startTimeMs: 1000,
          talkgroupId: 102,
        ),
      );
      expect(talkgroupLabelForCall(unknownSystem, catalogue), 'Talkgroup 102');
    });

    test(
      'analog/conventional call without talkgroup_tag uses catalogue name',
      () {
        var catalogue = UnitCatalogue.empty.withSystems(
          SystemDirectory.empty.withConfig(<String, dynamic>{
            'conventional': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 9,
                'shortName': 'conv',
                'name': 'Conventional',
              },
            ],
          }),
        );
        catalogue = catalogue.withTalkgroups(9, const <int, String>{
          42: 'Analog Fire',
        });

        final entry = CallEntry.fromJson(<String, dynamic>{
          'path': 'conv/analog-1',
          'record': <String, dynamic>{
            'call_num': 1,
            'transmission_id': 'conv-42-1',
            'short_name': 'conv',
            'start_time_ms': 1000,
            'stop_time_ms': 3000,
            'call_length_ms': 2000,
            'talkgroup': 42,
            'srcList': <Map<String, dynamic>>[
              <String, dynamic>{'src': 123, 'pos': 0},
            ],
          },
        });

        expect(entry.record.talkgroupTag, isEmpty);
        expect(talkgroupLabelForCall(entry, catalogue), 'Analog Fire');
        expect(
          talkgroupKeyForCall(entry, catalogue.systems),
          const TalkgroupKey(9, 42),
        );
      },
    );

    test('frequency-like analog tags defer to the catalogue name', () {
      final catalogue = buildTestCatalogue();
      for (final tag in <String>['851.0375', '851037500', '851037 kHz']) {
        final entry = CallEntry(
          path: 'analog-$tag',
          record: CallRecord(
            systemId: 7,
            shortName: 'test',
            startTimeMs: 1000,
            talkgroupId: 101,
            talkgroupTag: tag,
          ),
        );
        expect(talkgroupLabelForCall(entry, catalogue), 'Fire Dispatch');
      }
      const named = CallEntry(
        path: 'named',
        record: CallRecord(
          systemId: 7,
          shortName: 'test',
          startTimeMs: 1000,
          talkgroupId: 101,
          talkgroupTag: 'Dispatch',
        ),
      );
      expect(talkgroupLabelForCall(named, catalogue), 'Dispatch');
    });

    test('analog frequency-derived ids resolve catalogue name variants', () {
      var catalogue = UnitCatalogue.empty.withSystems(
        SystemDirectory.empty.withConfig(<String, dynamic>{
          'conventional': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 9,
              'shortName': 'conv',
              'name': 'Conventional',
            },
          ],
        }),
      );
      catalogue = catalogue.withTalkgroups(9, const <int, String>{
        154325000: 'Analog Fire',
      });
      expect(
        talkgroupLabelForKey(catalogue, const TalkgroupKey(9, 154325)),
        'Analog Fire',
      );
      expect(
        systemLabelForKey(catalogue, const TalkgroupKey(9, 154325)),
        'conv',
      );

      var baseKeyCatalogue = catalogue.withTalkgroups(9, const <int, String>{
        154325: 'Analog Base',
      });
      expect(
        talkgroupLabelForKey(baseKeyCatalogue, const TalkgroupKey(9, 1543251)),
        'Analog Base',
      );
    });

    test(
      'catalogue key helpers update with catalogue changes and fallbacks',
      () {
        var catalogue = buildTestCatalogue();
        const known = TalkgroupKey(7, 101);
        expect(talkgroupLabelForKey(catalogue, known), 'Fire Dispatch');
        expect(systemLabelForKey(catalogue, known), 'test');

        catalogue = catalogue.withTalkgroupsMessage(<String, dynamic>{
          'type': 'talkgroups',
          'system': 'test',
          'talkgroups': <Map<String, dynamic>>[
            <String, dynamic>{'number': 101, 'alphaTag': 'Fire Ops'},
          ],
        });
        expect(talkgroupLabelForKey(catalogue, known), 'Fire Ops');

        expect(
          talkgroupLabelForKey(catalogue, const TalkgroupKey(7, 999)),
          'Talkgroup 999',
        );
        expect(
          systemLabelForKey(catalogue, const TalkgroupKey(99, 101)),
          'System 99',
        );
      },
    );

    test(
      'named-call classification requires explicit names on known systems',
      () {
        final catalogue = buildTestCatalogue().withAlias(7, 55, 'OTA 55');

        CallEntry entryWithSources(
          List<int> units, {
          int? systemId = 7,
          String? shortName = 'test',
        }) {
          return CallEntry(
            path: 'call-${units.join('-')}',
            record: CallRecord(
              systemId: systemId,
              shortName: shortName,
              startTimeMs: 1000,
              talkgroupId: 101,
              srcList: <CallSource>[
                for (final unit in units) CallSource(src: unit),
              ],
            ),
          );
        }

        expect(
          isCallAllExplicitlyNamed(entryWithSources(<int>[123]), catalogue),
          isTrue,
        );
        expect(
          isCallAllExplicitlyNamed(
            entryWithSources(<int>[123, 291]),
            catalogue,
          ),
          isTrue,
        );
        // Pattern/inherited and OTA-only names do not count.
        expect(
          isCallAllExplicitlyNamed(entryWithSources(<int>[657]), catalogue),
          isFalse,
        );
        expect(
          isCallAllExplicitlyNamed(entryWithSources(<int>[55]), catalogue),
          isFalse,
        );
        // Mixed explicit and inherited sources do not count.
        expect(
          isCallAllExplicitlyNamed(
            entryWithSources(<int>[123, 657]),
            catalogue,
          ),
          isFalse,
        );
        // Unknown system.
        expect(
          isCallAllExplicitlyNamed(
            entryWithSources(<int>[123], systemId: null, shortName: 'missing'),
            catalogue,
          ),
          isFalse,
        );
        expect(
          isCallAllExplicitlyNamed(
            entryWithSources(<int>[123], systemId: 99),
            catalogue,
          ),
          isFalse,
        );
        // Empty sources.
        expect(
          isCallAllExplicitlyNamed(entryWithSources(<int>[]), catalogue),
          isFalse,
        );
      },
    );
  });
}
