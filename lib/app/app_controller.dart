import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../api/bridge_events.dart';
import '../api/models.dart';
import '../api/recorder_bridge.dart';
import '../domain/calls.dart';
import '../domain/unit_catalogue.dart';
import '../domain/unit_columns.dart';
import '../domain/unit_format.dart';
import '../domain/talkgroups.dart';
import '../domain/unit_key.dart';
import '../domain/unit_query.dart';
import '../domain/values.dart';
import '../storage/avoided_talkgroups.dart';
import '../storage/preferences.dart';
import 'playback_controller.dart';

/// Error raised when a `setUnitName` save cannot be confirmed.
class UnitNameSaveException implements Exception {
  const UnitNameSaveException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// App-wide state: bridge subscription, merged unit catalogue, All Units
/// preferences, session/access state and the global unit-name edit lock.
class AppController extends ChangeNotifier {
  AppController(
    this.bridge, {
    PreferenceStorage? storage,
    UnitCatalogue? initialCatalogue,
    this.saveTimeout = const Duration(seconds: 5),
  }) : _storage = storage ?? MemoryPreferenceStorage(),
       _catalogue = initialCatalogue ?? UnitCatalogue.empty,
       _catalogueLoaded = initialCatalogue != null {
    _preferencesStore = AllUnitsPreferencesStore(_storage);
    _preferences = decodeAllUnitsPreferences(
      _storage.readString(allUnitsPreferencesStorageKey),
    );
    _avoidedTalkgroupsStore = AvoidedTalkgroupsStore(_storage);
    _avoidedTalkgroups = _avoidedTalkgroupsStore.load();
    _playback = PlaybackController(bridge);
    _playback.addListener(_onPlaybackChanged);
    _validateStoredSystem();
  }

  final RecorderBridge bridge;
  final Duration saveTimeout;
  final PreferenceStorage _storage;
  late final AllUnitsPreferencesStore _preferencesStore;
  late final AvoidedTalkgroupsStore _avoidedTalkgroupsStore;
  late final Set<TalkgroupKey> _avoidedTalkgroups;
  late final PlaybackController _playback;

  StreamSubscription<RecorderEvent>? _subscription;
  bool _started = false;
  bool _disposed = false;
  bool _linkClosed = false;
  bool _greetingStartedForConnection = false;
  bool _greetingResetPending = false;
  int _greetingGeneration = 0;
  int _sessionRequest = 0;

  String? _lastClosedReason;
  String? _lastError;
  int _messageCount = 0;

  UnitCatalogue _catalogue;
  bool _catalogueLoaded;
  int _callListGeneration = 0;
  bool _hideNamedCalls = false;
  CallsState _calls = CallsState();
  double? _statusNowS;
  late AllUnitsPreferences _preferences;
  SessionInfo? _session;

  UnitKey? _pendingSaveKey;
  String? _pendingSaveName;
  Completer<void>? _pendingSaveCompleter;
  Timer? _pendingSaveTimer;

  final Set<Map<String, dynamic>> _appliedRadioResults =
      HashSet<Map<String, dynamic>>.identity();
  final Set<UnitKey> _unitQueriesInFlight = <UnitKey>{};
  final Map<UnitKey, Future<void>> _unitDetailLoads = <UnitKey, Future<void>>{};
  final Map<UnitKey, int> _openEditors = <UnitKey, int>{};
  final Map<UnitKey, UnitCallHistory> _unitCallHistories =
      <UnitKey, UnitCallHistory>{};

  RecorderConnectionSnapshot get connection => bridge.connection;

  RecorderHello? get hello => bridge.hello;

  String? get lastClosedReason => _lastClosedReason;

  String? get lastError => _lastError;

  int get messageCount => _messageCount;

  UnitCatalogue get catalogue => _catalogue;

  /// True once the talkgroups catalogue was received or supplied initially.
  bool get catalogueLoaded => _catalogueLoaded;

  /// Session-only filter hiding calls whose source units are all explicitly
  /// named. It is not persisted and survives greeting resets.
  bool get hideNamedCalls => _hideNamedCalls;

  CallsState get calls => _calls;

  /// Cached per-unit call history; empty until [loadUnitDetails] runs.
  UnitCallHistory unitCallHistoryFor(UnitKey key) {
    return _unitCallHistories[key] ?? UnitCallHistory.empty;
  }

