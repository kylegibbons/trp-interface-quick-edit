import 'name_resolver.dart';
import 'unit_catalogue.dart';
import 'unit_format.dart';
import 'unit_key.dart';

/// Name-status filter for the All Units view.
///
/// `named` and `unnamed` refer to an explicit own row, not to an inherited
/// pattern or OTA alias. An explicit empty own row still counts as explicit.
enum UnitNameFilter { all, named, unnamed }

enum UnitSortColumn { id, name, lastHeard, patternName, lastTalkgroup }

enum SortDirection { ascending, descending }

/// Immutable All Units query parameters independent of display formatting.
class UnitQuery {
  const UnitQuery({
    this.systemId,
    this.nameFilter = UnitNameFilter.all,
    this.searchText = '',
    this.sortColumn = UnitSortColumn.id,
    this.sortDirection = SortDirection.ascending,
  });

  static const UnitQuery defaults = UnitQuery();

  /// Stable system id, or null for all systems.
  final int? systemId;
  final UnitNameFilter nameFilter;
  final String searchText;
  final UnitSortColumn sortColumn;
  final SortDirection sortDirection;

  bool get isDefault =>
      systemId == null &&
      nameFilter == UnitNameFilter.all &&
      searchText.trim().isEmpty &&
      sortColumn == UnitSortColumn.id &&
      sortDirection == SortDirection.ascending;

  UnitQuery copyWith({
    int? systemId,
    bool clearSystemId = false,
    UnitNameFilter? nameFilter,
    String? searchText,
    UnitSortColumn? sortColumn,
    SortDirection? sortDirection,
  }) {
    return UnitQuery(
      systemId: clearSystemId ? null : (systemId ?? this.systemId),
      nameFilter: nameFilter ?? this.nameFilter,
      searchText: searchText ?? this.searchText,
      sortColumn: sortColumn ?? this.sortColumn,
      sortDirection: sortDirection ?? this.sortDirection,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is UnitQuery &&
        other.systemId == systemId &&
        other.nameFilter == nameFilter &&
        other.searchText == searchText &&
        other.sortColumn == sortColumn &&
        other.sortDirection == sortDirection;
  }

  @override
  int get hashCode =>
      Object.hash(systemId, nameFilter, searchText, sortColumn, sortDirection);
}

/// A catalogue unit with resolved names, prepared for filtering and sorting.
class UnitQueryRow {
  const UnitQueryRow({
    required this.key,
    required this.name,
    required this.alias,
    required this.lastHeard,
    required this.transmissions,
    required this.isMdc,
    this.lastTalkgroupId,
    this.lastTalkgroupName,
  });

  final UnitKey key;
  final ResolvedName name;

  /// Raw OTA alias, if any, even when an explicit or pattern name wins.
  final String? alias;
  final int? lastHeard;
  final int transmissions;
  final bool isMdc;
  final int? lastTalkgroupId;
  final String? lastTalkgroupName;

  String get currentName => name.currentName;
  String? get explicitName => name.explicitName;
  String? get patternName => name.patternName;
  NameSource get nameSource => name.source;

  String get decimalId => formatUnitIdDecimal(key.unit);

  /// Uppercase `0x`-prefixed HEX ID.
  String get hexId => formatUnitIdHex(key.unit);

  String displayId({UnitIdFormat format = UnitIdFormat.decimal}) {
    return formatUnitId(key.unit, format: format, isMdc: isMdc);
  }
}

/// Resolves one catalogue unit into a query row.
UnitQueryRow unitQueryRowFor(UnitCatalogue catalogue, UnitKey key) {
  final unit = catalogue.units[key];
  final lastTalkgroupId = unit?.lastTalkgroupId;
  return UnitQueryRow(
    key: key,
    name: catalogue.resolveName(key),
    alias: catalogue.aliasFor(key),
    lastHeard: unit?.lastHeard,
    transmissions: unit?.transmissions ?? 0,
    isMdc: catalogue.isMdc(key),
    lastTalkgroupId: lastTalkgroupId,
    lastTalkgroupName: catalogue.resolveTalkgroupName(
      key.systemId,
      lastTalkgroupId,
      fallback: unit?.lastTalkgroupName,
    ),
  );
}

/// Whether [row] matches the trimmed, case-insensitive search text.
///
/// The search indexes the decimal ID, the `0x`-prefixed HEX ID, the current
/// name, the explicit name and the OTA alias. A query starting with `0x`
/// (case-insensitive) matches only the prefixed HEX ID. A plain numeric query
/// matches both ID representations, so it can find the decimal unit and the
/// unit whose HEX spelling contains those digits. A numeric query still
/// searches names too.
bool unitMatchesSearch(UnitQueryRow row, String searchText) {
  final query = searchText.trim().toLowerCase();
  if (query.isEmpty) {
    return true;
  }

  final hexWithPrefix = row.hexId.toLowerCase();
  if (query.startsWith('0x')) {
    return hexWithPrefix.contains(query);
  }

  final names = <String>[
    row.currentName,
    row.explicitName ?? '',
    row.patternName ?? '',
    row.lastTalkgroupName ?? '',
    row.alias ?? '',
  ];
  for (final value in names) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty && trimmed.toLowerCase().contains(query)) {
      return true;
    }
  }

  final hexDigits = hexWithPrefix.substring(2);
  return row.decimalId.contains(query) || hexDigits.contains(query);
}

