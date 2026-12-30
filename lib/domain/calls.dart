import 'dart:math' as math;

import 'unit_key.dart';
import 'values.dart';

const int defaultCallPageSize = 100;
const int maxVisibleCalls = 100;

/// One `srcList` entry: a radio starting a transmission at [posSeconds].
class CallSource {
  const CallSource({
    required this.src,
    this.time,
    this.posSeconds = 0,
    this.signalSystem = '',
    this.tag = '',
    this.tagOta = '',
    this.emergency = false,
    this.encrypted = false,
  });

  factory CallSource.fromJson(Map<String, dynamic> json) {
    return CallSource(
      src: intValue(json['src']) ?? 0,
      time: intValue(json['time']),
      posSeconds: doubleValue(json['pos']) ?? 0,
      signalSystem: stringValue(json['signal_system'])?.trim() ?? '',
      tag: stringValue(json['tag']) ?? '',
      tagOta: stringValue(json['tag_ota']) ?? '',
      emergency: boolValue(json['emergency']) ?? false,
      encrypted: boolValue(json['encrypted']) ?? false,
    );
  }

  final int src;
  final int? time;
  final double posSeconds;
  final String signalSystem;
  final String tag;
  final String tagOta;
  final bool emergency;
  final bool encrypted;

  bool get isMdc1200 => signalSystem == 'MDC1200';
}

/// A stored Trunk Recorder `CallRecord`, parsed with the timing rules from
/// the Milestone 0 decisions.
class CallRecord {
  const CallRecord({
    this.callNum,
    this.transmissionId,
    this.systemId,
    this.shortName,
    required this.startTimeMs,
    this.stopTimeMs,
    this.callLengthMs,
    this.callLengthSeconds,
    this.talkgroupId,
    this.talkgroupTag = '',
    this.frequencyHz,
    this.srcList = const <CallSource>[],
  });

  factory CallRecord.fromJson(Map<String, dynamic> json) {
    final startTimeSec = intValue(json['start_time']);
    final stopTimeSec = intValue(json['stop_time']);
    final startMs =
        intValue(json['start_time_ms']) ??
        (startTimeSec == null ? 0 : startTimeSec * 1000);
    final stopMs =
        intValue(json['stop_time_ms']) ??
        (stopTimeSec == null ? null : stopTimeSec * 1000);
    final sources = <CallSource>[];
    for (final rawSource in listValue(json['srcList'])) {
      if (rawSource is Map) {
        sources.add(CallSource.fromJson(mapValue(rawSource)));
      }
    }
    return CallRecord(
      callNum: intValue(json['call_num']) ?? intValue(json['callNum']),
      transmissionId:
          stringValue(json['transmission_id']) ??
          stringValue(json['transmissionId']),
      systemId: intValue(json['system_id']) ?? intValue(json['systemId']),
      shortName:
          stringValue(json['short_name']) ?? stringValue(json['shortName']),
      startTimeMs: startMs,
      stopTimeMs: stopMs,
      callLengthMs:
          intValue(json['call_length_ms']) ?? intValue(json['callLengthMs']),
      callLengthSeconds:
          doubleValue(json['call_length']) ?? doubleValue(json['callLength']),
      talkgroupId:
          intValue(json['talkgroup']) ?? intValue(json['talkgroup_id']),
      talkgroupTag:
          stringValue(json['talkgroup_tag']) ??
          stringValue(json['talkgroupTag']) ??
          stringValue(json['talkgroup_description']) ??
          '',
      frequencyHz: intValue(json['freq']) ?? intValue(json['frequencyHz']),
      srcList: List<CallSource>.unmodifiable(sources),
    );
  }

  final int? callNum;
  final String? transmissionId;
  final int? systemId;
  final String? shortName;
  final int startTimeMs;
  final int? stopTimeMs;
  final int? callLengthMs;
  final double? callLengthSeconds;
  final int? talkgroupId;
  final String talkgroupTag;
  final int? frequencyHz;
  final List<CallSource> srcList;

