import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_controller.dart';
import '../../domain/calls.dart';
import '../../domain/name_resolver.dart';
import '../../domain/unit_catalogue.dart';
import '../../domain/unit_columns.dart';
import '../../domain/unit_format.dart';
import '../../domain/unit_key.dart';
import '../../domain/unit_query.dart';
import '../editor/unit_editor_sheet.dart';
import '../editor/unit_name_editor.dart';
import '../shared/call_timeline_view.dart';

String _sourceLabel(NameSource source) {
  switch (source) {
    case NameSource.explicit:
      return 'explicit';
    case NameSource.pattern:
      return 'pattern';
    case NameSource.ota:
      return 'OTA';
    case NameSource.none:
      return 'none';
  }
}

String _columnKeyPart(UnitColumn column) {
  switch (column) {
    case UnitColumn.patternName:
      return 'pattern-name';
    case UnitColumn.lastTalkgroup:
      return 'last-talkgroup';
    case UnitColumn.lastHeard:
      return 'last-heard';
    case UnitColumn.id:
    case UnitColumn.name:
    case UnitColumn.source:
    case UnitColumn.system:
    case UnitColumn.alias:
    case UnitColumn.transmissions:
      return column.storageId;
  }
}

UnitSortColumn? _sortColumnFor(UnitColumn column) {
  switch (column) {
    case UnitColumn.id:
      return UnitSortColumn.id;
    case UnitColumn.name:
      return UnitSortColumn.name;
    case UnitColumn.patternName:
      return UnitSortColumn.patternName;
    case UnitColumn.lastTalkgroup:
      return UnitSortColumn.lastTalkgroup;
    case UnitColumn.lastHeard:
      return UnitSortColumn.lastHeard;
    case UnitColumn.source:
    case UnitColumn.system:
    case UnitColumn.alias:
    case UnitColumn.transmissions:
      return null;
  }
}

/// The All Units tab: filters, sorting, decimal/HEX display, resizable and
/// rearrangeable columns, expandable details and a virtualised row-backed
/// table with inline or phone-sheet editing.
class AllUnitsView extends StatefulWidget {
  const AllUnitsView({super.key, required this.controller});

  final AppController controller;

  @override
  State<AllUnitsView> createState() => _AllUnitsViewState();
}

