import 'calls.dart';

/// One transmission block positioned within a call's audio timeline.
class TimelineBlock {
  const TimelineBlock({
    required this.index,
    required this.unit,
    required this.startMs,
    required this.endMs,
    required this.source,
  });

  final int index;
  final int unit;
  final double startMs;
  final double endMs;
  final CallSource source;

  double get durationMs => endMs - startMs;
}

/// All blocks belonging to one unit, in recorded order.
class TimelineUnitRow {
  const TimelineUnitRow({required this.unit, required this.blocks});

  final int unit;
  final List<TimelineBlock> blocks;
}

/// Complete timeline layout for a completed call.
class CallTimeline {
  const CallTimeline({
    required this.lengthMs,
    required this.blocks,
    required this.unitRows,
  });

  final double lengthMs;
  final List<TimelineBlock> blocks;
  final List<TimelineUnitRow> unitRows;

  bool get isEmpty => blocks.isEmpty;
}

/// Lays out `srcList` entries as start-to-next-start blocks.
///
/// Each entry runs from its `pos` to the next entry's `pos`, or the call end
/// for the last entry. Both ends are clamped to `[0, lengthMs]`; blocks that
/// fall outside or have zero length are skipped. Repeated talkers stay as
/// separate blocks in the same unit row.
CallTimeline layoutTimeline({
  required num lengthMs,
  required List<CallSource> sources,
}) {
  final safeLength = lengthMs.isFinite && lengthMs > 0
      ? lengthMs.toDouble()
      : 0.0;
  if (sources.isEmpty || safeLength == 0) {
    return CallTimeline(
      lengthMs: safeLength,
      blocks: const <TimelineBlock>[],
      unitRows: const <TimelineUnitRow>[],
    );
  }

  final blocks = <TimelineBlock>[];
  final rowsByUnit = <int, List<TimelineBlock>>{};
  final unitOrder = <int>[];

  for (var index = 0; index < sources.length; index += 1) {
    final source = sources[index];
    final start = _clamp(source.posSeconds * 1000, safeLength);
    final rawEnd = index + 1 < sources.length
        ? sources[index + 1].posSeconds * 1000
        : safeLength;
    final end = _clamp(rawEnd, safeLength);
    if (end <= start) {
      continue;
    }
    final block = TimelineBlock(
      index: index,
      unit: source.src,
      startMs: start,
      endMs: end,
      source: source,
    );
    blocks.add(block);
    final rowBlocks = rowsByUnit[source.src];
    if (rowBlocks == null) {
      rowsByUnit[source.src] = <TimelineBlock>[block];
      unitOrder.add(source.src);
    } else {
      rowBlocks.add(block);
    }
  }

  return CallTimeline(
    lengthMs: safeLength,
    blocks: List<TimelineBlock>.unmodifiable(blocks),
    unitRows: List<TimelineUnitRow>.unmodifiable(
      unitOrder.map(
        (unit) => TimelineUnitRow(
          unit: unit,
          blocks: List<TimelineBlock>.unmodifiable(rowsByUnit[unit]!),
        ),
      ),
    ),
  );
}

CallTimeline layoutCallTimeline(CallRecord record) {
  return layoutTimeline(lengthMs: record.lengthMs, sources: record.srcList);
}

const double _startMergeThresholdMs = 1000.0;

List<double> _rawTransmissionStartFractions(CallTimeline timeline) {
  final lengthMs = timeline.lengthMs;
  if (!lengthMs.isFinite || lengthMs <= 0) {
    return const <double>[];
  }
  final fractions = <double>[];
  final seen = <double>{};
  for (final block in timeline.blocks) {
    if (!block.durationMs.isFinite || block.durationMs <= 0) {
      continue;
    }
    if (!block.startMs.isFinite) {
      continue;
    }
    final fraction = _clamp(block.startMs, lengthMs) / lengthMs;
    if (seen.add(fraction)) {
      fractions.add(fraction);
    }
  }
  fractions.sort();
  return List<double>.unmodifiable(fractions);
}

bool _firstStartWithinThreshold(CallTimeline timeline, List<double> starts) {
  if (starts.isEmpty) {
    return false;
  }
  return starts.first * timeline.lengthMs <= _startMergeThresholdMs + 1e-9;
}

/// Unique transmission-start fractions in `[0, 1]`, used as snap targets.
///
/// Block starts are clamped to the timeline, and zero-length blocks or
/// duplicate starts are ignored. When the first transmission starts within
/// one second of the beginning of the call, it snaps to `0` instead.
List<double> transmissionStartFractions(CallTimeline timeline) {
  final starts = _rawTransmissionStartFractions(timeline);
  if (!_firstStartWithinThreshold(timeline, starts)) {
    return starts;
  }
  return List<double>.unmodifiable(<double>[0, ...starts.skip(1)]);
}