  /// Call audio length in milliseconds.
  ///
  /// `call_length_ms` wins when positive; `call_length` (seconds, rounded) is
  /// the fallback; `stop_time_ms - start_time_ms` is the last resort.
  int get lengthMs {
    if (callLengthMs != null && callLengthMs! > 0) {
      return callLengthMs!;
    }
    if (callLengthSeconds != null) {
      final converted = (callLengthSeconds! * 1000).round();
      return converted < 0 ? 0 : converted;
    }
    if (stopTimeMs != null) {
      return math.max(0, stopTimeMs! - startTimeMs);
    }
    return 0;
  }

  int get endTimeMs {
    final stop = stopTimeMs;
    if (stop != null && stop >= startTimeMs) {
      return stop;
    }
    return startTimeMs + lengthMs;
  }

  int get lastHeardSeconds => endTimeMs ~/ 1000;

  int? systemIdIn(SystemDirectory systems) {
    if (systemId != null) {
      return systemId;
    }
    return systems.idForShortName(shortName);
  }
}

/// A `CallEntry`: identity ([path]), record and per-file availability flags.
class CallEntry {
  const CallEntry({
    required this.path,
    required this.record,
    this.audioAvailable = true,
    this.jsonAvailable = true,
    this.raw = const <String, dynamic>{},
  });

  factory CallEntry.fromJson(Map<String, dynamic> json) {
    final audio = boolValue(json['audio']);
    final jsonAvailable = boolValue(json['json']);
    return CallEntry(
      path: stringValue(json['path']) ?? '',
      record: CallRecord.fromJson(mapValue(json['record'])),
      audioAvailable: audio ?? true,
      jsonAvailable: jsonAvailable ?? true,
      raw: Map<String, dynamic>.unmodifiable(mapValue(json)),
    );
  }

  final String path;
  final CallRecord record;

  /// Explicit `audio: false` means recording failed/removed. Absent is true.
  final bool audioAvailable;

  /// Explicit `json: false` means the call JSON was removed. Absent is true.
  final bool jsonAvailable;

  /// The wire entry, passed back to `TrunkClient.callUrl`.
  final Map<String, dynamic> raw;

  Map<String, dynamic> get urlJson {
    if (raw.isNotEmpty) {
      return raw;
    }
    return <String, dynamic>{
      'path': path,
      'audio': audioAvailable,
      'json': jsonAvailable,
    };
  }
}

/// A `DroppedCall` from `history.dropped` or a `callDropped` message.
class DroppedCall {
  const DroppedCall({
    this.callNum,
    this.systemId,
    this.shortName,
    this.talkgroupId,
    this.alphaTag = '',
    this.startTime,
    this.lengthS,
    this.stage = '',
    this.why = '',
    this.detail = '',
  });

  factory DroppedCall.fromJson(
    Map<String, dynamic> json, [
    SystemDirectory? systems,
  ]) {
    final rawSystem = json['system'];
    int? systemId = intValue(json['system_id']);
    String? shortName =
        stringValue(json['short_name']) ?? stringValue(json['shortName']);
    if (rawSystem is String) {
      shortName ??= rawSystem;
      systemId ??= systems?.idForShortName(rawSystem);
    } else if (rawSystem is num) {
      final index = rawSystem.toInt();
      systemId ??= systems?.idForIndex(index) ?? index;
    }
    if (systemId != null && shortName == null && systems != null) {
      shortName = systems.shortNameForId(systemId);
    }
    return DroppedCall(
      callNum: intValue(json['callNum']) ?? intValue(json['call_num']),
      systemId: systemId,
      shortName: shortName,
      talkgroupId:
          intValue(json['talkgroup']) ?? intValue(json['talkgroup_id']),
      alphaTag:
          stringValue(json['alphaTag']) ??
          stringValue(json['talkgroup_tag']) ??
          '',
      startTime:
          doubleValue(json['startTime']) ??
          doubleValue(json['start_time']) ??
          (intValue(json['startTime'])?.toDouble()),
      lengthS: doubleValue(json['lengthS']) ?? doubleValue(json['length_s']),
      stage: stringValue(json['stage']) ?? '',
      why: stringValue(json['why']) ?? '',
      detail: stringValue(json['detail']) ?? '',
    );
  }

