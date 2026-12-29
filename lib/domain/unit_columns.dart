/// Stable identifiers and sizing rules for the All Units table columns.
enum UnitColumn {
  id(
    storageId: 'id',
    label: 'ID',
    defaultWidth: 80,
    minWidth: 72,
    maxWidth: 180,
  ),
  name(
    storageId: 'name',
    label: 'Name',
    defaultWidth: 230,
    minWidth: 120,
    maxWidth: 420,
  ),
  patternName(
    storageId: 'patternName',
    label: 'Pattern name',
    defaultWidth: 160,
    minWidth: 100,
    maxWidth: 320,
  ),
  lastTalkgroup(
    storageId: 'lastTalkgroup',
    label: 'Last talkgroup',
    defaultWidth: 180,
    minWidth: 120,
    maxWidth: 360,
  ),
  source(
    storageId: 'source',
    label: 'Source',
    defaultWidth: 80,
    minWidth: 60,
    maxWidth: 140,
  ),
  system(
    storageId: 'system',
    label: 'System',
    defaultWidth: 120,
    minWidth: 80,
    maxWidth: 260,
  ),
  alias(
    storageId: 'alias',
    label: 'OTA alias',
    defaultWidth: 120,
    minWidth: 80,
    maxWidth: 260,
  ),
  lastHeard(
    storageId: 'lastHeard',
    label: 'Last heard',
    defaultWidth: 150,
    minWidth: 100,
    maxWidth: 260,
  ),
  transmissions(
    storageId: 'transmissions',
    label: 'Transmissions',
    defaultWidth: 110,
    minWidth: 80,
    maxWidth: 200,
  );

  const UnitColumn({
    required this.storageId,
    required this.label,
    required this.defaultWidth,
    required this.minWidth,
    required this.maxWidth,
  });

  final String storageId;
  final String label;
  final double defaultWidth;
  final double minWidth;
  final double maxWidth;

  static UnitColumn? fromId(String id) {
    for (final column in UnitColumn.values) {
      if (column.storageId == id) {
        return column;
      }
    }
    return null;
  }
}

const List<UnitColumn> defaultUnitColumnOrder = <UnitColumn>[
  UnitColumn.id,
  UnitColumn.name,
  UnitColumn.patternName,
  UnitColumn.lastTalkgroup,
  UnitColumn.source,
  UnitColumn.system,
  UnitColumn.alias,
  UnitColumn.lastHeard,
  UnitColumn.transmissions,
];

const Map<UnitColumn, double> defaultUnitColumnWidths = <UnitColumn, double>{
  UnitColumn.id: 80,
  UnitColumn.name: 230,
  UnitColumn.patternName: 160,
  UnitColumn.lastTalkgroup: 180,
  UnitColumn.source: 80,
  UnitColumn.system: 120,
  UnitColumn.alias: 120,
  UnitColumn.lastHeard: 150,
  UnitColumn.transmissions: 110,
};

/// Keeps every known column exactly once, appending any missing column in
/// default order.
List<UnitColumn> normalizeUnitColumnOrder(Iterable<UnitColumn> order) {
  final result = <UnitColumn>[];
  final seen = <UnitColumn>{};
  for (final column in order) {
    if (seen.add(column)) {
      result.add(column);
    }
  }
  for (final column in defaultUnitColumnOrder) {
    if (seen.add(column)) {
      result.add(column);
    }
  }
  return List<UnitColumn>.unmodifiable(result);
}

double clampUnitColumnWidth(UnitColumn column, double width) {
  if (!width.isFinite) {
    return column.defaultWidth;
  }
  return width.clamp(column.minWidth, column.maxWidth).toDouble();
}

Map<UnitColumn, double> normalizeUnitColumnWidths(
  Map<UnitColumn, double> widths,
) {
  return Map<UnitColumn, double>.unmodifiable(<UnitColumn, double>{
    for (final column in UnitColumn.values)
      column: clampUnitColumnWidth(
        column,
        widths[column] ?? column.defaultWidth,
      ),
  });
}
