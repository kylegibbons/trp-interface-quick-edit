import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app_controller.dart';
import '../../domain/call_format.dart';
import '../../domain/calls.dart';
import '../../domain/talkgroups.dart';
import '../../domain/unit_format.dart';
import '../../domain/unit_key.dart';
import '../editor/unit_editor_sheet.dart';
import '../shared/call_timeline_view.dart';
import 'avoid_talkgroup_dropdown.dart';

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
  final Set<String> _highlightedPaths = <String>{};
  late List<String> _visiblePaths;
  late String _controlsSignature;
  _ScrollAnchor? _pendingAnchor;
  double? _avoidMenuWidth;
  int _avoidPulseToken = 0;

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
      _highlightedPaths.clear();
      _avoidMenuWidth = null;
      _avoidPulseToken = 0;
      _callKeys.clear();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    _scrollController.dispose();
    super.dispose();
  }

  List<CallEntry> _renderedEntries(AppController controller) {
    final visible = controller.calls.completed.visible;
    if (!controller.hideNamedCalls) {
      return visible;
    }
    return visible
        .where(
          (entry) => !isCallAllExplicitlyNamed(entry, controller.catalogue),
        )
        .toList(growable: false);
  }

  List<String> _currentPaths() {
    return _renderedEntries(widget.controller)
        .map((entry) => entry.path)
        .toList(growable: false);
  }

  int _hiddenNamedCount(AppController controller) {
    if (!controller.hideNamedCalls) {
      return 0;
    }
    return controller.calls.completed.visible
        .where((entry) => isCallAllExplicitlyNamed(entry, controller.catalogue))
        .length;
  }

  String _currentControlsSignature() {
    final controller = widget.controller;
    final avoided = controller.avoidedTalkgroups.toList()..sort();
    return '${controller.calls.completed.pending.length}|'
        '${avoided.join(',')}|${controller.knownTalkgroups.length}|'
        '${controller.hideNamedCalls}|${controller.catalogueLoaded}';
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
    final controller = widget.controller;
    if (!controller.catalogueLoaded) {
      _avoidMenuWidth = null;
    }
    final nextPaths = _currentPaths();
    if (_highlightedPaths.isNotEmpty) {
      final rendered = nextPaths.toSet();
      _highlightedPaths.removeWhere((path) => !rendered.contains(path));
    }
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

  double _computeAvoidMenuWidth(
    BuildContext context,
    AppController controller,
    double viewportWidth,
  ) {
    final theme = Theme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final style = theme.textTheme.bodyMedium;
    var maxTextWidth = 0.0;
    for (final key in controller.knownTalkgroups) {
      final label =
          '${controller.talkgroupLabel(key)} · '
          '${controller.systemShortName(key.systemId)}';
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      maxTextWidth = math.max(maxTextWidth, painter.width);
      painter.dispose();
    }
    final desired = math.max(200.0, maxTextWidth + 24.0);
    final maxWidth = math.max(0.0, viewportWidth - 24.0);
    return math.min(desired, maxWidth);
  }

  double _fallbackAvoidMenuWidth(double viewportWidth) {
    final maxWidth = math.max(0.0, viewportWidth - 24.0);
    return math.min(200.0, maxWidth);
  }

  void _handleAvoidTalkgroup(TalkgroupKey key) {
    final controller = widget.controller;
    if (controller.avoidedTalkgroups.contains(key)) {
      return;
    }
    controller.avoidTalkgroup(key);
    if (!mounted) {
      return;
    }
    setState(() {
      _avoidPulseToken += 1;
    });
  }

  void _handleLoadNewCalls() {
    final controller = widget.controller;
    final pendingPaths = controller.calls.completed.pending
        .map((entry) => entry.path)
        .toSet();
    if (pendingPaths.isEmpty) {
      return;
    }
    controller.loadNewCalls();
    final rendered = _currentPaths().toSet();
    final nextHighlights = pendingPaths.where(rendered.contains).toSet();
    _pendingAnchor = null;
    if (!mounted) {
      return;
    }
    setState(() {
      _highlightedPaths
        ..clear()
        ..addAll(nextHighlights);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      if (_scrollController.offset != 0) {
        _scrollController.jumpTo(0);
      }
    });
  }

  Future<void> _showAvoidedDialog() async {
    final controller = widget.controller;
    if (!controller.catalogueLoaded) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final avoided = controller.avoidedTalkgroups.toList()
              ..sort((a, b) {
                final byName = controller
                    .talkgroupLabel(a)
                    .toLowerCase()
                    .compareTo(controller.talkgroupLabel(b).toLowerCase());
                if (byName != 0) {
                  return byName;
                }
                final bySystem = controller
                    .systemShortName(a.systemId)
                    .toLowerCase()
                    .compareTo(
                      controller.systemShortName(b.systemId).toLowerCase(),
                    );
                if (bySystem != 0) {
                  return bySystem;
                }
                return a.compareTo(b);
              });
            return AlertDialog(
              key: const Key('avoided-talkgroups-dialog'),
              title: const Text('Avoided talkgroups'),
              content: SizedBox(
                width: 420,
                child: avoided.isEmpty
                    ? const Text('No avoided talkgroups.')
                    : SingleChildScrollView(
                        padding: const EdgeInsets.only(right: 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final key in avoided)
                              ListTile(
                                key: Key(
                                  'avoided-talkgroup-row-${key.systemId}-'
                                  '${key.talkgroupId}',
                                ),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  '${controller.talkgroupLabel(key)} · '
                                  '${controller.systemShortName(key.systemId)}',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                                trailing: FilledButton(
                                  key: Key(
                                    'avoided-talkgroup-allow-${key.systemId}-'
                                    '${key.talkgroupId}',
                                  ),
                                  onPressed: () {
                                    controller.allowTalkgroup(key);
                                    if (controller.avoidedTalkgroups.isEmpty &&
                                        dialogContext.mounted) {
                                      Navigator.of(dialogContext).pop();
                                    }
                                  },
                                  child: const Text('Allow'),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
              actions: [
                FilledButton(
                  key: const Key('avoided-clear-all'),
                  onPressed: avoided.isEmpty
                      ? null
                      : () => unawaited(
                          _confirmClearAllAvoided(dialogContext, controller),
                        ),
                  child: const Text('Clear all'),
                ),
                OutlinedButton(
                  key: const Key('avoided-dialog-close'),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Close'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _confirmClearAllAvoided(
    BuildContext dialogContext,
    AppController controller,
  ) async {
    final confirmed = await showDialog<bool>(
      context: dialogContext,
      builder: (confirmContext) {
        return AlertDialog(
          key: const Key('avoided-clear-confirm-dialog'),
          title: const Text('Clear all avoided talkgroups?'),
          content: const Text('Every avoided talkgroup will be allowed again.'),
          actions: [
            TextButton(
              key: const Key('avoided-clear-confirm-cancel'),
              onPressed: () => Navigator.of(confirmContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('avoided-clear-confirm-clear'),
              onPressed: () => Navigator.of(confirmContext).pop(true),
              child: const Text('Clear all'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !dialogContext.mounted) {
      return;
    }
    controller.clearAvoidedTalkgroups();
    if (dialogContext.mounted) {
      Navigator.of(dialogContext).pop();
    }
  }

  Future<void> _showClearCallsDialog() async {
    final controller = widget.controller;
    if (controller.calls.completed.visible.isEmpty) {
      return;
    }
    final paused = controller.playback.pauseForEdit();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('call-clear-dialog'),
          title: const Text(
            'Clear calls?',
            key: Key('call-clear-dialog-title'),
          ),
          content: const Text(
            'Remove all calls from the list? Pending calls are kept.',
          ),
          actions: [
            TextButton(
              key: const Key('call-clear-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('call-clear-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Clear calls'),
            ),
          ],
        );
      },
    );
    if (!mounted) {
      if (paused) {
        controller.playback.cancelEditPause();
      }
      return;
    }
    if (confirmed == true) {
      if (paused) {
        controller.playback.cancelEditPause();
      }
      controller.clearCalls();
      controller.playback.stop();
      return;
    }
    if (paused) {
      controller.playback.resumeAfterEdit();
    } else {
      controller.playback.cancelEditPause();
    }
  }

  void _showCallInfo(CallEntry entry) {
    final controller = widget.controller;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) {
          return ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final theme = Theme.of(context);
              final localizations = MaterialLocalizations.of(context);
              final record = entry.record;
              final systemId = record.systemIdIn(controller.catalogue.systems);
              final talkgroupLabel = controller.callTalkgroupLabel(entry);
              final talkgroupId = record.talkgroupId;
              final systemShort = controller.systemShortName(
                systemId,
                shortNameFallback: record.shortName,
              );
              final systemFull = controller.systemFullName(
                systemId,
                fallback: systemShort,
              );
              final localStart = DateTime.fromMillisecondsSinceEpoch(
                record.startTimeMs,
              );
              final startTime = localizations.formatTimeOfDay(
                TimeOfDay.fromDateTime(localStart),
                alwaysUse24HourFormat: true,
              );
              final fullDateTime =
                  '${localizations.formatFullDate(localStart)} $startTime';
              final lengthSeconds = callLengthSecondsForRecord(record);
              final lengthValue = lengthSeconds == null
                  ? '—'
                  : formatCallTime(lengthSeconds);
              final callId = record.callNum?.toString() ?? '—';
              final transmissionId =
                  (record.transmissionId?.trim().isNotEmpty ?? false)
                  ? record.transmissionId!.trim()
                  : '—';
              final frequencyHz = record.frequencyHz;
              final emergency = record.srcList.any(
                (source) => source.emergency,
              );
              final encrypted = record.srcList.any(
                (source) => source.encrypted,
              );
              final failed = controller.playback.hasFailed(entry.path);
              final recordingValue = !entry.audioAvailable
                  ? 'Unavailable'
                  : failed
                  ? 'Unavailable (failed to load)'
                  : 'Available';
              final pathValue = entry.path.trim().isEmpty ? '—' : entry.path;
              final sourceUnits = _sourceUnitsValue(
                controller,
                entry,
                systemId,
              );
              final labelStyle = theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              );
              return AlertDialog(
                key: const Key('call-info-dialog'),
                scrollable: true,
                title: const Text(
                  'Call details',
                  key: Key('call-info-dialog-title'),
                ),
                content: SizedBox(
                  width: 440,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _infoField(
                        'Talkgroup',
                        '$talkgroupLabel (${talkgroupId ?? '—'})',
                        const Key('call-info-talkgroup'),
                        labelStyle,
                      ),
                      _infoField(
                        'System',
                        '$systemShort ($systemFull) · ID ${systemId ?? '—'}',
                        const Key('call-info-system'),
                        labelStyle,
                      ),
                      _infoField(
                        'Started',
                        fullDateTime,
                        const Key('call-info-start'),
                        labelStyle,
                      ),
                      _infoField(
                        'Length',
                        lengthValue,
                        const Key('call-info-length'),
                        labelStyle,
                      ),
                      _infoField(
                        'Call ID',
                        callId,
                        const Key('call-info-call-id'),
                        labelStyle,
                      ),
                      _infoField(
                        'Transmission ID',
                        transmissionId,
                        const Key('call-info-transmission-id'),
                        labelStyle,
                      ),
                      if (frequencyHz != null)
                        _infoField(
                          'Frequency',
                          _formatFrequency(frequencyHz),
                          const Key('call-info-frequency'),
                          labelStyle,
                        ),
                      if (emergency || encrypted)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 112,
                                child: Text('Flags', style: labelStyle),
                              ),
                              Expanded(
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    if (emergency)
                                      _infoPill(
                                        key: const Key('call-info-emergency'),
                                        label: 'Emergency',
                                        background:
                                            theme.colorScheme.errorContainer,
                                        foreground:
                                            theme.colorScheme.onErrorContainer,
                                      ),
                                    if (encrypted)
                                      _infoPill(
                                        key: const Key('call-info-encrypted'),
                                        label: 'Encrypted',
                                        background: theme
                                            .colorScheme
                                            .secondaryContainer,
                                        foreground: theme
                                            .colorScheme
                                            .onSecondaryContainer,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      _infoField(
                        'Recording',
                        recordingValue,
                        const Key('call-info-recording'),
                        labelStyle,
                      ),
                      _infoField(
                        'Path',
                        pathValue,
                        const Key('call-info-path'),
                        labelStyle,
                      ),
                      _infoField(
                        'Source units',
                        sourceUnits,
                        const Key('call-info-sources'),
                        labelStyle,
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    key: const Key('call-info-close'),
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Close'),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _infoField(
    String label,
    String value,
    Key valueKey,
    TextStyle? labelStyle,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 112, child: Text(label, style: labelStyle)),
          Expanded(child: Text(value, key: valueKey)),
        ],
      ),
    );
  }

  Widget _infoPill({
    required Key key,
    required String label,
    required Color background,
    required Color foreground,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(color: foreground, fontWeight: FontWeight.w600),
      ),
    );
  }

  String _formatFrequency(int frequencyHz) {
    final mhz = frequencyHz / 1000000;
    if (!mhz.isFinite) {
      return '$frequencyHz Hz';
    }
    var mhzText = mhz.toStringAsFixed(4);
    if (mhzText.contains('.')) {
      mhzText = mhzText.replaceFirst(RegExp(r'0+$'), '');
      mhzText = mhzText.replaceFirst(RegExp(r'\.$'), '');
    }
    return '$mhzText MHz ($frequencyHz Hz)';
  }

  String _sourceUnitsValue(
    AppController controller,
    CallEntry entry,
    int? systemId,
  ) {
    final seen = <int>{};
    final labels = <String>[];
    for (final source in entry.record.srcList) {
      if (!seen.add(source.src)) {
        continue;
      }
      if (systemId == null) {
        labels.add(formatUnitId(source.src, format: controller.idFormat));
        continue;
      }
      final key = UnitKey(systemId, source.src);
      final id = formatUnitId(
        source.src,
        format: controller.idFormat,
        isMdc: controller.catalogue.isMdc(key),
      );
      final name = controller.catalogue.resolveName(key).currentName;
      labels.add(name.isEmpty ? id : '$name ($id)');
    }
    return labels.isEmpty ? '—' : labels.join(', ');
  }

  String _formatStartTime(BuildContext context, CallRecord record) {
    final local = DateTime.fromMillisecondsSinceEpoch(record.startTimeMs);
    return MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final completed = controller.calls.completed;
        if (_avoidMenuWidth == null && controller.catalogueLoaded) {
          _avoidMenuWidth = _computeAvoidMenuWidth(
            context,
            controller,
            MediaQuery.sizeOf(context).width,
          );
        }
        final rendered = _renderedEntries(controller);
        final controls = _buildTopControls(controller);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?controls,
            _SectionHeader(
              key: const Key('completed-calls-section'),
              title: 'Recent calls',
              actions: _buildHeaderActions(controller, completed),
            ),
            Expanded(
              child: KeyedSubtree(
                key: _viewportKey,
                child: CustomScrollView(
                  key: const Key('live-recent-view'),
                  controller: _scrollController,
                  slivers: [
                    if (rendered.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                          child: completed.visible.isEmpty
                              ? const Text(
                                  'No completed calls yet.',
                                  key: Key('completed-calls-empty'),
                                )
                              : const Text(
                                  'All calls are hidden by Hide named calls.',
                                  key: Key('completed-calls-filtered-empty'),
                                ),
                        ),
                      )
                    else
                      SliverList.builder(
                        itemCount: rendered.length,
                        itemBuilder: (context, index) {
                          final entry = rendered[index];
                          return KeyedSubtree(
                            key: _callKeyFor(entry.path),
                            child: _buildCompletedCall(
                              controller,
                              entry,
                              isNew: _highlightedPaths.contains(entry.path),
                            ),
                          );
                        },
                      ),
                    SliverToBoxAdapter(
                      child: _buildFooter(
                        controller,
                        completed,
                        hasRenderedCalls: rendered.isNotEmpty,
                      ),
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

  List<Widget> _buildHeaderActions(
    AppController controller,
    CompletedCalls completed,
  ) {
    final catalogueLoaded = controller.catalogueLoaded;
    final hiddenCount = _hiddenNamedCount(controller);
    return <Widget>[
      FilterChip(
        key: const Key('calls-hide-named'),
        label: const Text('Hide named calls'),
        selected: controller.hideNamedCalls,
        onSelected: catalogueLoaded
            ? (_) => controller.toggleHideNamedCalls()
            : null,
      ),
      if (controller.hideNamedCalls)
        Text(
          '$hiddenCount hidden',
          key: const Key('calls-hidden-count'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      TextButton(
        key: const Key('call-clear-list'),
        onPressed: completed.visible.isEmpty
            ? null
            : () => unawaited(_showClearCallsDialog()),
        child: const Text('Clear calls'),
      ),
      if (completed.pending.isNotEmpty)
        FilledButton.tonal(
          key: const Key('call-load-new'),
          onPressed: _handleLoadNewCalls,
          child: Text(
            'Load ${completed.pending.length} '
            '${completed.pending.length == 1 ? 'Call' : 'Calls'}',
          ),
        ),
    ];
  }

  Widget? _buildTopControls(AppController controller) {
    final avoided = controller.avoidedTalkgroups.toList()..sort();
    final avoidedSet = avoided.toSet();
    final avoidable = controller.avoidableTalkgroups;
    final catalogueLoaded = controller.catalogueLoaded;
    if (catalogueLoaded && avoided.isEmpty && avoidable.isEmpty) {
      return null;
    }
    final menuWidth =
        _avoidMenuWidth ??
        _fallbackAvoidMenuWidth(MediaQuery.sizeOf(context).width);
    return Padding(
      key: const Key('live-recent-controls'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (avoided.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _AvoidedTalkgroupsButton(
                  count: avoided.length,
                  pulseToken: _avoidPulseToken,
                  enabled: catalogueLoaded,
                  onPressed: () => unawaited(_showAvoidedDialog()),
                ),
              ),
            ),
          if (!catalogueLoaded || avoidable.isNotEmpty)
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
                  onSelected: _handleAvoidTalkgroup,
                  width: menuWidth,
                  enabled: catalogueLoaded,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCompletedCall(
    AppController controller,
    CallEntry entry, {
    required bool isNew,
  }) {
    final theme = Theme.of(context);
    final path = entry.path;
    final systemId = entry.record.systemIdIn(controller.catalogue.systems);
    final systemLabel = controller.systemShortName(
      systemId,
      shortNameFallback: entry.record.shortName,
    );
    final systemTooltip = controller.systemFullName(
      systemId,
      fallback: systemLabel,
    );
    final talkgroupLabel = controller.callTalkgroupLabel(entry);
    final talkgroupKey = talkgroupKeyForCall(
      entry,
      controller.catalogue.systems,
    );
    final lengthLabel = formatCallLengthLabel(entry.record);
    final startLabel = 'Started ${_formatStartTime(context, entry.record)}';
    final metaTail = ' · $lengthLabel · $startLabel';
    final talkgroupStyle = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
    );
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final titleBlock = wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  talkgroupLabel,
                  key: Key('call-title-$path'),
                  style: talkgroupStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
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
                  metaTail,
                  key: Key('call-meta-$path'),
                  style: theme.textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                talkgroupLabel,
                key: Key('call-title-$path'),
                style: talkgroupStyle,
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
                      metaTail,
                      key: Key('call-meta-$path'),
                      style: theme.textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          );

    return Card(
      key: Key('completed-call-$path'),
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: isNew
          ? theme.colorScheme.tertiaryContainer.withValues(alpha: 0.35)
          : null,
      shape: isNew
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: theme.colorScheme.tertiary, width: 1.5),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: titleBlock),
                if (isNew)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Container(
                      key: Key('call-new-$path'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'New',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onTertiaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  key: Key('call-info-$path'),
                  tooltip: 'Call details',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _showCallInfo(entry),
                  icon: const Icon(Icons.info_outline),
                ),
                if (talkgroupKey != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: IconButton(
                      key: Key('call-avoid-$path'),
                      tooltip: 'Avoid $talkgroupLabel',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _handleAvoidTalkgroup(talkgroupKey),
                      icon: const Icon(Icons.block),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            CallTimelineView(
              controller: controller,
              entry: entry,
              showPlaybackControls: true,
              onUnitTap: (key) => unawaited(_openUnitEditor(key)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(
    AppController controller,
    CompletedCalls completed, {
    required bool hasRenderedCalls,
  }) {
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
          else if (completed.visible.isNotEmpty && hasRenderedCalls)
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

class _AvoidedTalkgroupsButton extends StatefulWidget {
  const _AvoidedTalkgroupsButton({
    required this.count,
    required this.pulseToken,
    required this.enabled,
    required this.onPressed,
  });

  final int count;
  final int pulseToken;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  State<_AvoidedTalkgroupsButton> createState() =>
      _AvoidedTalkgroupsButtonState();
}

class _AvoidedTalkgroupsButtonState extends State<_AvoidedTalkgroupsButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _highlight;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _highlight = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 0,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
      TweenSequenceItem<double>(tween: ConstantTween<double>(1), weight: 15),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 1,
          end: 0,
        ).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 65,
      ),
    ]).animate(_controller);
    if (widget.pulseToken > 0) {
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(covariant _AvoidedTalkgroupsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulseToken != oldWidget.pulseToken) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseColor = theme.colorScheme.surfaceContainerLow;
    final highlightColor = theme.colorScheme.tertiaryContainer;
    return AnimatedBuilder(
      animation: _highlight,
      builder: (context, _) {
        final value = _highlight.value;
        final background = Color.lerp(baseColor, highlightColor, value);
        return Transform.scale(
          scale: 1 + 0.08 * value,
          child: OutlinedButton(
            key: const Key('avoided-talkgroups-count'),
            onPressed: widget.enabled ? widget.onPressed : null,
            style: OutlinedButton.styleFrom(
              backgroundColor: background,
              visualDensity: VisualDensity.compact,
            ),
            child: Text('Avoided: ${widget.count}'),
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    super.key,
    required this.title,
    this.actions = const <Widget>[],
  });

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleText = Text(
      title,
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    );
    final actionsWrap = Wrap(
      alignment: WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: actions,
    );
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
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 720) {
              return Row(
                children: [
                  Expanded(child: titleText),
                  actionsWrap,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                titleText,
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: actionsWrap,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