  final int? callNum;
  final int? systemId;
  final String? shortName;
  final int? talkgroupId;
  final String alphaTag;
  final double? startTime;
  final double? lengthS;
  final String stage;
  final String why;
  final String detail;

  String get reason => why.isNotEmpty ? why : stage;
}

/// Newest first by start time, then path.
int compareCallsNewestFirst(CallEntry a, CallEntry b) {
  final start = b.record.startTimeMs.compareTo(a.record.startTimeMs);
  if (start != 0) {
    return start;
  }
  return a.path.compareTo(b.path);
}

/// A call currently on the air (`status.calls[]`).
class ActiveCall {
  const ActiveCall({
    this.callId,
    this.transmissionId,
    this.systemId,
    this.shortName,
    this.talkgroupId,
    this.talkgroupTag = '',
    this.startS = 0,
    this.state = '',
    this.sources = const <int>[],
    this.emergency = false,
    this.encrypted = false,
    this.reason,
  });

  factory ActiveCall.fromJson(
    Map<String, dynamic> json,
    SystemDirectory systems,
  ) {
    final directSystemId = intValue(json['system_id']);
    final shortName =
        stringValue(json['short_name']) ?? stringValue(json['shortName']);
    final rawSystem = json['system'];
    int? systemId = directSystemId;
    if (systemId == null && shortName != null) {
      systemId = systems.idForShortName(shortName);
    }
    if (systemId == null && rawSystem is String) {
      systemId = systems.idForShortName(rawSystem);
    }
    if (systemId == null) {
      final index = intValue(rawSystem);
      if (index != null) {
        systemId = systems.idForIndex(index) ?? index;
      }
    }

    final sources = <int>[];
    for (final source in listValue(json['sources'])) {
      if (source is Map) {
        final map = mapValue(source);
        final unit =
            intValue(map['unit']) ??
            intValue(map['src']) ??
            intValue(map['id']);
        if (unit != null) {
          sources.add(unit);
        }
      } else {
        final unit = intValue(source);
        if (unit != null) {
          sources.add(unit);
        }
      }
    }

    return ActiveCall(
      callId: intValue(json['id']) ?? intValue(json['call_num']),
      transmissionId:
          stringValue(json['transmission_id']) ??
          stringValue(json['transmissionId']),
      systemId: systemId,
      shortName:
          shortName ??
          (systemId == null ? null : systems.shortNameForId(systemId)),
      talkgroupId:
          intValue(json['talkgroup']) ?? intValue(json['talkgroup_id']),
      talkgroupTag:
          stringValue(json['alphaTag']) ??
          stringValue(json['talkgroup_tag']) ??
          stringValue(json['talkgroupTag']) ??
          '',
      startS:
          doubleValue(json['startS']) ??
          doubleValue(json['start_s']) ??
          doubleValue(json['startTime']) ??
          0,
      state: stringValue(json['state']) ?? '',
      sources: List<int>.unmodifiable(sources),
      emergency: boolValue(json['emergency']) ?? false,
      encrypted: boolValue(json['encrypted']) ?? false,
      reason: stringValue(json['reason']),
    );
  }

  final int? callId;
  final String? transmissionId;
  final int? systemId;
  final String? shortName;
  final int? talkgroupId;
  final String talkgroupTag;
  final double startS;
  final String state;
  final List<int> sources;
  final bool emergency;
  final bool encrypted;
  final String? reason;

  bool get isRecording => state == 'recording';
  bool get isMonitoring => state == 'monitoring';
}

/// Recording calls from a `status` message or its `status` object.
List<ActiveCall> recordingCallsFromStatus(
  Map<String, dynamic> messageOrStatus,
  SystemDirectory systems,
) {
  final status = messageOrStatus['type'] == 'status'
      ? mapValue(messageOrStatus['status'])
      : (messageOrStatus['status'] is Map
            ? mapValue(messageOrStatus['status'])
            : messageOrStatus);
  final calls = <ActiveCall>[];
  for (final raw in listValue(status['calls'])) {
    if (raw is Map) {
      final call = ActiveCall.fromJson(mapValue(raw), systems);
      if (call.isRecording) {
        calls.add(call);
      }
    }
  }
  calls.sort((a, b) {
    final start = b.startS.compareTo(a.startS);
    if (start != 0) {
      return start;
    }
    final aId = a.callId ?? 0;
    final bId = b.callId ?? 0;
    return aId.compareTo(bId);
  });
  return List<ActiveCall>.unmodifiable(calls);
}

