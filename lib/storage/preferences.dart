import 'dart:async';
import 'dart:convert';

import '../domain/unit_columns.dart';
import '../domain/unit_format.dart';
import '../domain/unit_key.dart';
import '../domain/unit_query.dart';

const int allUnitsPreferencesVersion = 1;

/// Single browser-storage key holding the versioned All Units preferences.
const String allUnitsPreferencesStorageKey = 'trp-quick-edit.all-units';

/// Persisted All Units view preferences.
class AllUnitsPreferences {
  const AllUnitsPreferences({
    this.systemId,
    this.nameStatus = UnitNameFilter.all,
    this.searchText = '',
    this.sortColumn = UnitSortColumn.id,
    this.sortDirection = SortDirection.ascending,
    this.idFormat = UnitIdFormat.decimal,
    this.columnOrder = defaultUnitColumnOrder,
    this.columnWidths = defaultUnitColumnWidths,
  });

  static const AllUnitsPreferences defaults = AllUnitsPreferences();

  /// Stable system id; null means all systems. Never a short name.
  final int? systemId;
  final UnitNameFilter nameStatus;
  final String searchText;
  final UnitSortColumn sortColumn;
  final SortDirection sortDirection;
  final UnitIdFormat idFormat;
  final List<UnitColumn> columnOrder;
  final Map<UnitColumn, double> columnWidths;

  UnitQuery toQuery() {
    return UnitQuery(
      systemId: systemId,
      nameFilter: nameStatus,
      searchText: searchText,
      sortColumn: sortColumn,
      sortDirection: sortDirection,
    );
  }

  factory AllUnitsPreferences.fromQuery(
    UnitQuery query, {
    UnitIdFormat idFormat = UnitIdFormat.decimal,
  }) {
    return AllUnitsPreferences(
      systemId: query.systemId,
      nameStatus: query.nameFilter,
      searchText: query.searchText,
      sortColumn: query.sortColumn,
      sortDirection: query.sortDirection,
      idFormat: idFormat,
    );
  }

  AllUnitsPreferences copyWith({
    int? systemId,
    bool clearSystemId = false,
    UnitNameFilter? nameStatus,
    String? searchText,
    UnitSortColumn? sortColumn,
    SortDirection? sortDirection,
    UnitIdFormat? idFormat,
    List<UnitColumn>? columnOrder,
    Map<UnitColumn, double>? columnWidths,
  }) {
    return AllUnitsPreferences(
      systemId: clearSystemId ? null : (systemId ?? this.systemId),
      nameStatus: nameStatus ?? this.nameStatus,
      searchText: searchText ?? this.searchText,
      sortColumn: sortColumn ?? this.sortColumn,
      sortDirection: sortDirection ?? this.sortDirection,
      idFormat: idFormat ?? this.idFormat,
      columnOrder: columnOrder == null
          ? this.columnOrder
          : normalizeUnitColumnOrder(columnOrder),
      columnWidths: columnWidths == null
          ? this.columnWidths
          : normalizeUnitColumnWidths(columnWidths),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'version': allUnitsPreferencesVersion,
      if (systemId != null) 'systemId': systemId,
      'nameStatus': nameStatus.name,
      'searchText': searchText,
      'sortColumn': sortColumn.name,
      'sortDirection': sortDirection == SortDirection.ascending
          ? 'asc'
          : 'desc',
      'idFormat': idFormat.name,
      'columns': <String>[for (final column in columnOrder) column.storageId],
      'widths': <String, double>{
        for (final entry in columnWidths.entries)
          entry.key.storageId: entry.value,
      },
    };
  }

  @override
  bool operator ==(Object other) {
    return other is AllUnitsPreferences &&
        other.systemId == systemId &&
        other.nameStatus == nameStatus &&
        other.searchText == searchText &&
        other.sortColumn == sortColumn &&
        other.sortDirection == sortDirection &&
        other.idFormat == idFormat &&
        _unitColumnListEquals(other.columnOrder, columnOrder) &&
        _unitColumnWidthsEqual(other.columnWidths, columnWidths);
  }

  @override
  int get hashCode => Object.hash(
    systemId,
    nameStatus,
    searchText,
    sortColumn,
    sortDirection,
    idFormat,
    Object.hashAll(columnOrder),
    Object.hashAll(<double>[
      for (final column in UnitColumn.values)
        (columnWidths[column] ?? column.defaultWidth).toDouble(),
    ]),
  );
}

