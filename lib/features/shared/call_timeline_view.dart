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
class CallTimelineView extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final path = entry.path;
        final timeline = layoutCallTimeline(entry.record);
        final playback = controller.playback;
        final active = playback.isActive(path);
        final cursorFraction = active
            ? timelineFractionForSeconds(
                playback.positionSeconds,
                timeline.lengthMs,
              )
            : null;
        final systemId = entry.record.systemIdIn(controller.catalogue.systems);
        final endLabel = formatCallTime(timeline.lengthMs / 1000);
        final currentLabel = active
            ? formatCallTime(playback.positionSeconds)
            : null;

        return Column(
          key: Key('call-timeline-view-$path'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showPlaybackControls) _buildPlaybackControls(theme, timeline),
            LayoutBuilder(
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
                const labelBandHeight = 34.0;
                final labelStyle = theme.textTheme.labelSmall;

                final content = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: labelBandHeight,
                      child: Row(
                        children: [
                          SizedBox(width: labelWidth),
                          const SizedBox(width: gap),
                          SizedBox(
                            width: trackWidth,
                            child: LayoutBuilder(
                              builder: (context, labelConstraints) {
                                final width = labelConstraints.maxWidth;
                                final cursorX = cursorFraction == null
                                    ? 0.0
                                    : cursorFraction * width;
                                final currentLeft =
                                    currentLabel == null || width <= 0
                                    ? 0.0
                                    : _currentLabelLeft(
                                        context,
                                        currentLabel,
                                        cursorX,
                                        width,
                                        labelStyle,
                                      );
                                return Stack(
                                  clipBehavior: Clip.hardEdge,
                                  children: [
                                    Positioned(
                                      top: 0,
                                      right: 0,
                                      child: Text(
                                        endLabel,
                                        key: Key(
                                          'call-timeline-end-time-$path',
                                        ),
                                        style: labelStyle,
                                      ),
                                    ),
                                    if (currentLabel != null)
                                      Positioned(
                                        bottom: 0,
                                        left: currentLeft,
                                        child: Text(
                                          currentLabel,
                                          key: Key(
                                            'call-timeline-current-time-$path',
                                          ),
                                          style: labelStyle,
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 26,
                      child: Row(
                        children: [
                          SizedBox(width: labelWidth),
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
                    const SizedBox(height: 4),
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

                if (!active || cursorFraction == null) {
                  return content;
                }
                final cursorLeft =
                    labelWidth + gap + cursorFraction * trackWidth;
                return Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    content,
                    Positioned(
                      left: math.max(0.0, cursorLeft - 1),
                      top: labelBandHeight,
                      bottom: 0,
                      width: 2,
                      child: IgnorePointer(
                        child: Container(
                          key: Key('call-timeline-cursor-$path'),
                          color: theme.colorScheme.secondary,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildPlaybackControls(ThemeData theme, CallTimeline timeline) {
    final path = entry.path;
    final playback = controller.playback;
    final available = playback.isAvailable(entry);
    final active = playback.isActive(path);
    final playing = playback.isPlayingPath(path);
    final failed = !entry.audioAvailable || playback.hasFailed(path);
    final lengthSeconds = timeline.lengthMs / 1000;
    final durationSeconds = playback.durationSeconds ?? lengthSeconds;
    final displayDuration = durationSeconds > 0
        ? durationSeconds
        : lengthSeconds;

    return Row(
      children: [
        IconButton(
          key: Key('call-play-$path'),
          tooltip: playing ? 'Pause' : 'Play',
          onPressed: available ? () => playback.togglePlay(entry) : null,
          icon: Icon(playing ? Icons.pause : Icons.play_arrow),
        ),
        if (active)
          Text(
            '${formatCallTime(playback.positionSeconds)} / '
            '${formatCallTime(displayDuration)}',
            key: Key('call-playback-time-$path'),
            style: theme.textTheme.bodySmall,
          ),
        const Spacer(),
        if (failed)
          Text(
            'Recording failed',
            key: Key('call-audio-failed-$path'),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
      ],
    );
  }

  Widget _buildAxis(
    ThemeData theme,
    CallTimeline timeline,
    double trackWidth, {
    required bool canSeek,
  }) {
    final path = entry.path;
    return GestureDetector(
      key: Key('call-timeline-axis-$path'),
      behavior: HitTestBehavior.opaque,
      onTapUp: canSeek
          ? (details) {
              final fraction = trackWidth <= 0
                  ? 0.0
                  : (details.localPosition.dx / trackWidth)
                        .clamp(0.0, 1.0)
                        .toDouble();
              final seconds = seekSecondsForTimelineFraction(
                timeline.lengthMs,
                fraction,
              );
              controller.playback.seek(entry, seconds);
            }
          : null,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: theme.colorScheme.outline),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (var i = 0; i < 5; i += 1)
              Container(width: 1, height: 10, color: theme.colorScheme.outline),
          ],
        ),
      ),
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
    final path = entry.path;
    final unit = row.unit;
    final rowKey = '$path-$unit';
    final label = _unitLabel(systemId, unit);
    final unitKey = systemId == null ? null : UnitKey(systemId, unit);
    final canEdit =
        unitKey != null && controller.canStartEdit && onUnitTap != null;
    final laneColor = rowIndex.isEven
        ? theme.colorScheme.surfaceContainerLow
        : theme.colorScheme.surfaceContainerHighest;

    return InkWell(
      key: Key('call-unit-row-$rowKey'),
      onTap: canEdit ? () => onUnitTap!(unitKey) : null,
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            SizedBox(
              width: labelWidth,
              child: Tooltip(
                message: label,
                child: Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text(
                    label,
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
                            borderRadius: BorderRadius.circular(4),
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
    final path = entry.path;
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
        padding: const EdgeInsets.symmetric(horizontal: 3),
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

  String _unitLabel(int? systemId, int unit) {
    final key = systemId == null ? null : UnitKey(systemId, unit);
    if (key != null) {
      final name = controller.catalogue.resolveName(key).currentName;
      if (name.isNotEmpty) {
        return name;
      }
    }
    return formatUnitId(
      unit,
      format: controller.idFormat,
      isMdc: key != null && controller.catalogue.isMdc(key),
    );
  }
}

double _currentLabelLeft(
  BuildContext context,
  String text,
  double cursorX,
  double trackWidth,
  TextStyle? style,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final labelWidth = math.min(painter.width, trackWidth);
  painter.dispose();
  final maxLeft = math.max(0.0, trackWidth - labelWidth);
  return (cursorX - labelWidth / 2).clamp(0.0, maxLeft).toDouble();
}