/// Completed calls with the greeting history and `callsQuery` pagination.
class CompletedCalls {
  CompletedCalls({
    List<CallEntry> visible = const <CallEntry>[],
    List<CallEntry> pending = const <CallEntry>[],
    List<CallEntry> historyQueue = const <CallEntry>[],
    this.cursor,
    this.loadingOlder = false,
    this.olderError,
    this.pageSize = defaultCallPageSize,
    this.requestedMoreCalls = false,
  }) : visible = List<CallEntry>.unmodifiable(visible),
       pending = List<CallEntry>.unmodifiable(pending),
       historyQueue = List<CallEntry>.unmodifiable(historyQueue);

  factory CompletedCalls.fromGreeting(
    List<CallEntry> history, {
    String? nextCursor,
    int pageSize = defaultCallPageSize,
  }) {
    final sorted = _sortedUnique(history);
    final visible = sorted.take(pageSize).toList(growable: false);
    final queue = sorted.skip(pageSize).toList(growable: false);
    return CompletedCalls(
      visible: visible,
      historyQueue: queue,
      cursor: nextCursor,
      pageSize: pageSize,
    );
  }

  final List<CallEntry> visible;

  /// Newly concluded calls waiting for the user to press Load new calls.
  final List<CallEntry> pending;

  /// Older greeting `history` entries not shown yet.
  final List<CallEntry> historyQueue;

  /// Cursor returned by the greeting `history` message or the last page.
  final String? cursor;

  final bool loadingOlder;

  /// Explains why older calls could not be loaded; the loaded list stays.
  final String? olderError;

  final int pageSize;

  /// Whether the user has used Load older during this greeting. Once true,
  /// the visible-list cap is not re-applied.
  final bool requestedMoreCalls;

  bool get hasMore => historyQueue.isNotEmpty || cursor != null;

  bool get canLoadOlder => !loadingOlder && hasMore;

  /// Cursor to send with `callsQuery` when no greeting history remains.
  String? get queryCursor {
    if (loadingOlder || historyQueue.isNotEmpty) {
      return null;
    }
    return cursor;
  }

  CompletedCalls _copy({
    List<CallEntry>? visible,
    List<CallEntry>? pending,
    List<CallEntry>? historyQueue,
    String? cursor,
    bool clearCursor = false,
    bool? loadingOlder,
    String? olderError,
    bool clearOlderError = false,
    bool? requestedMoreCalls,
  }) {
    return CompletedCalls(
      visible: visible ?? this.visible,
      pending: pending ?? this.pending,
      historyQueue: historyQueue ?? this.historyQueue,
      cursor: clearCursor ? null : (cursor ?? this.cursor),
      loadingOlder: loadingOlder ?? this.loadingOlder,
      olderError: clearOlderError ? null : (olderError ?? this.olderError),
      pageSize: pageSize,
      requestedMoreCalls: requestedMoreCalls ?? this.requestedMoreCalls,
    );
  }

  /// Merges pending live calls into the visible list, applying the 100-call
  /// cap unless the user has requested older calls.
  CompletedCalls loadNewCalls() {
    if (pending.isEmpty) {
      return this;
    }
    final merged = _sortedUnique(<CallEntry>[...visible, ...pending]);
    final capped = _applyVisibleCap(merged, historyQueue, requestedMoreCalls);
    return _copy(
      visible: capped.visible,
      pending: const <CallEntry>[],
      historyQueue: capped.historyQueue,
    );
  }

  CompletedCalls revealHistoryPage() {
    if (historyQueue.isEmpty) {
      return this;
    }
    final count = math.min(pageSize, historyQueue.length);
    final page = historyQueue.take(count);
    final remaining = historyQueue.skip(count).toList(growable: false);
    final merged = _sortedUnique(<CallEntry>[...visible, ...page]);
    return _copy(
      visible: merged,
      historyQueue: remaining,
      requestedMoreCalls: true,
    );
  }