bool _unitColumnListEquals(List<UnitColumn> a, List<UnitColumn> b) {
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

bool _unitColumnWidthsEqual(
  Map<UnitColumn, double> a,
  Map<UnitColumn, double> b,
) {
  for (final column in UnitColumn.values) {
    final aWidth = a[column] ?? column.defaultWidth;
    final bWidth = b[column] ?? column.defaultWidth;
    if (aWidth != bWidth) {
      return false;
    }
  }
  return true;
}

String encodeAllUnitsPreferences(AllUnitsPreferences preferences) {
  return jsonEncode(preferences.toJson());
}

/// Parses stored preferences defensively.
///
/// Invalid JSON, a missing/unknown version or a non-object value fall back to
/// [AllUnitsPreferences.defaults]. Invalid individual fields fall back to that
/// field's default while valid siblings are kept. When [systems] is given, a
/// system id that is no longer configured is ignored (all systems); a system
/// renamed in configuration keeps its stable id.
AllUnitsPreferences decodeAllUnitsPreferences(
  String? raw, {
  SystemDirectory? systems,
}) {
  if (raw == null || raw.trim().isEmpty) {
    return AllUnitsPreferences.defaults;
  }

  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return AllUnitsPreferences.defaults;
  }
  if (decoded is! Map) {
    return AllUnitsPreferences.defaults;
  }
  final json = decoded.map((key, value) => MapEntry(key.toString(), value));
  if (json['version'] != allUnitsPreferencesVersion) {
    return AllUnitsPreferences.defaults;
  }

  int? systemId;
  final rawSystemId = json['systemId'];
  if (rawSystemId is int && rawSystemId >= 0) {
    systemId = rawSystemId;
  }
  if (systemId != null &&
      systems != null &&
      !systems.byId.containsKey(systemId)) {
    systemId = null;
  }

  final rawNameStatus = json['nameStatus'];
  final nameStatus = _nameFilterValues[rawNameStatus];

  final rawSearch = json['searchText'];
  final searchText = rawSearch is String ? rawSearch : '';

  final rawSortColumn = json['sortColumn'];
  final sortColumn = _sortColumnValues[rawSortColumn];

  final rawDirection = json['sortDirection'];
  final sortDirection = switch (rawDirection) {
    'asc' || 'ascending' => SortDirection.ascending,
    'desc' || 'descending' => SortDirection.descending,
    _ => SortDirection.ascending,
  };

  final rawIdFormat = json['idFormat'];
  final idFormat = switch (rawIdFormat) {
    'hex' => UnitIdFormat.hex,
    'decimal' => UnitIdFormat.decimal,
    _ => UnitIdFormat.decimal,
  };

  final rawColumns = json['columns'];
  var columnOrder = defaultUnitColumnOrder;
  if (rawColumns is List) {
    final parsed = <UnitColumn>[];
    final seen = <UnitColumn>{};
    for (final raw in rawColumns) {
      if (raw is! String) {
        continue;
      }
      final column = UnitColumn.fromId(raw);
      if (column != null && seen.add(column)) {
        parsed.add(column);
      }
    }
    columnOrder = normalizeUnitColumnOrder(parsed);
  }

  final rawWidths = json['widths'];
  final widths = Map<UnitColumn, double>.of(defaultUnitColumnWidths);
  if (rawWidths is Map) {
    for (final entry in rawWidths.entries) {
      final column = UnitColumn.fromId(entry.key.toString());
      if (column == null) {
        continue;
      }
      final raw = entry.value;
      if (raw is num && raw.isFinite) {
        widths[column] = clampUnitColumnWidth(column, raw.toDouble());
      } else {
        widths[column] = column.defaultWidth;
      }
    }
  }

  return AllUnitsPreferences(
    systemId: systemId,
    nameStatus: nameStatus ?? UnitNameFilter.all,
    searchText: searchText,
    sortColumn: sortColumn ?? UnitSortColumn.id,
    sortDirection: sortDirection,
    idFormat: idFormat,
    columnOrder: columnOrder,
    columnWidths: normalizeUnitColumnWidths(widths),
  );
}

const Map<Object?, UnitNameFilter> _nameFilterValues =
    <Object?, UnitNameFilter>{
      'all': UnitNameFilter.all,
      'named': UnitNameFilter.named,
      'unnamed': UnitNameFilter.unnamed,
    };

const Map<Object?, UnitSortColumn> _sortColumnValues =
    <Object?, UnitSortColumn>{
      'id': UnitSortColumn.id,
      'name': UnitSortColumn.name,
      'lastHeard': UnitSortColumn.lastHeard,
      'patternName': UnitSortColumn.patternName,
      'lastTalkgroup': UnitSortColumn.lastTalkgroup,
    };

/// Synchronous read with an asynchronous write, matching browser storage.
abstract interface class PreferenceStorage {
  String? readString(String key);

  Future<void> writeString(String key, String value);
}

/// In-memory storage for tests and non-browser use.
class MemoryPreferenceStorage implements PreferenceStorage {
  final Map<String, String> _values = <String, String>{};

  @override
  String? readString(String key) => _values[key];

  @override
  Future<void> writeString(String key, String value) async {
    _values[key] = value;
  }
}

/// Loads and saves one versioned All Units preferences value.
///
/// [save] returns a future the UI does not need to await. Writes are queued so
/// rapid changes cannot finish out of order.
class AllUnitsPreferencesStore {
  AllUnitsPreferencesStore(this.storage, {SystemDirectory? systems})
    : systems = systems ?? SystemDirectory.empty;

  final PreferenceStorage storage;
  final SystemDirectory systems;
  Future<void> _writeQueue = Future<void>.value();

  AllUnitsPreferences load({SystemDirectory? systems}) {
    final value = storage.readString(allUnitsPreferencesStorageKey);
    return decodeAllUnitsPreferences(value, systems: systems ?? this.systems);
  }

  /// Schedules a non-blocking write of the complete preferences value.
  Future<void> save(AllUnitsPreferences preferences) {
    final encoded = encodeAllUnitsPreferences(preferences);
    _writeQueue = _writeQueue.then((_) async {
      try {
        await storage.writeString(allUnitsPreferencesStorageKey, encoded);
      } catch (_) {
        // Storage can be unavailable or full; browsing still works.
      }
    });
    return _writeQueue;
  }

  Future<void> get whenIdle => _writeQueue;
}