  Map<UnitKey, UnitCallHistory> get unitCallHistories =>
      Map<UnitKey, UnitCallHistory>.unmodifiable(_unitCallHistories);

  /// Engine time from the latest `status` message, in seconds.
  double? get statusNowS => _statusNowS;

  PlaybackController get playback => _playback;

  Set<TalkgroupKey> get avoidedTalkgroups =>
      Set<TalkgroupKey>.unmodifiable(_avoidedTalkgroups);

  /// Distinct talkgroups known from the catalogue and currently loaded calls.
  List<TalkgroupKey> get knownTalkgroups {
    final keys = <TalkgroupKey>{};
    for (final system in _catalogue.talkgroupNames.entries) {
      for (final talkgroupId in system.value.keys) {
        keys.add(TalkgroupKey(system.key, talkgroupId));
      }
    }
    for (final entry in <CallEntry>[
      ..._calls.completed.visible,
      ..._calls.completed.pending,
      ..._calls.completed.historyQueue,
    ]) {
      final key = talkgroupKeyForCall(entry, _catalogue.systems);
      if (key != null) {
        keys.add(key);
      }
    }
    final sorted = keys.toList()..sort();
    return List<TalkgroupKey>.unmodifiable(sorted);
  }

  /// Known talkgroups that are not currently avoided, for the avoid picker.
  List<TalkgroupKey> get avoidableTalkgroups {
    final available =
        knownTalkgroups
            .where((key) => !_avoidedTalkgroups.contains(key))
            .toList()
          ..sort();
    return List<TalkgroupKey>.unmodifiable(available);
  }

  /// Resolves a call's talkgroup label from its tag, the live catalogue name
  /// or its numeric id.
  String callTalkgroupLabel(CallEntry entry) {
    return talkgroupLabelForCall(entry, _catalogue);
  }

  /// Resolves an avoided talkgroup label from the live catalogue name or its
  /// numeric id.
  String talkgroupLabel(TalkgroupKey key) {
    return talkgroupLabelForKey(_catalogue, key);
  }

  /// Resolves a system's short display name, then fallbacks.
  String systemShortName(
    int? systemId, {
    String? shortNameFallback,
    String? nameFallback,
  }) {
    if (systemId != null) {
      final system = _catalogue.systems.byId[systemId];
      if (system != null && system.shortName.trim().isNotEmpty) {
        return system.shortName.trim();
      }
    }
    final fallback = shortNameFallback?.trim();
    if (fallback != null && fallback.isNotEmpty) {
      return fallback;
    }
    if (systemId != null) {
      return 'System $systemId';
    }
    final name = nameFallback?.trim();
    if (name != null && name.isNotEmpty) {
      return name;
    }
    return 'Unknown system';
  }

  /// Full configured system name for a tooltip, falling back to [fallback].
  String systemFullName(int? systemId, {required String fallback}) {
    if (systemId != null) {
      final name = _catalogue.systems.byId[systemId]?.name?.trim();
      if (name != null && name.isNotEmpty) {
        return name;
      }
    }
    return fallback;
  }

  bool _isCallAvoided(CallEntry entry) {
    if (_avoidedTalkgroups.isEmpty) {
      return false;
    }
    final key = talkgroupKeyForCall(entry, _catalogue.systems);
    return key != null && _avoidedTalkgroups.contains(key);
  }

  void avoidTalkgroup(TalkgroupKey key) {
    if (!_avoidedTalkgroups.add(key)) {
      return;
    }
    _calls = _calls.filterOutCalls(_isCallAvoided);
    unawaited(_avoidedTalkgroupsStore.save(_avoidedTalkgroups));
    notifyListeners();
  }

  void allowTalkgroup(TalkgroupKey key) {
    if (!_avoidedTalkgroups.remove(key)) {
      return;
    }
    unawaited(_avoidedTalkgroupsStore.save(_avoidedTalkgroups));
    notifyListeners();
  }

  void clearAvoidedTalkgroups() {
    if (_avoidedTalkgroups.isEmpty) {
      return;
    }
    _avoidedTalkgroups.clear();
    unawaited(_avoidedTalkgroupsStore.save(_avoidedTalkgroups));
    notifyListeners();
  }

  void toggleHideNamedCalls() {
    setHideNamedCalls(!_hideNamedCalls);
  }

  void setHideNamedCalls(bool hide) {
    if (_hideNamedCalls == hide) {
      return;
    }
    _hideNamedCalls = hide;
    notifyListeners();
  }