  CompletedCalls beginOlderQuery() {
    if (loadingOlder || historyQueue.isNotEmpty || cursor == null) {
      return this;
    }
    return _copy(loadingOlder: true, requestedMoreCalls: true);
  }

  /// Applies a `callsQuery` answer. An [error] leaves the list and cursor
  /// intact and records [olderError].
  CompletedCalls applyOlderPage({
    List<CallEntry> entries = const <CallEntry>[],
    String? next,
    String? error,
  }) {
    if (error != null) {
      return _copy(loadingOlder: false, olderError: error);
    }
    final merged = _sortedUnique(<CallEntry>[...visible, ...entries]);
    final remaining = historyQueue
        .where((entry) => !merged.any((visible) => visible.path == entry.path))
        .toList(growable: false);
    return _copy(
      visible: merged,
      historyQueue: remaining,
      cursor: next,
      clearCursor: next == null,
      loadingOlder: false,
      clearOlderError: true,
      requestedMoreCalls: true,
    );
  }

  /// Buffers a newly concluded call until the user presses Load new calls.
  CompletedCalls insertConcluded(CallEntry entry) {
    final alreadyListed =
        visible.any((existing) => existing.path == entry.path) ||
        historyQueue.any((existing) => existing.path == entry.path);
    if (alreadyListed) {
      return this;
    }
    final nextPending = _sortedUnique(<CallEntry>[...pending, entry]);
    if (nextPending.length == pending.length &&
        _samePaths(nextPending, pending)) {
      return this;
    }
    return _copy(pending: nextPending);
  }

  /// Removes calls matching [remove] from all pending, visible and queued
  /// lists.
  CompletedCalls filterOutCalls(bool Function(CallEntry entry) remove) {
    List<CallEntry> filter(List<CallEntry> entries) {
      if (!entries.any(remove)) {
        return entries;
      }
      return entries.where((entry) => !remove(entry)).toList(growable: false);
    }

    final nextVisible = filter(visible);
    final nextPending = filter(pending);
    final nextQueue = filter(historyQueue);
    if (identical(nextVisible, visible) &&
        identical(nextPending, pending) &&
        identical(nextQueue, historyQueue)) {
      return this;
    }
    return _copy(
      visible: nextVisible,
      pending: nextPending,
      historyQueue: nextQueue,
    );
  }

  /// Clears the visible list, queue, cursor and older error while keeping
  /// pending calls untouched.
  CompletedCalls clear() {
    return CompletedCalls(pending: pending, pageSize: pageSize);
  }

  CompletedCalls resetForGreeting() {
    return CompletedCalls(pageSize: pageSize);
  }
}

bool _samePaths(List<CallEntry> a, List<CallEntry> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var index = 0; index < a.length; index += 1) {
    if (a[index].path != b[index].path) {
      return false;
    }
  }
  return true;
}

({List<CallEntry> visible, List<CallEntry> historyQueue}) _applyVisibleCap(
  List<CallEntry> visible,
  List<CallEntry> historyQueue,
  bool requestedMoreCalls,
) {
  if (requestedMoreCalls || visible.length <= maxVisibleCalls) {
    return (visible: visible, historyQueue: historyQueue);
  }
  final kept = visible.take(maxVisibleCalls).toList(growable: false);
  final overflow = visible.skip(maxVisibleCalls);
  final nextQueue = _sortedUnique(<CallEntry>[...historyQueue, ...overflow]);
  return (visible: kept, historyQueue: nextQueue);
}

List<CallEntry> _sortedUnique(Iterable<CallEntry> entries) {
  final byPath = <String, CallEntry>{};
  for (final entry in entries) {
    byPath.putIfAbsent(entry.path, () => entry);
  }
  final sorted = byPath.values.toList(growable: false);
  sorted.sort(compareCallsNewestFirst);
  return sorted;
}

