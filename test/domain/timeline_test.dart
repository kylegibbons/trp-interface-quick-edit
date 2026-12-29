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
}