/// Transmission-start fractions converted to pixel positions along [width].
List<double> transmissionStartPositions(CallTimeline timeline, double width) {
  if (!width.isFinite || width <= 0) {
    return const <double>[];
  }
  return List<double>.unmodifiable(
    transmissionStartFractions(timeline).map((fraction) => fraction * width),
  );
}

/// Visible tick fractions for a timeline.
///
/// The first transmission is omitted when it starts within one second of the
/// call start; that snap target is already at the beginning of the timeline.
List<double> transmissionTickFractions(CallTimeline timeline) {
  final starts = _rawTransmissionStartFractions(timeline);
  if (!_firstStartWithinThreshold(timeline, starts)) {
    return starts;
  }
  return List<double>.unmodifiable(starts.skip(1));
}

/// Visible tick fractions converted to pixel positions along [width].
List<double> transmissionTickPositions(CallTimeline timeline, double width) {
  if (!width.isFinite || width <= 0) {
    return const <double>[];
  }
  return List<double>.unmodifiable(
    transmissionTickFractions(timeline).map((fraction) => fraction * width),
  );
}

/// Snaps [fraction] to the nearest transmission start within [threshold]
/// fraction units, preferring the earlier start on ties. Otherwise returns the
/// clamped pointer fraction.
double snapTimelineFraction(
  CallTimeline timeline,
  double fraction, {
  double threshold = double.infinity,
}) {
  final pointer = _clampFraction(fraction);
  if (threshold < 0) {
    return pointer;
  }
  final starts = transmissionStartFractions(timeline);
  if (starts.isEmpty) {
    return pointer;
  }
  var best = pointer;
  var bestDistance = double.infinity;
  for (final start in starts) {
    final distance = (start - pointer).abs();
    if (distance < bestDistance - _snapEpsilon) {
      bestDistance = distance;
      best = start;
    }
  }
  if (bestDistance <= threshold + _snapEpsilon) {
    return best;
  }
  return pointer;
}

/// Snaps a pointer [offset] along a timeline of [width] pixels to the nearest
/// transmission start within [threshold] pixels, preferring the earlier start
/// on ties. Returns the resulting fraction.
double snapTimelinePosition(
  CallTimeline timeline,
  double offset,
  double width, {
  double threshold = 8,
}) {
  if (!width.isFinite || width <= 0 || !offset.isFinite) {
    return 0;
  }
  final pointer = _clampFraction(offset / width);
  if (threshold < 0) {
    return pointer;
  }
  final starts = transmissionStartFractions(timeline);
  if (starts.isEmpty) {
    return pointer;
  }
  var best = pointer;
  var bestDistance = double.infinity;
  for (final start in starts) {
    final distance = (start - pointer).abs() * width;
    if (distance < bestDistance - _snapEpsilon) {
      bestDistance = distance;
      best = start;
    }
  }
  if (bestDistance <= threshold + _snapEpsilon) {
    return best;
  }
  return pointer;
}

const double _snapEpsilon = 1e-9;

double _clampFraction(double fraction) {
  if (!fraction.isFinite || fraction <= 0) {
    return 0;
  }
  if (fraction >= 1) {
    return 1;
  }
  return fraction;
}

/// Converts a click fraction along a call timeline into seek seconds.
///
/// Non-finite or out-of-range fractions clamp to the timeline, and a zero or
/// invalid length yields zero.
double seekSecondsForTimelineFraction(num lengthMs, double fraction) {
  if (!lengthMs.isFinite || lengthMs <= 0 || !fraction.isFinite) {
    return 0;
  }
  final clamped = fraction < 0 ? 0.0 : (fraction > 1 ? 1.0 : fraction);
  return clamped * lengthMs / 1000;
}

/// Playback position as a `[0, 1]` fraction of a call timeline.
double timelineFractionForSeconds(double seconds, num lengthMs) {
  if (!lengthMs.isFinite ||
      lengthMs <= 0 ||
      !seconds.isFinite ||
      seconds <= 0) {
    return 0;
  }
  final fraction = seconds * 1000 / lengthMs;
  return fraction > 1 ? 1 : fraction;
}

double _clamp(double value, double length) {
  if (!value.isFinite) {
    return 0;
  }
  if (value < 0) {
    return 0;
  }
  if (value > length) {
    return length;
  }
  return value;
}
