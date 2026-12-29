import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/calls.dart';
import 'package:trp_quick_edit/domain/timeline.dart';

Map<String, dynamic> readFixture(String name) {
  final source = File('test/fixtures/$name').readAsStringSync();
  return jsonDecode(source) as Map<String, dynamic>;
}

void main() {
  test('layouts fixture call with repeated talker blocks', () {
    final history = readFixture('greeting-history.json');
    final entry = CallEntry.fromJson(
      (history['entries'] as List)[1] as Map<String, dynamic>,
    );
    final timeline = layoutCallTimeline(entry.record);

    expect(timeline.lengthMs, 5000);
    expect(timeline.blocks, hasLength(3));
    expect(timeline.blocks.map((block) => block.unit).toList(), <int>[
      7187,
      1795,
      7187,
    ]);
    expect(timeline.blocks[0].startMs, 0);
    expect(timeline.blocks[0].endMs, 1750);
    expect(timeline.blocks[1].startMs, 1750);
    expect(timeline.blocks[1].endMs, 3250);
    expect(timeline.blocks[2].startMs, 3250);
    expect(timeline.blocks[2].endMs, 5000);

    expect(timeline.unitRows, hasLength(2));
    expect(timeline.unitRows[0].unit, 7187);
    expect(timeline.unitRows[0].blocks, hasLength(2));
    expect(timeline.unitRows[0].blocks[0].index, 0);
    expect(timeline.unitRows[0].blocks[1].index, 2);
    expect(timeline.unitRows[1].unit, 1795);
    expect(timeline.unitRows[1].blocks.single.index, 1);
  });

  test('empty srcList keeps the call length with no blocks', () {
    final timeline = layoutTimeline(lengthMs: 4000, sources: const []);
    expect(timeline.lengthMs, 4000);
    expect(timeline.blocks, isEmpty);
    expect(timeline.unitRows, isEmpty);
    expect(timeline.isEmpty, isTrue);
  });

  test('zero length calls lay out safely with no blocks', () {
    final timeline = layoutTimeline(
      lengthMs: 0,
      sources: const <CallSource>[CallSource(src: 1, posSeconds: 0)],
    );
    expect(timeline.lengthMs, 0);
    expect(timeline.blocks, isEmpty);
    expect(timeline.unitRows, isEmpty);
  });

  test('clamps block ends and skips out-of-range or reversed blocks', () {
    final timeline = layoutTimeline(
      lengthMs: 5000,
      sources: const <CallSource>[
        CallSource(src: 1, posSeconds: -1),
        CallSource(src: 2, posSeconds: 2),
        CallSource(src: 3, posSeconds: 1),
        CallSource(src: 4, posSeconds: 7),
      ],
    );

    // -1..2 clamps to 0..2000; 2..1 is reversed and skipped; 1..7 clamps
    // to 1000..5000; 7..end is outside and skipped.
    expect(timeline.blocks.map((block) => block.unit).toList(), <int>[1, 3]);
    expect(timeline.blocks[0].startMs, 0);
    expect(timeline.blocks[0].endMs, 2000);
    expect(timeline.blocks[1].startMs, 1000);
    expect(timeline.blocks[1].endMs, 5000);
  });

  test('seek math maps click fractions to clamped timeline seconds', () {
    expect(seekSecondsForTimelineFraction(5000, 0), 0);
    expect(seekSecondsForTimelineFraction(5000, 0.25), 1.25);
    expect(seekSecondsForTimelineFraction(5000, 0.5), 2.5);
    expect(seekSecondsForTimelineFraction(5000, 1), 5);
    expect(seekSecondsForTimelineFraction(5000, -1), 0);
    expect(seekSecondsForTimelineFraction(5000, 2), 5);
    expect(seekSecondsForTimelineFraction(0, 0.5), 0);
    expect(seekSecondsForTimelineFraction(double.nan, 0.5), 0);

    expect(timelineFractionForSeconds(0, 5000), 0);
    expect(timelineFractionForSeconds(1.25, 5000), 0.25);
    expect(timelineFractionForSeconds(5, 5000), 1);
    expect(timelineFractionForSeconds(9, 5000), 1);
    expect(timelineFractionForSeconds(-1, 5000), 0);
    expect(timelineFractionForSeconds(1, 0), 0);
  });

  test('uses call length fallback from call_length when ms is absent', () {
    final record = CallRecord.fromJson(<String, dynamic>{
      'start_time_ms': 1000,
      'call_length': 3,
      'srcList': <Map<String, dynamic>>[
        <String, dynamic>{'src': 5, 'pos': 0},
      ],
    });
    final timeline = layoutCallTimeline(record);
    expect(timeline.lengthMs, 3000);
    expect(timeline.blocks.single.startMs, 0);
    expect(timeline.blocks.single.endMs, 3000);
  });

  group('timeline ticks and snapping', () {
    CallTimeline timelineWithBlocks(
      double lengthMs,
      List<({double start, double end})> blocks,
    ) {
      return CallTimeline(
        lengthMs: lengthMs,
        blocks: <TimelineBlock>[
          for (var index = 0; index < blocks.length; index += 1)
            TimelineBlock(
              index: index,
              unit: index + 1,
              startMs: blocks[index].start,
              endMs: blocks[index].end,
              source: const CallSource(src: 1),
            ),
        ],
        unitRows: const <TimelineUnitRow>[],
      );
    }

    test('exposes unique sorted clamped transmission starts', () {
      final timeline = timelineWithBlocks(1000, <({double start, double end})>[
        (start: 750, end: 800),
        (start: 0, end: 100),
        (start: 500, end: 500),
        (start: 750, end: 900),
        (start: -50, end: 200),
        (start: 1200, end: 1300),
      ]);

      expect(transmissionStartFractions(timeline), <double>[0, 0.75, 1]);
      expect(transmissionStartPositions(timeline, 200), <double>[0, 150, 200]);
    });

    test('includes first and last block starts', () {
      final timeline = timelineWithBlocks(1000, <({double start, double end})>[
        (start: 0, end: 250),
        (start: 900, end: 1000),
      ]);
      expect(transmissionStartFractions(timeline), <double>[0, 0.9]);
    });

    test('snaps fractions within threshold and breaks ties earlier', () {
      final timeline = timelineWithBlocks(1000, <({double start, double end})>[
        (start: 0, end: 200),
        (start: 500, end: 700),
        (start: 1000, end: 1100),
      ]);

      expect(snapTimelineFraction(timeline, 0.4, threshold: 0.1), 0.5);
      expect(snapTimelineFraction(timeline, 0.39, threshold: 0.1), 0.39);
      // Equidistant between 0 and 0.5 prefers the earlier tick.
      expect(snapTimelineFraction(timeline, 0.25), 0);
      // Equidistant between 0.5 and 1 prefers the earlier tick.
      expect(snapTimelineFraction(timeline, 0.75), 0.5);
    });

    test('snaps pixel offsets within threshold and ignores tiny moves', () {
      final timeline = timelineWithBlocks(1000, <({double start, double end})>[
        (start: 0, end: 200),
        (start: 500, end: 700),
      ]);

      expect(snapTimelinePosition(timeline, 42, 100, threshold: 8), 0.5);
      expect(snapTimelinePosition(timeline, 41.9, 100, threshold: 8), 0.419);
      expect(snapTimelinePosition(timeline, 25, 100, threshold: 8), 0.25);
      // Equidistant within the threshold prefers the earlier tick.
      expect(snapTimelinePosition(timeline, 25, 100, threshold: 30), 0);
    });

    test('no-tick timelines keep the pointer fraction', () {
      final empty = layoutTimeline(lengthMs: 0, sources: const []);
      expect(transmissionStartFractions(empty), isEmpty);
      expect(transmissionStartPositions(empty, 100), isEmpty);
      expect(transmissionTickFractions(empty), isEmpty);
      expect(transmissionTickPositions(empty, 100), isEmpty);
      expect(snapTimelineFraction(empty, 0.4), 0.4);
      expect(snapTimelinePosition(empty, 40, 100), 0.4);

      final noBlocks = layoutTimeline(lengthMs: 3000, sources: const []);
      expect(transmissionStartFractions(noBlocks), isEmpty);
      expect(snapTimelineFraction(noBlocks, 0.4, threshold: 1), 0.4);
    });

    test('first radio within one second snaps to the beginning without '
        'a tick mark', () {
      final timeline = timelineWithBlocks(4000, <({double start, double end})>[
        (start: 500, end: 2000),
        (start: 2000, end: 4000),
      ]);

      expect(transmissionStartFractions(timeline), <double>[0, 0.5]);
      expect(transmissionStartPositions(timeline, 400), <double>[0, 200]);
      expect(transmissionTickFractions(timeline), <double>[0.5]);
      expect(transmissionTickPositions(timeline, 400), <double>[200]);
      expect(snapTimelinePosition(timeline, 4, 400, threshold: 8), 0);
      expect(snapTimelinePosition(timeline, 196, 400, threshold: 8), 0.5);
      // The original 500 ms start is no longer a snap target.
      expect(
        snapTimelinePosition(timeline, 50, 400, threshold: 8),
        closeTo(0.125, 1e-9),
      );
    });

    test('first radio boundary is one second from the call start', () {
      final atBoundary = timelineWithBlocks(
        4000,
        <({double start, double end})>[
          (start: 1000, end: 2000),
          (start: 2000, end: 4000),
        ],
      );
      expect(transmissionStartFractions(atBoundary), <double>[0, 0.5]);
      expect(transmissionTickFractions(atBoundary), <double>[0.5]);

      final pastBoundary = timelineWithBlocks(
        4000,
        <({double start, double end})>[
          (start: 1001, end: 2000),
          (start: 2000, end: 4000),
        ],
      );
      expect(transmissionStartFractions(pastBoundary), <double>[
        1001 / 4000,
        0.5,
      ]);
      expect(transmissionTickFractions(pastBoundary), <double>[
        1001 / 4000,
        0.5,
      ]);
      expect(snapTimelinePosition(pastBoundary, 4, 400, threshold: 8), 0.01);
    });
  });
}