  /// Clears visible and queued calls, paging state and any playback whose call
  /// is no longer present, while retaining pending calls.
  void clearCalls() {
    _callListGeneration += 1;
    _calls = _calls.clearCalls();
    final activePath = _playback.activePath;
    if (activePath != null && !_hasCallPath(activePath)) {
      _playback.stop();
    }
    notifyListeners();
  }

  bool _hasCallPath(String path) {
    for (final entry in <CallEntry>[
      ..._calls.completed.visible,
      ..._calls.completed.pending,
      ..._calls.completed.historyQueue,
    ]) {
      if (entry.path == path) {
        return true;
      }
    }
    for (final history in _unitCallHistories.values) {
      if (history.entries.any((entry) => entry.path == path)) {
        return true;
      }
    }
    return false;
  }

  /// Merges newly concluded calls held in the pending list into the visible
  /// list.
  void loadNewCalls() {
    if (_calls.completed.pending.isEmpty) {
      return;
    }
    _calls = _calls.loadNewCalls();
    notifyListeners();
  }

  SessionInfo? get session => _session;

  AllUnitsPreferences get allUnitsPreferences => _preferences;

  UnitQuery get unitQuery => _preferences.toQuery();

  UnitIdFormat get idFormat => _preferences.idFormat;

  /// Connected and not closed by the client's last `closed` event.
  bool get connected => bridge.connection.connected && !_linkClosed;

  String? get effectiveAccess =>
      hello?.access ?? connection.access ?? _session?.access;

  String? get effectiveUser => hello?.user ?? connection.user ?? _session?.user;

  bool get editLocked => _pendingSaveCompleter != null;

  bool get canStartEdit =>
      connected && effectiveAccess == 'control' && !editLocked;

  UnitKey? get savingUnitKey => _pendingSaveKey;

  bool isSavingUnit(UnitKey key) => _pendingSaveKey == key;

  List<UnitQueryRow> get filteredUnits => queryUnits(_catalogue, unitQuery);

  void start() {
    if (_started) {
      return;
    }
    _started = true;
    _subscription = bridge.events.listen(_onEvent);
    bridge.connect();
    unawaited(_refreshSession());
  }

  // ---------------------------------------------------------------------------
  // Preferences

  void setSystemFilter(int? systemId) {
    _updatePreferences(
      systemId == null
          ? _preferences.copyWith(clearSystemId: true)
          : _preferences.copyWith(systemId: systemId),
    );
  }

  void setNameFilter(UnitNameFilter filter) {
    _updatePreferences(_preferences.copyWith(nameStatus: filter));
  }

  void setSearchText(String text) {
    _updatePreferences(_preferences.copyWith(searchText: text));
  }

  void setIdFormat(UnitIdFormat format) {
    _updatePreferences(_preferences.copyWith(idFormat: format));
  }

  void toggleSort(UnitSortColumn column) {
    final sameColumn = _preferences.sortColumn == column;
    final direction = !sameColumn
        ? SortDirection.ascending
        : (_preferences.sortDirection == SortDirection.ascending
              ? SortDirection.descending
              : SortDirection.ascending);
    _updatePreferences(
      _preferences.copyWith(sortColumn: column, sortDirection: direction),
    );
  }

  void setColumnOrder(List<UnitColumn> order) {
    _updatePreferences(_preferences.copyWith(columnOrder: order));
  }

  void moveColumn(UnitColumn column, int toIndex) {
    final order = List<UnitColumn>.of(_preferences.columnOrder);
    final fromIndex = order.indexOf(column);
    if (fromIndex < 0) {
      return;
    }
    order.removeAt(fromIndex);
    final target = toIndex.clamp(0, order.length);
    if (target == fromIndex) {
      return;
    }
    order.insert(target, column);
    _updatePreferences(_preferences.copyWith(columnOrder: order));
  }

  void setColumnWidth(UnitColumn column, double width) {
    _updatePreferences(
      _preferences.copyWith(
        columnWidths: <UnitColumn, double>{
          ..._preferences.columnWidths,
          column: width,
        },
      ),
    );
  }

