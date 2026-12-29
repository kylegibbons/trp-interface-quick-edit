import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app_controller.dart';
import '../../domain/call_format.dart';
import '../../domain/calls.dart';
import '../../domain/timeline.dart';
import '../../domain/unit_format.dart';
import '../../domain/unit_key.dart';

/// Shared playable and seekable timeline for one completed call.
///
/// Transmission blocks and the playback cursor use the full call length, and
/// seeks clamp to the call length. Setting [showPlaybackControls] adds
/// play/pause and playback time controls for compact uses such as expanded
/// unit details.
class CallTimelineView extends StatefulWidget {
  const CallTimelineView({
    super.key,
    required this.controller,
    required this.entry,
    this.onUnitTap,
    this.showPlaybackControls = false,
  });

  final AppController controller;
  final CallEntry entry;
  final ValueChanged<UnitKey>? onUnitTap;
  final bool showPlaybackControls;

  @override
  State<CallTimelineView> createState() => _CallTimelineViewState();
}

class _CallTimelineViewState extends State<CallTimelineView> {
  static const _frameInterval = Duration(milliseconds: 16);
  static const _frameSeconds = 0.016;

  Timer? _tickTimer;
  String? _smoothPath;
  bool _hasSmoothPosition = false;
  bool _isPlaying = false;
  double _lastReportedPosition = 0;
  double _displayPosition = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleControllerChanged);
    _syncSmoothPosition(forceReset: true);
  }

  @override
  void didUpdateWidget(covariant CallTimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _syncSmoothPosition(forceReset: true);
    } else if (oldWidget.entry.path != widget.entry.path) {
      _syncSmoothPosition(forceReset: true);
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    widget.controller.removeListener(_handleControllerChanged);
    super.dispose();
  }

  void _handleControllerChanged() {
    _syncSmoothPosition();
  }

  void _syncSmoothPosition({bool forceReset = false}) {
    final playback = widget.controller.playback;
    final path = widget.entry.path;
    final reported = playback.positionSeconds;
    final playing = playback.isPlayingPath(path);
    final wasPlaying = _isPlaying;
    _isPlaying = playing;
    if (forceReset || !_hasSmoothPosition || _smoothPath != path) {
      _smoothPath = path;
      _hasSmoothPosition = true;
      _lastReportedPosition = reported;
      _displayPosition = reported;
    } else if ((reported - _lastReportedPosition).abs() > 1e-9) {
      _lastReportedPosition = reported;
      _displayPosition = reported;
    } else if (!playing && wasPlaying) {
      _lastReportedPosition = reported;
      _displayPosition = reported;
    }
    if (playing && _tickTimer == null) {
      _tickTimer = Timer.periodic(_frameInterval, (_) => _handleTick());
    } else if (!playing && _tickTimer != null) {
      _tickTimer!.cancel();
      _tickTimer = null;
    }
  }

  void _handleTick() {
    if (!mounted ||
        !widget.controller.playback.isPlayingPath(widget.entry.path)) {
      return;
    }
    final playback = widget.controller.playback;
    final timeline = layoutCallTimeline(widget.entry.record);
    final lengthSeconds = timeline.lengthMs / 1000;
    final durationSeconds = playback.durationSeconds ?? lengthSeconds;
    final endSeconds = durationSeconds > 0 ? durationSeconds : lengthSeconds;
    var next = _displayPosition + _frameSeconds;
    if (endSeconds > 0 && next > endSeconds) {
      next = endSeconds;
    }
    if (next < 0) {
      next = 0;
    }
    if ((next - _displayPosition).abs() <= 1e-6) {
      return;
    }
    setState(() {
      _displayPosition = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final entry = widget.entry;
    final showPlaybackControls = widget.showPlaybackControls;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final path = entry.path;
        final timeline = layoutCallTimeline(entry.record);
        final playback = controller.playback;
        final active = playback.isActive(path);
        final lengthSeconds = timeline.lengthMs / 1000;
        final durationSeconds = playback.durationSeconds ?? lengthSeconds;
        final endSeconds = durationSeconds > 0
            ? durationSeconds
            : lengthSeconds;
        final displayPosition = _hasSmoothPosition && _smoothPath == path
            ? _displayPosition
            : playback.positionSeconds;
        final atEnd =
            active && endSeconds > 0 && displayPosition >= endSeconds - 0.001;
        final showPlaybackPosition = active && !atEnd;
        final cursorFraction = showPlaybackPosition
            ? timelineFractionForSeconds(displayPosition, timeline.lengthMs)
            : null;
        final systemId = entry.record.systemIdIn(controller.catalogue.systems);
        final endLabel = formatCallTime(lengthSeconds);
        final currentLabel = showPlaybackPosition
            ? formatCallTime(displayPosition)
            : null;

        return LayoutBuilder(
          builder: (context, constraints) {
            final totalWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 0.0;
            final compact = totalWidth < 520;
            final labelWidth = compact
                ? math.min(120.0, totalWidth * 0.38)
                : math.min(220.0, totalWidth * 0.3);
            const gap = 8.0;
            final trackWidth = math.max(0.0, totalWidth - labelWidth - gap);
            const axisRowHeight = 32.0;
            const currentLabelPadding = 4.0;
            final timeLabelStyle = theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            );
            final currentTimeLabelStyle = theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            );
            final currentLeft = currentLabel == null || trackWidth <= 0
                ? 0.0
                : _currentLabelLeft(
                    context,
                    currentLabel,
                    (cursorFraction ?? 0.0) * trackWidth,
                    trackWidth,
                    currentTimeLabelStyle,
                    extraWidth: currentLabelPadding * 2,
                  );

            final content = Column(
              key: Key('call-timeline-view-$path'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: axisRowHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: labelWidth,
                        child: showPlaybackControls
                            ? _buildPlaybackControls(theme)
                            : null,
                      ),
                      const SizedBox(width: gap),
                      SizedBox(
                        width: trackWidth,
                        child: _buildAxis(
                          theme,
                          timeline,
                          trackWidth,
                          canSeek: playback.isAvailable(entry),
                        ),
                      ),
                    ],
                  ),
                ),
                if (timeline.unitRows.isEmpty)
                  Padding(
                    padding: EdgeInsets.only(left: labelWidth + gap),
                    child: Text(
                      'No unit timing recorded.',
                      key: Key('call-no-timing-$path'),
                      style: theme.textTheme.bodySmall,
                    ),
                  )
                else
                  for (
                    var index = 0;
                    index < timeline.unitRows.length;
                    index += 1
                  )
                    _buildUnitRow(
                      theme,
                      timeline,
                      timeline.unitRows[index],
                      index,
                      systemId: systemId,
                      labelWidth: labelWidth,
                      gap: gap,
                      trackWidth: trackWidth,
                    ),
              ],
            );

            final showCursor = showPlaybackPosition && cursorFraction != null;
            final cursorLeft = showCursor
                ? labelWidth + gap + cursorFraction * trackWidth
                : 0.0;
            return Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                content,
                if (showCursor)
                  Positioned(
                    left: math.max(0.0, cursorLeft - 1),
                    top: 0,
                    bottom: 0,
                    width: 2,
                    child: IgnorePointer(
                      child: Container(
                        key: Key('call-timeline-cursor-$path'),
                        color: theme.colorScheme.secondary,
                      ),
                    ),
                  ),
                Positioned(
                  top: 0,
                  height: axisRowHeight,
                  right: 4,
                  child: IgnorePointer(
                    child: Center(
                      child: Text(
                        endLabel,
                        key: Key('call-timeline-end-time-$path'),
                        style: timeLabelStyle,
                      ),
                    ),
                  ),
                ),
                if (currentLabel != null)
                  Positioned(
                    top: 0,
                    height: axisRowHeight,
                    left: labelWidth + gap + currentLeft,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: currentLabelPadding,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surface,
                          ),
                          child: Text(
                            currentLabel,
                            key: Key('call-timeline-current-time-$path'),
                            style: currentTimeLabelStyle,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPlaybackControls(ThemeData theme) {
    final entry = widget.entry;
    final path = entry.path;
    final playback = widget.controller.playback;
    final available = playback.isAvailable(entry);
    final playing = playback.isPlayingPath(path);
    final failed = !entry.audioAvailable || playback.hasFailed(path);

    return Align(
      alignment: Alignment.centerRight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (failed)
            Expanded(
              child: Tooltip(
                message: 'Recording failed',
                child: Text(
                  'Recording failed',
                  key: Key('call-audio-failed-$path'),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ),
          IconButton(
            key: Key('call-play-$path'),
            tooltip: playing ? 'Pause' : 'Play',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            iconSize: 20,
            onPressed: available ? () => playback.togglePlay(entry) : null,
            icon: Icon(playing ? Icons.pause : Icons.play_arrow),
          ),
        ],
      ),
    );
  }

  Widget _buildAxis(
    ThemeData theme,
    CallTimeline timeline,
    double trackWidth, {
    required bool canSeek,
  }) {
    return _TimelineAxis(
      controller: widget.controller,
      entry: widget.entry,
      timeline: timeline,
      trackWidth: trackWidth,
      canSeek: canSeek,
      theme: theme,
    );
  }

  Widget _buildUnitRow(
    ThemeData theme,
    CallTimeline timeline,
    TimelineUnitRow row,
    int rowIndex, {
    required int? systemId,
    required double labelWidth,
    required double gap,
    required double trackWidth,
  }) {
    final path = widget.entry.path;
    final unit = row.unit;
    final rowKey = '$path-$unit';
    final labels = _unitLabels(systemId, unit);
    final label = labels.base;
    final rowLabel = labels.row;
    final unitKey = systemId == null ? null : UnitKey(systemId, unit);
    final canEdit =
        unitKey != null &&
        widget.controller.canStartEdit &&
        widget.onUnitTap != null;
    final laneColor = rowIndex.isEven
        ? theme.colorScheme.surfaceContainerLow
        : theme.colorScheme.surfaceContainerHighest;

    return InkWell(
      key: Key('call-unit-row-$rowKey'),
      onTap: canEdit ? () => widget.onUnitTap!(unitKey) : null,
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            SizedBox(
              width: labelWidth,
              child: Tooltip(
                message: rowLabel,
                child: Padding(
                  padding: const EdgeInsets.only(left: 8, right: 4),
                  child: Text(
                    rowLabel,
                    key: Key('call-unit-label-$rowKey'),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
            ),
            SizedBox(width: gap),
            SizedBox(
              width: trackWidth,
              height: 32,
              child: LayoutBuilder(
                builder: (context, trackConstraints) {
                  final width = trackConstraints.maxWidth;
                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: laneColor,
                            border: Border.all(
                              color: theme.colorScheme.outlineVariant,
                            ),
                          ),
                        ),
                      ),
                      if (timeline.lengthMs > 0 && width > 0)
                        for (final block in row.blocks)
                          _buildBlock(theme, timeline, block, label, width),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlock(
    ThemeData theme,
    CallTimeline timeline,
    TimelineBlock block,
    String label,
    double trackWidth,
  ) {
    final path = widget.entry.path;
    final length = timeline.lengthMs;
    final startFraction = (block.startMs / length).clamp(0.0, 1.0).toDouble();
    final endFraction = (block.endMs / length).clamp(0.0, 1.0).toDouble();
    final left = startFraction * trackWidth;
    var blockWidth = (endFraction - startFraction) * trackWidth;
    if (blockWidth < 1.0) {
      blockWidth = math.min(1.0, trackWidth);
    }
    if (blockWidth > trackWidth) {
      blockWidth = trackWidth;
    }
    final boundedLeft = left.clamp(0.0, math.max(0.0, trackWidth - blockWidth));
    final color = block.source.emergency
        ? theme.colorScheme.error
        : theme.colorScheme.primary;
    final foreground = block.source.emergency
        ? theme.colorScheme.onError
        : theme.colorScheme.onPrimary;
    return Positioned(
      left: boundedLeft.toDouble(),
      top: 4,
      bottom: 4,
      width: blockWidth,
      child: Container(
        key: Key('timeline-block-$path-${block.index}'),
        clipBehavior: Clip.hardEdge,
        padding: const EdgeInsets.only(left: 8, right: 3),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          label,
          key: Key('timeline-block-label-$path-${block.index}'),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(color: foreground),
        ),
      ),
    );
  }

  ({String base, String row}) _unitLabels(int? systemId, int unit) {
    final controller = widget.controller;
    final key = systemId == null ? null : UnitKey(systemId, unit);
    if (key == null) {
      final id = formatUnitId(unit, format: controller.idFormat);
      return (base: id, row: id);
    }
    final resolved = controller.catalogue.resolveName(key);
    final id = formatUnitId(
      unit,
      format: controller.idFormat,
      isMdc: controller.catalogue.isMdc(key),
    );
    final name = resolved.currentName;
    if (name.isEmpty) {
      return (base: id, row: id);
    }
    return (base: name, row: '$name ($id)');
  }
}

class _TimelineAxis extends StatefulWidget {
  const _TimelineAxis({
    required this.controller,
    required this.entry,
    required this.timeline,
    required this.trackWidth,
    required this.canSeek,
    required this.theme,
  });

  final AppController controller;
  final CallEntry entry;
  final CallTimeline timeline;
  final double trackWidth;
  final bool canSeek;
  final ThemeData theme;

  @override
  State<_TimelineAxis> createState() => _TimelineAxisState();
}

class _TimelineAxisState extends State<_TimelineAxis> {
  static const double _snapThreshold = 8;

  double? _hoverFraction;

  double? _snapFractionAt(double dx) {
    final width = widget.trackWidth;
    if (!width.isFinite || width <= 0) {
      return null;
    }
    final positions = transmissionStartPositions(widget.timeline, width);
    double? best;
    var bestDistance = double.infinity;
    for (final position in positions) {
      final distance = (position - dx).abs();
      if (distance < bestDistance - 1e-9) {
        bestDistance = distance;
        best = position;
      }
    }
    if (best == null || bestDistance > _snapThreshold + 1e-9) {
      return null;
    }
    return best / width;
  }

  void _updateHover(Offset localPosition) {
    if (!widget.canSeek) {
      return;
    }
    final fraction = _snapFractionAt(localPosition.dx);
    if (fraction == _hoverFraction) {
      return;
    }
    setState(() {
      _hoverFraction = fraction;
    });
  }

  void _clearHover() {
    if (_hoverFraction == null) {
      return;
    }
    setState(() {
      _hoverFraction = null;
    });
  }

  void _handleTap(Offset localPosition) {
    final width = widget.trackWidth;
    final fraction = width <= 0
        ? 0.0
        : snapTimelinePosition(
            widget.timeline,
            localPosition.dx,
            width,
            threshold: _snapThreshold,
          );
    final seconds = seekSecondsForTimelineFraction(
      widget.timeline.lengthMs,
      fraction,
    );
    widget.controller.playback.seek(widget.entry, seconds);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final path = widget.entry.path;
    final width = widget.trackWidth;
    final ticks = transmissionTickPositions(widget.timeline, width);
    final hoverFraction = _hoverFraction;

    return MouseRegion(
      onHover: (details) => _updateHover(details.localPosition),
      onExit: (_) => _clearHover(),
      child: GestureDetector(
        key: Key('call-timeline-axis-$path'),
        behavior: HitTestBehavior.opaque,
        onTapUp: widget.canSeek
            ? (details) => _handleTap(details.localPosition)
            : null,
        child: Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            border: Border.all(color: theme.colorScheme.outline),
          ),
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              for (var index = 0; index < ticks.length; index += 1)
                Positioned(
                  left: (ticks[index] - 0.5)
                      .clamp(0.0, math.max(0.0, width - 1.0))
                      .toDouble(),
                  top: 0,
                  bottom: 0,
                  width: 1,
                  child: Center(
                    child: SizedBox(
                      width: 1,
                      height: 10,
                      child: ColoredBox(
                        key: Key('call-timeline-tick-$path-$index'),
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ),
                ),
              if (hoverFraction != null && width > 0)
                Positioned(
                  left: (hoverFraction * width - 1)
                      .clamp(0.0, math.max(0.0, width - 2))
                      .toDouble(),
                  top: 0,
                  bottom: 0,
                  width: 2,
                  child: IgnorePointer(
                    child: Container(
                      key: Key('call-timeline-snap-$path'),
                      color: theme.colorScheme.tertiary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

double _currentLabelLeft(
  BuildContext context,
  String text,
  double cursorX,
  double trackWidth,
  TextStyle? style, {
  double extraWidth = 0,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final labelWidth = math.min(painter.width + extraWidth, trackWidth);
  painter.dispose();
  final maxLeft = math.max(0.0, trackWidth - labelWidth);
  return (cursorX - labelWidth / 2).clamp(0.0, maxLeft).toDouble();
}
