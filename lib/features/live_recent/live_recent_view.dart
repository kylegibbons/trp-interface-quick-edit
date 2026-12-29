import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app_controller.dart';
import '../../domain/call_format.dart';
import '../../domain/calls.dart';
import '../../domain/talkgroups.dart';
import '../../domain/timeline.dart';
import '../../domain/unit_key.dart';
import '../editor/unit_editor_sheet.dart';
import '../shared/call_timeline_view.dart';
import 'avoid_talkgroup_dropdown.dart';
import 'avoided_talkgroup_chip.dart';

/// The Recent calls tab: completed calls with timelines and shared playback.
class LiveRecentView extends StatefulWidget {
  const LiveRecentView({super.key, required this.controller});

  final AppController controller;

  @override
  State<LiveRecentView> createState() => _LiveRecentViewState();
}

class _ScrollAnchor {
  const _ScrollAnchor(this.path, this.offset);

  final String path;
  final double offset;
}

class _LiveRecentViewState extends State<LiveRecentView> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  final Map<String, GlobalKey> _callKeys = <String, GlobalKey>{};
  late List<String> _visiblePaths;
  late String _controlsSignature;
  _ScrollAnchor? _pendingAnchor;

  @override
  void initState() {
    super.initState();
    _visiblePaths = _currentPaths();
    _controlsSignature = _currentControlsSignature();
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant LiveRecentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _visiblePaths = _currentPaths();
      _controlsSignature = _currentControlsSignature();
      _pendingAnchor = null;
      _callKeys.clear();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    _scrollController.dispose();
    super.dispose();
  }

  List<String> _currentPaths() {
    return widget.controller.calls.completed.visible
        .map((entry) => entry.path)
        .toList(growable: false);
  }

  String _currentControlsSignature() {
    final controller = widget.controller;
    final avoided = controller.avoidedTalkgroups.toList()..sort();
    return '${controller.calls.completed.pending.length}|'
        '${avoided.join(',')}|${controller.knownTalkgroups.length}';
  }

  bool _samePaths(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var index = 0; index < a.length; index += 1) {
      if (a[index] != b[index]) {
        return false;
      }
    }
    return true;
  }

  GlobalKey _callKeyFor(String path) {
    return _callKeys.putIfAbsent(path, () => GlobalKey());
  }

  void _handleControllerChanged() {
    final nextPaths = _currentPaths();
    final nextControlsSignature = _currentControlsSignature();
    final pathsChanged = !_samePaths(nextPaths, _visiblePaths);
    final controlsChanged = nextControlsSignature != _controlsSignature;
    if (!pathsChanged && !controlsChanged) {
      return;
    }
    final oldPaths = _visiblePaths;
    final anchor = _captureAnchor(oldPaths);
    _visiblePaths = nextPaths;
    _controlsSignature = nextControlsSignature;
    final nextSet = nextPaths.toSet();
    _callKeys.removeWhere((path, _) => !nextSet.contains(path));
    if (anchor == null) {
      return;
    }
    final oldIndex = oldPaths.indexOf(anchor.path);
    final newIndex = nextPaths.indexOf(anchor.path);
    final prepended = oldIndex >= 0 && newIndex > oldIndex;
    if (!controlsChanged && !prepended) {
      return;
    }
    if (controlsChanged && newIndex < 0) {
      return;
    }
    _pendingAnchor = anchor;
    WidgetsBinding.instance.addPostFrameCallback(_restoreAnchor);
  }

  _ScrollAnchor? _captureAnchor(List<String> paths) {
    if (!_scrollController.hasClients || _scrollController.offset <= 0.5) {
      return null;
    }
    final viewportTop = _viewportTop();
    for (final path in paths) {
      final renderObject = _callKeys[path]?.currentContext?.findRenderObject();
      if (renderObject is! RenderBox ||
          !renderObject.attached ||
          !renderObject.hasSize) {
        continue;
      }
      final top = renderObject.localToGlobal(Offset.zero).dy;
      final bottom = top + renderObject.size.height;
      if (bottom <= viewportTop) {
        continue;
      }
      return _ScrollAnchor(path, top);
    }
    return null;
  }

  void _restoreAnchor(Duration _) {
    final anchor = _pendingAnchor;
    _pendingAnchor = null;
    if (!mounted || anchor == null || !_scrollController.hasClients) {
      return;
    }
    final renderObject = _callKeys[anchor.path]?.currentContext
        ?.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return;
    }
    final currentTop = renderObject.localToGlobal(Offset.zero).dy;
    final delta = currentTop - anchor.offset;
    if (delta.abs() < 0.5) {
      return;
    }
    final position = _scrollController.position;
    final target = (_scrollController.offset + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((target - _scrollController.offset).abs() < 0.5) {
      return;
    }
    _scrollController.jumpTo(target);
  }

  double _viewportTop() {
    final renderObject = _viewportKey.currentContext?.findRenderObject();
    if (renderObject is RenderBox && renderObject.attached) {
      return renderObject.localToGlobal(Offset.zero).dy;
    }
    return 0;
  }

  Future<void> _openUnitEditor(UnitKey key) async {
    await showUnitEditorSheet(context, widget.controller, key);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final completed = controller.calls.completed;
        final controls = _buildTopControls(controller, completed);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?controls,
            _SectionHeader(
              key: const Key('completed-calls-section'),
              title: 'Recent calls',
              trailing: completed.pending.isNotEmpty
                  ? FilledButton.tonal(
                      key: const Key('call-load-new'),
                      onPressed: controller.loadNewCalls,
                      child: Text(
                        'Load ${completed.pending.length} '
                        '${completed.pending.length == 1 ? 'Call' : 'Calls'}',
                      ),
                    )
                  : null,
            ),
            Expanded(
              child: KeyedSubtree(
                key: _viewportKey,
                child: CustomScrollView(
                  key: const Key('live-recent-view'),
                  controller: _scrollController,
                  slivers: [
                    if (completed.visible.isEmpty)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                          child: Text(
                            'No completed calls yet.',
                            key: Key('completed-calls-empty'),
                          ),
                        ),
                      )
                    else
                      SliverList.builder(
                        itemCount: completed.visible.length,
                        itemBuilder: (context, index) {
                          final entry = completed.visible[index];
                          return KeyedSubtree(
                            key: _callKeyFor(entry.path),
                            child: _buildCompletedCall(controller, entry),
                          );
                        },
                      ),
                    SliverToBoxAdapter(
                      child: _buildFooter(controller, completed),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget? _buildTopControls(
    AppController controller,
    CompletedCalls completed,
  ) {
    final avoided = controller.avoidedTalkgroups.toList()..sort();
    final avoidedSet = avoided.toSet();
    final avoidable = controller.avoidableTalkgroups;
    if (avoided.isEmpty && avoidable.isEmpty) {
      return null;
    }
    final menuWidth = math.min(
      360.0,
      math.max(160.0, MediaQuery.sizeOf(context).width - 24),
    );
    return Padding(
      key: const Key('live-recent-controls'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (avoided.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Wrap(
                key: const Key('avoided-talkgroups'),
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final key in avoided)
                    AvoidedTalkgroupChip(
                      key: Key(
                        'avoided-talkgroup-chip-${key.systemId}-'
                        '${key.talkgroupId}',
                      ),
                      label:
                          '${controller.talkgroupLabel(key)} · '
                          '${controller.systemShortName(key.systemId)}',
                      onDeleted: () => controller.allowTalkgroup(key),
                    ),
                ],
              ),
            ),
          if (avoidable.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: KeyedSubtree(
                key: const Key('avoid-talkgroup-picker'),
                child: AvoidTalkgroupDropdown(
                  options: avoidable,
                  avoided: avoidedSet,
                  labelFor: (key) =>
                      '${controller.talkgroupLabel(key)} · '
                      '${controller.systemShortName(key.systemId)}',
                  onSelected: controller.avoidTalkgroup,
                  width: menuWidth,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCompletedCall(AppController controller, CallEntry entry) {
    final theme = Theme.of(context);
    final path = entry.path;
    final playback = controller.playback;
    final failed = !entry.audioAvailable || playback.hasFailed(path);
    final available = playback.isAvailable(entry);
    final active = playback.isActive(path);
    final playing = playback.isPlayingPath(path);
    final timeline = layoutCallTimeline(entry.record);
    final systemId = entry.record.systemIdIn(controller.catalogue.systems);
    final systemLabel = controller.systemShortName(
      systemId,
      shortNameFallback: entry.record.shortName,
    );
    final systemTooltip = controller.systemFullName(
      systemId,
      fallback: systemLabel,
    );
    final tag = entry.record.talkgroupTag.trim();
    final talkgroupLabel = tag.isNotEmpty
        ? tag
        : (entry.record.talkgroupId != null
              ? 'Talkgroup ${entry.record.talkgroupId}'
              : 'Unknown talkgroup');
    final talkgroupKey = talkgroupKeyForCall(
      entry,
      controller.catalogue.systems,
    );
    final lengthSeconds = timeline.lengthMs / 1000;
    final durationSeconds = playback.durationSeconds ?? lengthSeconds;
    final displayDuration = durationSeconds > 0
        ? durationSeconds
        : lengthSeconds;
    final subtitleTail =
        ' · $talkgroupLabel · ${formatCallTime(lengthSeconds)}';

    return Card(
      key: Key('completed-call-$path'),
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                IconButton(
                  key: Key('call-play-$path'),
                  tooltip: playing ? 'Pause' : 'Play',
                  onPressed: available
                      ? () => playback.togglePlay(entry)
                      : null,
                  icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        talkgroupLabel,
                        key: Key('call-title-$path'),
                        style: theme.textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Row(
                        children: [
                          Flexible(
                            child: Tooltip(
                              message: systemTooltip,
                              child: Text(
                                systemLabel,
                                key: Key('call-system-$path'),
                                style: theme.textTheme.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          Flexible(
                            child: Text(
                              subtitleTail,
                              style: theme.textTheme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (failed)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      'Recording failed',
                      key: Key('call-audio-failed-$path'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                if (talkgroupKey != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: IconButton(
                      key: Key('call-avoid-$path'),
                      tooltip: 'Avoid $talkgroupLabel',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => controller.avoidTalkgroup(talkgroupKey),
                      icon: const Icon(Icons.block),
                    ),
                  ),
              ],
            ),
            if (active)
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 2),
                child: Text(
                  '${formatCallTime(playback.positionSeconds)} / '
                  '${formatCallTime(displayDuration)}',
                  key: Key('call-playback-time-$path'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 4),
            CallTimelineView(
              controller: controller,
              entry: entry,
              onUnitTap: (key) => unawaited(_openUnitEditor(key)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(AppController controller, CompletedCalls completed) {
    final theme = Theme.of(context);
    return Padding(
      key: const Key('calls-footer'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (completed.olderError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                completed.olderError!,
                key: const Key('calls-older-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          if (completed.hasMore)
            FilledButton.tonal(
              key: const Key('call-load-older'),
              onPressed: completed.canLoadOlder
                  ? () => unawaited(controller.loadOlderCalls())
                  : null,
              child: completed.loadingOlder
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            key: Key('call-load-older-progress'),
                            strokeWidth: 2,
                          ),
                        ),
                        SizedBox(width: 8),
                        Text('Loading older…'),
                      ],
                    )
                  : const Text('Load older'),
            )
          else if (completed.visible.isNotEmpty)
            Text(
              'No older calls.',
              key: const Key('calls-no-older'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      key: const Key('recent-calls-header-surface'),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: theme.colorScheme.shadow.withValues(alpha: 0.2),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
