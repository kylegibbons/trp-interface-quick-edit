import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/talkgroups.dart';

/// Searchable dropdown for choosing a talkgroup to avoid.
///
/// The options panel is drawn in an [OverlayPortal] directly below the field,
/// so it appears above the call list without changing the list's layout. Arrow
/// keys move the highlight and space selects the highlighted option.
class AvoidTalkgroupDropdown extends StatefulWidget {
  const AvoidTalkgroupDropdown({
    super.key,
    required this.options,
    required this.avoided,
    required this.labelFor,
    required this.onSelected,
    required this.width,
    this.enabled = true,
  });

  final List<TalkgroupKey> options;
  final Set<TalkgroupKey> avoided;
  final String Function(TalkgroupKey key) labelFor;
  final ValueChanged<TalkgroupKey> onSelected;
  final double width;
  final bool enabled;

  @override
  State<AvoidTalkgroupDropdown> createState() => _AvoidTalkgroupDropdownState();
}

class _AvoidTalkgroupDropdownState extends State<AvoidTalkgroupDropdown> {
  final TextEditingController _searchController = TextEditingController();
  late final FocusNode _focusNode;
  final OverlayPortalController _overlayController = OverlayPortalController();
  final LayerLink _layerLink = LayerLink();
  final Object _tapRegionGroup = Object();
  final Map<TalkgroupKey, GlobalKey> _optionKeys = <TalkgroupKey, GlobalKey>{};
  final Set<TalkgroupKey> _locallyAvoided = <TalkgroupKey>{};
  bool _open = false;
  int _highlightedIndex = -1;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(
      debugLabel: 'avoid-talkgroup-field',
      onKeyEvent: _handleKeyEvent,
    );
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant AvoidTalkgroupDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _open) {
      _closeOverlay();
    }
    _locallyAvoided.removeWhere((key) => !widget.avoided.contains(key));
    final filtered = _filteredOptions();
    if (filtered.isEmpty) {
      _highlightedIndex = -1;
    } else if (_highlightedIndex < 0 || _highlightedIndex >= filtered.length) {
      _highlightedIndex = 0;
    }
  }

  void _handleFocusChanged() {
    if (_focusNode.hasFocus && !_open && mounted && widget.enabled) {
      _showOverlay();
    }
  }

  List<TalkgroupKey> _filteredOptions() {
    final query = _searchController.text.trim().toLowerCase();
    return widget.options
        .where(
          (key) =>
              !widget.avoided.contains(key) &&
              !_locallyAvoided.contains(key) &&
              (query.isEmpty ||
                  widget.labelFor(key).toLowerCase().contains(query)),
        )
        .toList(growable: false);
  }

  void _showOverlay({int? highlight}) {
    if (!widget.enabled) {
      return;
    }
    final filtered = _filteredOptions();
    final nextHighlight = filtered.isEmpty
        ? -1
        : (highlight ?? 0).clamp(0, filtered.length - 1);
    final wasOpen = _open;
    setState(() {
      _open = true;
      _highlightedIndex = nextHighlight;
    });
    if (!wasOpen && !_overlayController.isShowing) {
      _overlayController.show();
    }
    _ensureHighlightedVisible();
  }

  void _closeOverlay() {
    if (!_open) {
      return;
    }
    setState(() {
      _open = false;
      _highlightedIndex = -1;
    });
    if (_overlayController.isShowing) {
      _overlayController.hide();
    }
  }

  void _moveHighlight(int delta) {
    final filtered = _filteredOptions();
    if (filtered.isEmpty) {
      setState(() => _highlightedIndex = -1);
      return;
    }
    final current = _highlightedIndex < 0
        ? (delta >= 0 ? -1 : 0)
        : _highlightedIndex.clamp(0, filtered.length - 1);
    final next = (current + delta) % filtered.length;
    setState(() => _highlightedIndex = next);
    _ensureHighlightedVisible();
  }

  void _ensureHighlightedVisible() {
    final filtered = _filteredOptions();
    if (_highlightedIndex < 0 || _highlightedIndex >= filtered.length) {
      return;
    }
    final key = _optionKeys.putIfAbsent(
      filtered[_highlightedIndex],
      () => GlobalKey(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = key.currentContext;
      if (context == null) {
        return;
      }
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 80),
      );
    });
  }

  void _select(TalkgroupKey key) {
    setState(() {
      _locallyAvoided.add(key);
      _open = false;
      _highlightedIndex = -1;
      _searchController.clear();
    });
    if (_overlayController.isShowing) {
      _overlayController.hide();
    }
    _focusNode.unfocus();
    widget.onSelected(key);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!widget.enabled || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (!_open) {
        return KeyEventResult.ignored;
      }
      _closeOverlay();
      return KeyEventResult.handled;
    }
    final filtered = _filteredOptions();
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      if (!_open) {
        final initial = filtered.isEmpty
            ? -1
            : (delta > 0 ? 0 : filtered.length - 1);
        _showOverlay(highlight: initial);
      } else {
        _moveHighlight(delta);
      }
      return KeyEventResult.handled;
    }
    final selects =
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (selects && event is KeyDownEvent && _open && filtered.isNotEmpty) {
      final index = _highlightedIndex.clamp(0, filtered.length - 1);
      _select(filtered[index]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return TapRegion(
      groupId: _tapRegionGroup,
      onTapOutside: (_) => _closeOverlay(),
      child: CompositedTransformTarget(
        link: _layerLink,
        child: OverlayPortal(
          controller: _overlayController,
          overlayChildBuilder: _buildOverlay,
          child: SizedBox(
            width: widget.width,
            child: TextField(
              key: const Key('avoid-talkgroup-search'),
              controller: _searchController,
              focusNode: _focusNode,
              enabled: widget.enabled,
              onTap: () {
                if (!_open) {
                  _showOverlay();
                }
              },
              onChanged: (_) {
                if (!widget.enabled) {
                  return;
                }
                if (!_open) {
                  _showOverlay();
                } else {
                  final filtered = _filteredOptions();
                  setState(() {
                    _highlightedIndex = filtered.isEmpty ? -1 : 0;
                  });
                  _ensureHighlightedVisible();
                }
              },
              decoration: InputDecoration(
                labelText: 'Avoid talkgroup',
                hintText: 'Search talkgroups',
                prefixIcon: const Icon(Icons.block, size: 18),
                suffixIcon: Icon(
                  _open ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                ),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOverlay(BuildContext overlayContext) {
    final theme = Theme.of(overlayContext);
    final filtered = _filteredOptions();
    final optionsPanel = filtered.isEmpty
        ? Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'No matching talkgroups',
              key: const Key('avoid-talkgroup-empty'),
              style: theme.textTheme.bodySmall,
            ),
          )
        : SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var index = 0; index < filtered.length; index += 1)
                  _buildOption(
                    theme,
                    filtered[index],
                    index == _highlightedIndex,
                  ),
              ],
            ),
          );
    return CompositedTransformFollower(
      link: _layerLink,
      showWhenUnlinked: false,
      targetAnchor: Alignment.bottomLeft,
      followerAnchor: Alignment.topLeft,
      offset: const Offset(0, 4),
      child: Align(
        alignment: Alignment.topLeft,
        child: TapRegion(
          groupId: _tapRegionGroup,
          onTapOutside: (_) => _closeOverlay(),
          child: SizedBox(
            width: widget.width,
            child: Material(
              elevation: 3,
              borderRadius: BorderRadius.circular(6),
              clipBehavior: Clip.antiAlias,
              color: theme.colorScheme.surface,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: optionsPanel,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOption(ThemeData theme, TalkgroupKey key, bool highlighted) {
    final optionKey = _optionKeys.putIfAbsent(key, () => GlobalKey());
    return ColoredBox(
      key: optionKey,
      color: highlighted
          ? theme.colorScheme.secondaryContainer
          : Colors.transparent,
      child: InkWell(
        key: Key('avoid-talkgroup-option-${key.systemId}-${key.talkgroupId}'),
        onTap: () => _select(key),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Text(
            widget.labelFor(key),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