/// Per-unit call history loaded on demand for expanded unit details.
class UnitCallHistory {
  UnitCallHistory({
    List<CallEntry> entries = const <CallEntry>[],
    this.cursor,
    this.loading = false,
    this.loadingMore = false,
    this.loaded = false,
    this.error,
  }) : entries = List<CallEntry>.unmodifiable(entries);

  static final UnitCallHistory empty = UnitCallHistory();

  final List<CallEntry> entries;

  /// Cursor for the next older page; null when there are no more calls.
  final String? cursor;

  /// True while a first-page or next-page request is in flight.
  final bool loading;

  /// True only while a Load more request is in flight.
  final bool loadingMore;

  /// True once the first page has loaded successfully.
  final bool loaded;

  /// Why the last request failed, if it did.
  final String? error;

  bool get hasMore => cursor != null && cursor!.isNotEmpty;

  bool get canLoadMore => hasMore && !loading && !loadingMore;

  UnitCallHistory copyWith({
    List<CallEntry>? entries,
    String? cursor,
    bool clearCursor = false,
    bool? loading,
    bool? loadingMore,
    bool? loaded,
    String? error,
    bool clearError = false,
  }) {
    return UnitCallHistory(
      entries: entries ?? this.entries,
      cursor: clearCursor ? null : (cursor ?? this.cursor),
      loading: loading ?? this.loading,
      loadingMore: loadingMore ?? this.loadingMore,
      loaded: loaded ?? this.loaded,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Calls state shared by the Live / Recent tab.
class CallsState {
  CallsState({
    List<ActiveCall> active = const <ActiveCall>[],
    CompletedCalls? completed,
    List<DroppedCall> dropped = const <DroppedCall>[],
    Set<int> concludedCallIds = const <int>{},
    Set<String> concludedTransmissionIds = const <String>{},
  }) : active = List<ActiveCall>.unmodifiable(active),
       completed = completed ?? CompletedCalls(),
       dropped = List<DroppedCall>.unmodifiable(dropped),
       _concludedCallIds = Set<int>.unmodifiable(concludedCallIds),
       _concludedTransmissionIds = Set<String>.unmodifiable(
         concludedTransmissionIds,
       );

  factory CallsState.fromGreeting(
    List<CallEntry> history, {
    String? nextCursor,
    List<DroppedCall> dropped = const <DroppedCall>[],
    int pageSize = defaultCallPageSize,
  }) {
    return CallsState(
      completed: CompletedCalls.fromGreeting(
        history,
        nextCursor: nextCursor,
        pageSize: pageSize,
      ),
      dropped: dropped,
    );
  }

  final List<ActiveCall> active;
  final CompletedCalls completed;

  /// Calls the recorder lost recently, newest first.
  final List<DroppedCall> dropped;
  final Set<int> _concludedCallIds;
  final Set<String> _concludedTransmissionIds;

  /// Replaces active calls from a `status` message, keeping monitoring calls
  /// out and ignoring calls already concluded.
  CallsState applyStatusMessage(
    Map<String, dynamic> message,
    SystemDirectory systems,
  ) {
    final parsed = recordingCallsFromStatus(message, systems);
    final filtered = parsed
        .where((call) {
          if (call.callId != null && _concludedCallIds.contains(call.callId)) {
            return false;
          }
          final transmission = call.transmissionId;
          if (transmission != null &&
              transmission.isNotEmpty &&
              _concludedTransmissionIds.contains(transmission)) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
    return CallsState(
      active: filtered,
      completed: completed,
      dropped: dropped,
      concludedCallIds: _concludedCallIds,
      concludedTransmissionIds: _concludedTransmissionIds,
    );
  }

  /// Records a dropped call and removes its matching active entry, if any.
  CallsState applyDropped(DroppedCall droppedCall) {
    final callNum = droppedCall.callNum;
    final nextActive = callNum == null
        ? active
        : active
              .where((call) => call.callId != callNum)
              .toList(growable: false);
    final nextDropped = <DroppedCall>[droppedCall, ...dropped];
    return CallsState(
      active: nextActive,
      completed: completed,
      dropped: nextDropped.length > 200
          ? nextDropped.sublist(0, 200)
          : nextDropped,
      concludedCallIds: _concludedCallIds,
      concludedTransmissionIds: _concludedTransmissionIds,
    );
  }

  CallsState applyDroppedMessage(
    Map<String, dynamic> message, [
    SystemDirectory? systems,
  ]) {
    return applyDropped(DroppedCall.fromJson(message, systems));
  }

  /// Replaces the active entry and buffers the concluded call once by path.
  ///
  /// When [includeInCompleted] is false the call is still recorded as
  /// concluded for active-call filtering, but is not added to the completed
  /// lists (for example when its talkgroup is avoided).
  CallsState applyConcluded(CallEntry entry, {bool includeInCompleted = true}) {
    final callNum = entry.record.callNum;
    final transmissionId = entry.record.transmissionId;
    final nextCallIds = <int>{..._concludedCallIds};
    if (callNum != null) {
      nextCallIds.add(callNum);
    }
    final nextTransmissionIds = <String>{..._concludedTransmissionIds};
    if (transmissionId != null && transmissionId.isNotEmpty) {
      nextTransmissionIds.add(transmissionId);
    }

    final nextActive = active
        .where((call) {
          if (callNum != null && call.callId == callNum) {
            return false;
          }
          if (transmissionId != null &&
              transmissionId.isNotEmpty &&
              call.transmissionId == transmissionId) {
            return false;
          }
          return true;
        })
        .toList(growable: false);

    return CallsState(
      active: nextActive,
      completed: includeInCompleted
          ? completed.insertConcluded(entry)
          : completed,
      dropped: dropped,
      concludedCallIds: nextCallIds,
      concludedTransmissionIds: nextTransmissionIds,
    );
  }

  CallsState applyConcludedMessage(Map<String, dynamic> message) {
    final entry = mapValue(message['entry']);
    return applyConcluded(CallEntry.fromJson(entry));
  }

  /// Merges buffered live calls into the visible list.
  CallsState loadNewCalls() {
    final nextCompleted = completed.loadNewCalls();
    if (identical(nextCompleted, completed)) {
      return this;
    }
    return CallsState(
      active: active,
      completed: nextCompleted,
      dropped: dropped,
      concludedCallIds: _concludedCallIds,
      concludedTransmissionIds: _concludedTransmissionIds,
    );
  }

  /// Removes matching calls from the completed visible, pending and queued
  /// lists.
  CallsState filterOutCalls(bool Function(CallEntry entry) remove) {
    final nextCompleted = completed.filterOutCalls(remove);
    if (identical(nextCompleted, completed)) {
      return this;
    }
    return CallsState(
      active: active,
      completed: nextCompleted,
      dropped: dropped,
      concludedCallIds: _concludedCallIds,
      concludedTransmissionIds: _concludedTransmissionIds,
    );
  }

  CallsState revealOlderHistory() {
    return CallsState(
      active: active,
      completed: completed.revealHistoryPage(),
      dropped: dropped,
      concludedCallIds: _concludedCallIds,
      concludedTransmissionIds: _concludedTransmissionIds,
    );
  }

  CallsState beginOlderQuery() {
    return CallsState(
      active: active,
      completed: completed.beginOlderQuery(),
      dropped: dropped,
      concludedCallIds: _concludedCallIds,
      concludedTransmissionIds: _concludedTransmissionIds,
    );
  }

  CallsState applyOlderPage({
    List<CallEntry> entries = const <CallEntry>[],
    String? next,
    String? error,
  }) {
    return CallsState(
      active: active,
      completed: completed.applyOlderPage(
        entries: entries,
        next: next,
        error: error,
      ),
      dropped: dropped,
      concludedCallIds: _concludedCallIds,
      concludedTransmissionIds: _concludedTransmissionIds,
    );
  }

  /// Clears completed calls and paging state while retaining pending calls,
  /// active calls, dropped calls and concluded identities.
  CallsState clearCalls() {
    return CallsState(
      active: active,
      completed: completed.clear(),
      dropped: dropped,
      concludedCallIds: _concludedCallIds,
      concludedTransmissionIds: _concludedTransmissionIds,
    );
  }

  CallsState resetForGreeting() {
    return CallsState();
  }
}