  void _updatePreferences(AllUnitsPreferences next) {
    if (next == _preferences) {
      return;
    }
    _preferences = next;
    unawaited(_preferencesStore.save(next));
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Editing

  /// Keeps an open editor's row in the catalogue across a greeting reset so a
  /// disconnect/reconnect does not unmount the draft.
  void registerOpenEditor(UnitKey key) {
    _openEditors[key] = (_openEditors[key] ?? 0) + 1;
  }

  void unregisterOpenEditor(UnitKey key) {
    final count = _openEditors[key];
    if (count == null) {
      return;
    }
    if (count <= 1) {
      _openEditors.remove(key);
    } else {
      _openEditors[key] = count - 1;
    }
  }

  /// Starts a single-unit registry refresh when an editor opens.
  void requestUnitRefresh(UnitKey key) {
    _refreshUnit(key);
  }

  /// Sends one `setUnitName` and waits for its matching `unitNameEdited`,
  /// protocol `error`, disconnect or timeout.
  Future<void> saveUnitName({required UnitKey key, required String name}) {
    if (_pendingSaveCompleter != null) {
      return Future<void>.error(
        const UnitNameSaveException('Another edit is already saving'),
      );
    }
    if (!connected) {
      return Future<void>.error(
        const UnitNameSaveException('Disconnected from the recorder'),
      );
    }
    if (effectiveAccess != 'control') {
      return Future<void>.error(
        const UnitNameSaveException('Editing needs control access'),
      );
    }
    final shortName = _catalogue.systems.shortNameForId(key.systemId);
    if (shortName == null) {
      return Future<void>.error(const UnitNameSaveException('Unknown system'));
    }
    final trimmed = name.trim();
    final completer = Completer<void>();
    _pendingSaveKey = key;
    _pendingSaveName = trimmed;
    _pendingSaveCompleter = completer;
    _pendingSaveTimer = Timer(saveTimeout, () {
      if (identical(_pendingSaveCompleter, completer)) {
        _failPendingSave('Timed out saving unit name');
      }
    });
    try {
      bridge.setUnitName(system: shortName, unit: key.unit, name: trimmed);
    } on Object catch (error) {
      if (identical(_pendingSaveCompleter, completer)) {
        _failPendingSave('Could not send unit name: $error');
      }
    }
    notifyListeners();
    return completer.future;
  }

  void _failPendingSave(String message) {
    final completer = _pendingSaveCompleter;
    if (completer == null) {
      return;
    }
    _pendingSaveTimer?.cancel();
    _pendingSaveTimer = null;
    _pendingSaveKey = null;
    _pendingSaveName = null;
    _pendingSaveCompleter = null;
    if (!completer.isCompleted) {
      completer.completeError(UnitNameSaveException(message));
    }
    notifyListeners();
  }

  void _completePendingSaveIfMatches(Map<String, dynamic> message) {
    final completer = _pendingSaveCompleter;
    final key = _pendingSaveKey;
    final expectedName = _pendingSaveName;
    if (completer == null || key == null) {
      return;
    }
    final systemId = _catalogue.systems.idForShortName(
      asString(message['system']) ?? '',
    );
    final unit = asInt(message['unit']);
    final name = (asString(message['name']) ?? '').trim();
    if (systemId != key.systemId || unit != key.unit || name != expectedName) {
      return;
    }
    _pendingSaveTimer?.cancel();
    _pendingSaveTimer = null;
    _pendingSaveKey = null;
    _pendingSaveName = null;
    _pendingSaveCompleter = null;
    if (!completer.isCompleted) {
      completer.complete();
    }
  }

  // ---------------------------------------------------------------------------
  // Bridge events

  void _onEvent(RecorderEvent event) {
    if (_disposed) {
      return;
    }
    switch (event) {
      case RecorderConnectionChanged():
        if (event.connected) {
          _linkClosed = false;
          unawaited(_refreshSession());
          if (!_greetingStartedForConnection && bridge.hello != null) {
            _startGreeting();
          }
        } else {
          _linkClosed = true;
          _greetingStartedForConnection = false;
          _greetingResetPending = true;
          _greetingGeneration += 1;
          _unitCallHistories.clear();
          _unitDetailLoads.clear();
          _playback.cancelEditPause();
          _failPendingSave('Disconnected from the recorder');
        }
        notifyListeners();
      case RecorderMessageReceived():
        _messageCount += 1;
        _handleMessage(event.message, event.type);
      case RecorderClosed():
        _lastClosedReason = event.reason;
        _linkClosed = true;
        _greetingStartedForConnection = false;
        _greetingResetPending = true;
        _greetingGeneration += 1;
        _unitCallHistories.clear();
        _unitDetailLoads.clear();
        _playback.cancelEditPause();
        _failPendingSave('Connection closed while saving');
        notifyListeners();
      case RecorderAudioChanged():
        _playback.handleAudioEvent(event);
    }
  }

  void _onPlaybackChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _resetGreetingStateIfPending() {
    if (!_greetingResetPending) {
      return;
    }
    _catalogue = _catalogue.resetSession(preserveUnits: _openEditors.keys);
    _catalogueLoaded = false;
    _callListGeneration += 1;
    _calls = CallsState();
    _unitCallHistories.clear();
    _unitDetailLoads.clear();
    _statusNowS = null;
    _greetingResetPending = false;
  }

  void _handleMessage(Map<String, dynamic> message, String? type) {
    switch (type ?? asString(message['type'])) {
      case 'hello':
        _resetGreetingStateIfPending();
        _startGreeting();
        notifyListeners();
      case 'config':
        _resetGreetingStateIfPending();
        _catalogue = _catalogue.withConfigMessage(message);
        _validateStoredSystem();
        notifyListeners();
      case 'status':
        _catalogue = _catalogue.withStatusMessage(message);
        final status = message['status'] is Map
            ? mapValue(message['status'])
            : message;
        _statusNowS =
            doubleValue(status['nowS']) ?? doubleValue(status['now_s']);
        _calls = _calls.applyStatusMessage(message, _catalogue.systems);
        notifyListeners();
      case 'unitNames':
        _catalogue = _catalogue.withUnitNamesMessage(message);
        notifyListeners();
      case 'unitAlias':
        _catalogue = _catalogue.withAliasMessage(message);
        notifyListeners();
      case 'units':
        _catalogue = _catalogue.withAliasesCsvMessage(message);
        notifyListeners();
      case 'talkgroups':
        _catalogue = _catalogue.withTalkgroupsMessage(message);
        _catalogueLoaded = true;
        notifyListeners();
      case 'mdcUnits':
        _catalogue = _catalogue.withMdcUnitsMessage(message);
        notifyListeners();
      case 'history':
        final entries = <CallEntry>[];
        final rawEntries = message['entries'];
        if (rawEntries is List) {
          for (final raw in rawEntries) {
            if (raw is Map) {
              entries.add(CallEntry.fromJson(asStringMap(raw)));
            }
          }
        }
        final dropped = <DroppedCall>[];
        for (final raw in listValue(message['dropped'])) {
          if (raw is Map) {
            dropped.add(
              DroppedCall.fromJson(asStringMap(raw), _catalogue.systems),
            );
          }
        }
        _catalogue = _catalogue.withCalls(entries);
        final listedEntries = entries
            .where((entry) => !_isCallAvoided(entry))
            .toList(growable: false);
        _calls = CallsState.fromGreeting(
          listedEntries,
          nextCursor: asString(message['next']),
          dropped: dropped,
        );
        notifyListeners();
      case 'concluded':
        final rawEntry = message['entry'];
        if (rawEntry is Map) {
          final entry = CallEntry.fromJson(asStringMap(rawEntry));
          _catalogue = _catalogue.withCall(entry);
          _calls = _calls.applyConcluded(
            entry,
            includeInCompleted: !_isCallAvoided(entry),
          );
          _refreshNewCallUnits(entry);
          notifyListeners();
        }
      case 'callDropped':
        _calls = _calls.applyDroppedMessage(message, _catalogue.systems);
        notifyListeners();
      case 'unitNameEdited':
        _catalogue = _catalogue.withUnitNameEditedMessage(message);
        _completePendingSaveIfMatches(message);
        notifyListeners();
      case 'radioResult':
        if (_appliedRadioResults.remove(message)) {
          return;
        }
        _applyRadioResult(message);
      case 'error':
        final errorText = asString(message['message']);
        _lastError = errorText;
        _failPendingSave(errorText ?? 'Recorder error');
        notifyListeners();
      default:
        notifyListeners();
    }
  }

  /// Loads the next 100 older calls from greeting history, then from the
  /// `callsQuery` cursor.
  Future<void> loadOlderCalls() async {
    if (_calls.completed.loadingOlder || !_calls.completed.canLoadOlder) {
      return;
    }
    if (_calls.completed.historyQueue.isNotEmpty) {
      _calls = _calls.revealOlderHistory();
      notifyListeners();
      return;
    }
    final cursor = _calls.completed.queryCursor;
    if (cursor == null) {
      return;
    }
    final generation = _greetingGeneration;
    final callListGeneration = _callListGeneration;
    final pageSize = _calls.completed.pageSize;
    _calls = _calls.beginOlderQuery();
    notifyListeners();
    try {
      final result = await bridge.callsQuery(
        CallsQuery(cursor: cursor, limit: pageSize),
      );
      if (_disposed ||
          generation != _greetingGeneration ||
          callListGeneration != _callListGeneration) {
        return;
      }
      if (result.error != null) {
        _calls = _calls.applyOlderPage(error: result.error);
      } else {
        final entries = <CallEntry>[
          for (final raw in result.entries) CallEntry.fromJson(raw),
        ];
        _catalogue = _catalogue.withCalls(entries);
        final listedEntries = entries
            .where((entry) => !_isCallAvoided(entry))
            .toList(growable: false);
        _calls = _calls.applyOlderPage(
          entries: listedEntries,
          next: result.next,
        );
      }
    } on Object catch (error) {
      if (_disposed ||
          generation != _greetingGeneration ||
          callListGeneration != _callListGeneration) {
        return;
      }
      final message = error is RecorderBridgeException
          ? error.message
          : 'Older calls are unavailable';
      _calls = _calls.applyOlderPage(error: message);
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Per-unit details and call history

  static const int _unitCallPageSize = 5;

  /// Loads the unit's registry detail and the first page of its call history.
  Future<void> loadUnitDetails(UnitKey key) {
    if (_disposed) {
      return Future<void>.value();
    }
    final inFlight = _unitDetailLoads[key];
    if (inFlight != null) {
      return inFlight;
    }
    final existing = _unitCallHistories[key];
    if (existing != null &&
        existing.loaded &&
        !existing.loading &&
        !existing.loadingMore) {
      return Future<void>.value();
    }
    if (existing != null && (existing.loading || existing.loadingMore)) {
      return Future<void>.value();
    }
    late final Future<void> future;
    future = _loadUnitDetails(key).whenComplete(() {
      if (identical(_unitDetailLoads[key], future)) {
        _unitDetailLoads.remove(key);
      }
    });
    _unitDetailLoads[key] = future;
    return future;
  }

  Future<void> _loadUnitDetails(UnitKey key) async {
    final shortName = _catalogue.systems.shortNameForId(key.systemId);
    if (shortName == null || !connected) {
      final message = shortName == null
          ? 'Unknown system'
          : 'Disconnected from the recorder';
      _unitCallHistories[key] =
          (_unitCallHistories[key] ?? UnitCallHistory.empty).copyWith(
            loading: false,
            loadingMore: false,
            error: message,
          );
      notifyListeners();
      return;
    }
    final generation = _greetingGeneration;
    final existing = _unitCallHistories[key] ?? UnitCallHistory.empty;
    _unitCallHistories[key] = existing.copyWith(
      loading: true,
      loadingMore: false,
      clearError: true,
    );
    notifyListeners();
    await Future.wait<void>(<Future<void>>[
      _fetchUnitDetail(key, shortName, generation),
      _loadUnitFirstPage(key, shortName, generation),
    ]);
  }

  Future<void> _fetchUnitDetail(
    UnitKey key,
    String shortName,
    int generation,
  ) async {
    if (_unitQueriesInFlight.contains(key)) {
      return;
    }
    _unitQueriesInFlight.add(key);
    final startedAt = _catalogue.beginRequest();
    final query = buildUnitQuery(shortName: shortName, unit: key.unit);
    try {
      final message = await bridge.radioQuery(query.toQueryJson);
      if (_disposed || generation != _greetingGeneration) {
        return;
      }
      _applyRadioResult(message, startedAtRevision: startedAt.revision);
    } on Object {
      // Calls history still loads when the detail query fails.
    } finally {
      _unitQueriesInFlight.remove(key);
    }
  }

  Future<void> _loadUnitFirstPage(
    UnitKey key,
    String shortName,
    int generation,
  ) async {
    try {
      final result = await bridge.callsQuery(
        CallsQuery(system: shortName, unit: key.unit, limit: _unitCallPageSize),
      );
      if (_disposed || generation != _greetingGeneration) {
        return;
      }
      final current = _unitCallHistories[key];
      if (current == null) {
        return;
      }
      if (result.error != null) {
        _unitCallHistories[key] = current.copyWith(
          loading: false,
          loadingMore: false,
          loaded: false,
          error: result.error,
        );
        notifyListeners();
        return;
      }
      final entries = <CallEntry>[
        for (final raw in result.entries) CallEntry.fromJson(raw),
      ];
      if (entries.isNotEmpty) {
        _catalogue = _catalogue.withCalls(entries);
      }
      _unitCallHistories[key] = UnitCallHistory(
        entries: _mergeUnitCallEntries(current.entries, entries),
        cursor: result.next,
        loading: false,
        loadingMore: false,
        loaded: true,
      );
      notifyListeners();
    } on Object catch (error) {
      if (_disposed || generation != _greetingGeneration) {
        return;
      }
      final current = _unitCallHistories[key];
      if (current == null) {
        return;
      }
      final message = error is RecorderBridgeException
          ? error.message
          : 'Unit calls are unavailable';
      _unitCallHistories[key] = current.copyWith(
        loading: false,
        loadingMore: false,
        loaded: false,
        error: message,
      );
      notifyListeners();
    }
  }

  /// Loads the next page of the unit's call history using its stored cursor.
  Future<void> loadMoreUnitCalls(UnitKey key) async {
    if (_disposed) {
      return;
    }
    final state = _unitCallHistories[key];
    if (state == null || !state.hasMore || state.loading || state.loadingMore) {
      return;
    }
    final cursor = state.cursor;
    if (cursor == null || cursor.isEmpty) {
      return;
    }
    final shortName = _catalogue.systems.shortNameForId(key.systemId);
    if (shortName == null) {
      return;
    }
    if (!connected) {
      _unitCallHistories[key] = state.copyWith(
        loading: false,
        loadingMore: false,
        error: 'Disconnected from the recorder',
      );
      notifyListeners();
      return;
    }
    final generation = _greetingGeneration;
    _unitCallHistories[key] = state.copyWith(
      loading: true,
      loadingMore: true,
      clearError: true,
    );
    notifyListeners();
    try {
      final result = await bridge.callsQuery(
        CallsQuery(
          system: shortName,
          unit: key.unit,
          cursor: cursor,
          limit: _unitCallPageSize,
        ),
      );
      if (_disposed || generation != _greetingGeneration) {
        return;
      }
      final current = _unitCallHistories[key];
      if (current == null) {
        return;
      }
      if (result.error != null) {
        _unitCallHistories[key] = current.copyWith(
          loading: false,
          loadingMore: false,
          error: result.error,
        );
        notifyListeners();
        return;
      }
      final entries = <CallEntry>[
        for (final raw in result.entries) CallEntry.fromJson(raw),
      ];
      if (entries.isNotEmpty) {
        _catalogue = _catalogue.withCalls(entries);
      }
      _unitCallHistories[key] = UnitCallHistory(
        entries: _mergeUnitCallEntries(current.entries, entries),
        cursor: result.next,
        loading: false,
        loadingMore: false,
        loaded: true,
      );
      notifyListeners();
    } on Object catch (error) {
      if (_disposed || generation != _greetingGeneration) {
        return;
      }
      final current = _unitCallHistories[key];
      if (current == null) {
        return;
      }
      final message = error is RecorderBridgeException
          ? error.message
          : 'Unit calls are unavailable';
      _unitCallHistories[key] = current.copyWith(
        loading: false,
        loadingMore: false,
        error: message,
      );
      notifyListeners();
    }
  }

  List<CallEntry> _mergeUnitCallEntries(
    Iterable<CallEntry> current,
    Iterable<CallEntry> incoming,
  ) {
    final byPath = <String, CallEntry>{};
    for (final entry in current) {
      byPath.putIfAbsent(entry.path, () => entry);
    }
    for (final entry in incoming) {
      byPath.putIfAbsent(entry.path, () => entry);
    }
    final merged = byPath.values.toList(growable: false);
    merged.sort(compareCallsNewestFirst);
    return List<CallEntry>.unmodifiable(merged);
  }

  // ---------------------------------------------------------------------------
  // Greeting, session and registry

  void _startGreeting() {
    _greetingStartedForConnection = true;
    final generation = ++_greetingGeneration;
    _unitCallHistories.clear();
    _unitDetailLoads.clear();
    unawaited(_refreshSession());
    unawaited(_loadRegistry(generation));
  }

  Future<void> _refreshSession() async {
    final request = ++_sessionRequest;
    try {
      final info = await bridge.session();
      if (_disposed || request != _sessionRequest) {
        return;
      }
      _session = info;
      notifyListeners();
    } on Object {
      if (_disposed || request != _sessionRequest) {
        return;
      }
      // Session details are supporting information; browsing still works.
    }
  }

  Future<void> _loadRegistry(int generation) async {
    try {
      final summaryMessage = await bridge.radioQuery(<String, dynamic>{
        'what': 'summary',
      });
      if (_disposed || generation != _greetingGeneration) {
        return;
      }
      _applyRadioResult(summaryMessage);
      final summary = RegistrySummary.fromMessage(summaryMessage);
      final systems = _catalogue.systems.byId.values.toList(growable: false);
      for (final system in systems) {
        if (_disposed || generation != _greetingGeneration) {
          return;
        }
        final plan = planRegistryBulkLoad(
          shortName: system.shortName,
          caps: summary.caps,
          summaryUnits: summary.systems[system.shortName]?.units,
        );
        final message = await bridge.radioQuery(plan.toQueryJson());
        if (_disposed || generation != _greetingGeneration) {
          return;
        }
        _applyRadioResult(message);
      }
    } on Object {
      // Queries fail on disconnect; the next greeting asks again.
    }
  }

  void _applyRadioResult(
    Map<String, dynamic> message, {
    int? startedAtRevision,
  }) {
    if (!_appliedRadioResults.add(message)) {
      return;
    }
    final what = asString(message['what']);
    var changed = false;
    switch (what) {
      case 'summary':
        _catalogue = _catalogue.withRegistrySummaryMessage(message);
        changed = true;
      case 'units':
        _catalogue = _catalogue.withRegistryUnitsMessage(message);
        changed = true;
      case 'unit':
        _catalogue = _catalogue.withRegistryUnitMessage(
          message,
          startedAtRevision: startedAtRevision,
        );
        changed = true;
    }
    if (changed) {
      notifyListeners();
    }
  }

  void _refreshUnit(UnitKey key) {
    if (_disposed || !connected) {
      return;
    }
    if (_unitQueriesInFlight.contains(key)) {
      return;
    }
    final shortName = _catalogue.systems.shortNameForId(key.systemId);
    if (shortName == null) {
      return;
    }
    _unitQueriesInFlight.add(key);
    final startedAt = _catalogue.beginRequest();
    final query = buildUnitQuery(shortName: shortName, unit: key.unit);
    unawaited(_runUnitQuery(key, query, startedAt.revision));
  }

  Future<void> _runUnitQuery(
    UnitKey key,
    FirstUnitQuery query,
    int startedAtRevision,
  ) async {
    try {
      final message = await bridge.radioQuery(query.toQueryJson);
      if (_disposed) {
        return;
      }
      _applyRadioResult(message, startedAtRevision: startedAtRevision);
    } on Object {
      // Disconnected while the query was in flight.
    } finally {
      _unitQueriesInFlight.remove(key);
    }
  }

  void _refreshNewCallUnits(CallEntry entry) {
    final systemId = entry.record.systemIdIn(_catalogue.systems);
    if (systemId == null) {
      return;
    }
    final units = <int>{for (final source in entry.record.srcList) source.src};
    for (final unit in units) {
      final key = UnitKey(systemId, unit);
      final existing = _catalogue.unit(key);
      if (existing == null || existing.registry == null) {
        _refreshUnit(key);
      }
    }
  }

  void _validateStoredSystem() {
    final stored = _preferences.systemId;
    if (stored == null ||
        _catalogue.systems.byId.isEmpty ||
        _catalogue.systems.byId.containsKey(stored)) {
      return;
    }
    _preferences = _preferences.copyWith(clearSystemId: true);
    unawaited(_preferencesStore.save(_preferences));
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _pendingSaveTimer?.cancel();
    final pending = _pendingSaveCompleter;
    _pendingSaveTimer = null;
    _pendingSaveKey = null;
    _pendingSaveName = null;
    _pendingSaveCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        const UnitNameSaveException('Application closed while saving'),
      );
    }
    _subscription?.cancel();
    _playback.removeListener(_onPlaybackChanged);
    _playback.dispose();
    bridge.dispose();
    super.dispose();
  }
}