bool unitMatchesQuery(UnitQueryRow row, UnitQuery query) {
  if (query.systemId != null && row.key.systemId != query.systemId) {
    return false;
  }
  switch (query.nameFilter) {
    case UnitNameFilter.all:
      break;
    case UnitNameFilter.named:
      if (!row.name.hasExplicit) {
        return false;
      }
    case UnitNameFilter.unnamed:
      if (row.name.hasExplicit) {
        return false;
      }
  }
  return unitMatchesSearch(row, query.searchText);
}

/// Fixed ascending tie-breaker: numeric unit ID, then stable system id.
int _compareKeys(UnitQueryRow a, UnitQueryRow b) {
  final byUnit = a.key.unit.compareTo(b.key.unit);
  if (byUnit != 0) {
    return byUnit;
  }
  return a.key.systemId.compareTo(b.key.systemId);
}

int _applyDirection(int comparison, SortDirection direction) {
  if (comparison == 0) {
    return 0;
  }
  return direction == SortDirection.ascending ? comparison : -comparison;
}

/// Total, deterministic ordering for unit rows.
///
/// Equal names tie by numeric unit ID and then system id. Missing last-heard
/// times always sort after known times in both directions, and equal times tie
/// by numeric unit ID and then system id.
int compareUnitQueryRows(
  UnitQueryRow a,
  UnitQueryRow b, {
  required UnitSortColumn column,
  required SortDirection direction,
}) {
  switch (column) {
    case UnitSortColumn.id:
      final byId = a.key.unit.compareTo(b.key.unit);
      if (byId != 0) {
        return _applyDirection(byId, direction);
      }
      return a.key.systemId.compareTo(b.key.systemId);
    case UnitSortColumn.name:
      final byName = (a.explicitName ?? '').toLowerCase().compareTo(
        (b.explicitName ?? '').toLowerCase(),
      );
      if (byName != 0) {
        return _applyDirection(byName, direction);
      }
      return _compareKeys(a, b);
    case UnitSortColumn.lastHeard:
      final aTime = a.lastHeard;
      final bTime = b.lastHeard;
      if (aTime == null && bTime == null) {
        return _compareKeys(a, b);
      }
      if (aTime == null) {
        return 1;
      }
      if (bTime == null) {
        return -1;
      }
      final byTime = aTime.compareTo(bTime);
      if (byTime != 0) {
        return _applyDirection(byTime, direction);
      }
      return _compareKeys(a, b);
    case UnitSortColumn.patternName:
      final byPattern = (a.patternName ?? '').toLowerCase().compareTo(
        (b.patternName ?? '').toLowerCase(),
      );
      if (byPattern != 0) {
        return _applyDirection(byPattern, direction);
      }
      return _compareKeys(a, b);
    case UnitSortColumn.lastTalkgroup:
      final byTalkgroup = (a.lastTalkgroupName ?? '').toLowerCase().compareTo(
        (b.lastTalkgroupName ?? '').toLowerCase(),
      );
      if (byTalkgroup != 0) {
        return _applyDirection(byTalkgroup, direction);
      }
      return _compareKeys(a, b);
  }
}

/// Filters and sorts every unit in [catalogue] according to [query].
List<UnitQueryRow> queryUnits(UnitCatalogue catalogue, UnitQuery query) {
  final rows = <UnitQueryRow>[];
  for (final key in catalogue.units.keys) {
    final row = unitQueryRowFor(catalogue, key);
    if (unitMatchesQuery(row, query)) {
      rows.add(row);
    }
  }
  rows.sort(
    (a, b) => compareUnitQueryRows(
      a,
      b,
      column: query.sortColumn,
      direction: query.sortDirection,
    ),
  );
  return List<UnitQueryRow>.unmodifiable(rows);
}