class _AllUnitsViewState extends State<AllUnitsView> {
  late final TextEditingController _searchController;
  final ScrollController _horizontalController = ScrollController();
  UnitKey? _editingKey;
  UnitKey? _expandedKey;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: widget.controller.unitQuery.searchText,
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    _horizontalController.dispose();
    super.dispose();
  }

  bool get _isPhone => MediaQuery.sizeOf(context).width < 600;

  void _startEdit(UnitKey key) {
    if (!widget.controller.canStartEdit) {
      return;
    }
    if (_isPhone) {
      _openSheet(key);
      return;
    }
    if (_editingKey != null &&
        _editingKey != key &&
        widget.controller.editLocked) {
      return;
    }
    setState(() => _editingKey = key);
  }

  void _closeInlineEditor(UnitKey key) {
    if (!mounted) {
      return;
    }
    if (_editingKey == key) {
      setState(() => _editingKey = null);
    }
  }

  void _toggleExpanded(UnitKey key) {
    final expanding = _expandedKey != key;
    setState(() {
      _expandedKey = expanding ? key : null;
    });
    if (expanding) {
      unawaited(widget.controller.loadUnitDetails(key));
    }
  }

  Future<void> _openSheet(UnitKey key) async {
    await showUnitEditorSheet(context, widget.controller, key);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final rows = controller.filteredUnits;
        final systems = controller.catalogue.systems.byId.values.toList()
          ..sort((a, b) => a.shortName.compareTo(b.shortName));
        return Column(
          key: const Key('all-units-view'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildControls(context, controller, systems, rows.length),
            const Divider(height: 1),
            Expanded(child: _buildTable(context, controller, rows)),
          ],
        );
      },
    );
  }

  Widget _buildControls(
    BuildContext context,
    AppController controller,
    List<SystemIdentity> systems,
    int rowCount,
  ) {
    final selectedSystemId =
        controller.unitQuery.systemId != null &&
            systems.any((system) => system.id == controller.unitQuery.systemId)
        ? controller.unitQuery.systemId!
        : -1;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DropdownButton<int>(
            key: const Key('system-filter'),
            value: selectedSystemId,
            onChanged: (value) {
              controller.setSystemFilter(
                value == null || value < 0 ? null : value,
              );
            },
            items: [
              const DropdownMenuItem<int>(
                value: -1,
                child: Text('All systems'),
              ),
              for (final system in systems)
                DropdownMenuItem<int>(
                  value: system.id,
                  child: Text(system.name ?? system.shortName),
                ),
            ],
          ),
          DropdownButton<UnitNameFilter>(
            key: const Key('name-filter'),
            value: controller.unitQuery.nameFilter,
            onChanged: (value) {
              if (value != null) {
                controller.setNameFilter(value);
              }
            },
            items: const [
              DropdownMenuItem(value: UnitNameFilter.all, child: Text('All')),
              DropdownMenuItem(
                value: UnitNameFilter.named,
                child: Text('Named'),
              ),
              DropdownMenuItem(
                value: UnitNameFilter.unnamed,
                child: Text('Unnamed'),
              ),
            ],
          ),
          SizedBox(
            width: 260,
            child: TextField(
              key: const Key('search-field'),
              controller: _searchController,
              onChanged: controller.setSearchText,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search name, alias or unit ID',
                prefixIcon: const Icon(Icons.search, size: 18),
                border: const OutlineInputBorder(),
                suffixIcon: controller.unitQuery.searchText.isEmpty
                    ? null
                    : IconButton(
                        key: const Key('search-clear'),
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          controller.setSearchText('');
                        },
                      ),
              ),
            ),
          ),
          SegmentedButton<UnitIdFormat>(
            key: const Key('id-format-toggle'),
            segments: const [
              ButtonSegment<UnitIdFormat>(
                value: UnitIdFormat.decimal,
                label: Text('Decimal'),
              ),
              ButtonSegment<UnitIdFormat>(
                value: UnitIdFormat.hex,
                label: Text('HEX'),
              ),
            ],
            selected: <UnitIdFormat>{controller.idFormat},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) {
                controller.setIdFormat(selection.first);
              }
            },
          ),
          Text('$rowCount units'),
        ],
      ),
    );
  }

  Widget _buildTable(
    BuildContext context,
    AppController controller,
    List<UnitQueryRow> rows,
  ) {
    final preferences = controller.allUnitsPreferences;
    final order = preferences.columnOrder;
    final widths = <UnitColumn, double>{
      for (final column in order)
        column: preferences.columnWidths[column] ?? column.defaultWidth,
    };
    final totalWidth = order.fold<double>(
      0,
      (sum, column) => sum + (widths[column] ?? column.defaultWidth),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        return Scrollbar(
          controller: _horizontalController,
          child: SingleChildScrollView(
            key: const Key('unit-table-horizontal'),
            controller: _horizontalController,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              key: const Key('unit-table-canvas'),
              width: totalWidth,
              height: constraints.maxHeight,
              child: Column(
                children: [
                  _buildHeader(context, controller, order, widths),
                  const Divider(height: 1),
                  Expanded(
                    child: rows.isEmpty
                        ? const Center(
                            key: Key('unit-list-empty'),
                            child: Text('No units match the current filters.'),
                          )
                        : ListView.builder(
                            key: const Key('unit-list'),
                            itemCount: rows.length,
                            findChildIndexCallback: (key) {
                              for (
                                var index = 0;
                                index < rows.length;
                                index++
                              ) {
                                final rowKey = rows[index].key;
                                if (key ==
                                    Key(
                                      'unit-row-${rowKey.systemId}-${rowKey.unit}',
                                    )) {
                                  return index;
                                }
                              }
                              return null;
                            },
                            itemBuilder: (context, index) {
                              return _buildRow(
                                context,
                                controller,
                                rows[index],
                                order,
                                widths,
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AppController controller,
    List<UnitColumn> order,
    Map<UnitColumn, double> widths,
  ) {
    final theme = Theme.of(context);
    final query = controller.unitQuery;
    return Container(
      key: const Key('unit-table-header'),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Row(
        children: [
          for (final column in order)
            _buildHeaderCell(
              context,
              controller,
              column,
              widths[column] ?? column.defaultWidth,
              query,
            ),
        ],
      ),
    );
  }

  Widget _buildHeaderCell(
    BuildContext context,
    AppController controller,
    UnitColumn column,
    double width,
    UnitQuery query,
  ) {
    final theme = Theme.of(context);
    final sortColumn = _sortColumnFor(column);
    final active = sortColumn != null && query.sortColumn == sortColumn;
    final sortIcon = !active
        ? Icons.unfold_more
        : (query.sortDirection == SortDirection.ascending
              ? Icons.arrow_upward
              : Icons.arrow_downward);

    final label = Text(
      column.label,
      style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );

    Widget labelWidget;
    if (sortColumn != null) {
      labelWidget = Expanded(
        child: InkWell(
          key: Key('header-${_columnKeyPart(column)}'),
          onTap: () => controller.toggleSort(sortColumn),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              children: [
                Flexible(child: label),
                const SizedBox(width: 4),
                Icon(sortIcon, size: 15),
              ],
            ),
          ),
        ),
      );
    } else {
      labelWidget = Expanded(
        child: Padding(
          key: Key('header-${_columnKeyPart(column)}'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Align(alignment: Alignment.centerLeft, child: label),
        ),
      );
    }

    final dragHandle = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Draggable<UnitColumn>(
          data: column,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: Material(
            color: theme.colorScheme.primaryContainer,
            elevation: 4,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                column.label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.35,
            child: Icon(
              Icons.drag_indicator,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          child: Icon(
            Icons.drag_indicator,
            key: Key('column-drag-${column.storageId}'),
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );

    return SizedBox(
      key: Key('header-column-${column.storageId}'),
      width: width,
      height: 44,
      child: DragTarget<UnitColumn>(
        onWillAcceptWithDetails: (details) => details.data != column,
        onAcceptWithDetails: (details) {
          final targetIndex = controller.allUnitsPreferences.columnOrder
              .indexOf(column);
          if (targetIndex >= 0) {
            controller.moveColumn(details.data, targetIndex);
          }
        },
        builder: (context, candidateData, rejectedData) {
          return DecoratedBox(
            decoration: BoxDecoration(
              color: candidateData.isNotEmpty
                  ? theme.colorScheme.secondaryContainer
                  : null,
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Row(children: [labelWidget, dragHandle]),
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 10,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    child: GestureDetector(
                      key: Key('column-resize-${column.storageId}'),
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (details) {
                        final current =
                            controller
                                .allUnitsPreferences
                                .columnWidths[column] ??
                            column.defaultWidth;
                        controller.setColumnWidth(
                          column,
                          current + details.delta.dx,
                        );
                      },
                      child: Center(
                        child: Container(width: 1, color: theme.dividerColor),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    AppController controller,
    UnitQueryRow row,
    List<UnitColumn> order,
    Map<UnitColumn, double> widths,
  ) {
    final key = row.key;
    final expanded = _expandedKey == key;
    final rowWidget = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggleExpanded(key),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final column in order)
            _buildCell(
              context,
              controller,
              row,
              column,
              widths[column] ?? column.defaultWidth,
            ),
        ],
      ),
    );
    return Column(
      key: Key('unit-row-${key.systemId}-${key.unit}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: Theme.of(context).dividerColor,
                width: 0.5,
              ),
            ),
          ),
          child: rowWidget,
        ),
        if (expanded) _buildDetails(context, controller, row),
      ],
    );
  }

  Widget _buildCell(
    BuildContext context,
    AppController controller,
    UnitQueryRow row,
    UnitColumn column,
    double width,
  ) {
    final key = row.key;
    final format = controller.idFormat;

    Widget cell(Widget child) {
      return SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: child,
        ),
      );
    }

    switch (column) {
      case UnitColumn.id:
        final displayId = row.displayId(format: format);
        final saving = controller.isSavingUnit(key);
        return cell(
          Row(
            children: [
              Expanded(
                child: Text(
                  displayId,
                  key: Key('unit-id-${key.systemId}-${key.unit}'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (saving)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    key: Key('unit-pending-${key.systemId}-${key.unit}'),
                    strokeWidth: 2,
                  ),
                ),
            ],
          ),
        );
      case UnitColumn.name:
        final editing = _editingKey == key;
        return SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: editing
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    child: UnitNameEditor(
                      key: ValueKey<String>(
                        'editor-${key.systemId}-${key.unit}',
                      ),
                      controller: controller,
                      unitKey: key,
                      onClosed: () => _closeInlineEditor(key),
                    ),
                  )
                : InkWell(
                    key: Key('unit-name-cell-${key.systemId}-${key.unit}'),
                    onTap: controller.canStartEdit
                        ? () => _startEdit(key)
                        : () {},
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        row.explicitName ?? '',
                        key: Key('unit-name-${key.systemId}-${key.unit}'),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
          ),
        );
      case UnitColumn.patternName:
        return cell(
          Text(
            row.patternName ?? '',
            key: Key('unit-pattern-name-${key.systemId}-${key.unit}'),
            overflow: TextOverflow.ellipsis,
          ),
        );
      case UnitColumn.lastTalkgroup:
        return cell(
          Text(
            row.lastTalkgroupName ?? '',
            key: Key('unit-last-talkgroup-${key.systemId}-${key.unit}'),
            overflow: TextOverflow.ellipsis,
          ),
        );
      case UnitColumn.source:
        return cell(
          Text(
            _sourceLabel(row.nameSource),
            key: Key('unit-source-${key.systemId}-${key.unit}'),
          ),
        );
      case UnitColumn.system:
        final system = controller.catalogue.systems.byId[key.systemId];
        final systemLabel = system == null
            ? '${key.systemId}'
            : (system.name ?? system.shortName);
        return cell(
          Text(
            systemLabel,
            key: Key('unit-system-${key.systemId}-${key.unit}'),
            overflow: TextOverflow.ellipsis,
          ),
        );
      case UnitColumn.alias:
        return cell(
          Text(
            row.alias ?? '—',
            key: Key('unit-alias-${key.systemId}-${key.unit}'),
            overflow: TextOverflow.ellipsis,
          ),
        );
      case UnitColumn.lastHeard:
        return cell(
          Text(
            formatLastHeardSeconds(row.lastHeard),
            key: Key('unit-last-heard-${key.systemId}-${key.unit}'),
            overflow: TextOverflow.ellipsis,
          ),
        );
      case UnitColumn.transmissions:
        return cell(
          Text(
            row.transmissions.toString(),
            key: Key('unit-transmissions-${key.systemId}-${key.unit}'),
          ),
        );
    }
  }

  Widget _buildDetails(
    BuildContext context,
    AppController controller,
    UnitQueryRow row,
  ) {
    final theme = Theme.of(context);
    final key = row.key;
    final history = controller.unitCallHistoryFor(key);
    final unit = controller.catalogue.unit(key);
    final talkgroups = unit?.talkgroups ?? const <RegistryTalkgroupCount>[];
    final lastTalkgroup = row.lastTalkgroupName;

    return Container(
      key: Key('unit-details-${key.systemId}-${key.unit}'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: theme.dividerColor, width: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Last talkgroup: ${lastTalkgroup == null || lastTalkgroup.isEmpty ? '—' : lastTalkgroup}',
            key: Key('unit-details-last-talkgroup-${key.systemId}-${key.unit}'),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Talkgroups seen on',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          if (talkgroups.isEmpty)
            Text(
              'No talkgroups recorded.',
              key: Key(
                'unit-details-talkgroups-empty-${key.systemId}-${key.unit}',
              ),
              style: theme.textTheme.bodySmall,
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final talkgroup in talkgroups)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${_talkgroupNameFor(controller, key, talkgroup.talkgroup, talkgroup.name)} · ${talkgroup.count}',
                      key: Key(
                        'unit-details-talkgroup-${key.systemId}-${key.unit}-${talkgroup.talkgroup}',
                      ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 12),
          Text(
            'Recent calls',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          if (history.loading && history.entries.isEmpty)
            Row(
              key: Key('unit-details-loading-${key.systemId}-${key.unit}'),
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text('Loading calls…', style: theme.textTheme.bodySmall),
              ],
            )
          else if (history.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                history.error!,
                key: Key('unit-details-error-${key.systemId}-${key.unit}'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          if (!history.loading &&
              history.error == null &&
              history.loaded &&
              history.entries.isEmpty)
            Text(
              'No calls recorded for this unit.',
              key: Key('unit-details-calls-empty-${key.systemId}-${key.unit}'),
              style: theme.textTheme.bodySmall,
            ),
          for (final entry in history.entries)
            _buildDetailCall(controller, key, entry),
          if (history.hasMore)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  key: Key(
                    'unit-details-load-more-${key.systemId}-${key.unit}',
                  ),
                  onPressed: history.canLoadMore
                      ? () => unawaited(controller.loadMoreUnitCalls(key))
                      : null,
                  child: history.loadingMore
                      ? const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                key: Key('unit-details-load-more-progress'),
                                strokeWidth: 2,
                              ),
                            ),
                            SizedBox(width: 8),
                            Text('Loading more…'),
                          ],
                        )
                      : const Text('Load more'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDetailCall(
    AppController controller,
    UnitKey unitKey,
    CallEntry entry,
  ) {
    final theme = Theme.of(context);
    final tag = entry.record.talkgroupTag.trim();
    final talkgroupLabel = tag.isNotEmpty
        ? tag
        : (entry.record.talkgroupId != null
              ? 'Talkgroup ${entry.record.talkgroupId}'
              : 'Unknown talkgroup');
    return Container(
      key: Key(
        'unit-detail-call-${unitKey.systemId}-${unitKey.unit}-${entry.path}',
      ),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            talkgroupLabel,
            style: theme.textTheme.labelLarge,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          CallTimelineView(
            controller: controller,
            entry: entry,
            showPlaybackControls: true,
          ),
        ],
      ),
    );
  }

  String _talkgroupNameFor(
    AppController controller,
    UnitKey key,
    int talkgroupId,
    String fallback,
  ) {
    final resolved = controller.catalogue.resolveTalkgroupName(
      key.systemId,
      talkgroupId,
      fallback: fallback,
    );
    return resolved ?? 'Talkgroup $talkgroupId';
  }
}
