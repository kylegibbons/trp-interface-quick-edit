import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_controller.dart';
import '../../domain/edit_state.dart';
import '../../domain/name_resolver.dart';
import '../../domain/unit_key.dart';

/// Shared unit-name editor used by table cells and the phone-width sheet.
class UnitNameEditor extends StatefulWidget {
  const UnitNameEditor({
    super.key,
    required this.controller,
    required this.unitKey,
    this.onClosed,
    this.autofocus = true,
  });

  final AppController controller;
  final UnitKey unitKey;
  final VoidCallback? onClosed;
  final bool autofocus;

  @override
  State<UnitNameEditor> createState() => _UnitNameEditorState();
}

class _UnitNameEditorState extends State<UnitNameEditor> {
  final FocusNode _scopeFocus = FocusNode(debugLabel: 'unit-name-editor-scope');
  final FocusNode _textFocus = FocusNode(debugLabel: 'unit-name-editor-field');
  final Object _tapRegionGroup = Object();
  late final TextEditingController _textController;
  late UnitNameEditState _state;

  bool _hadScopeFocus = false;
  bool _suppressBlurCommit = false;
  bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    final confirmed = widget.controller.catalogue.resolveName(widget.unitKey);
    final inherited = widget.controller.catalogue.previewInheritedName(
      widget.unitKey,
    );
    _state = UnitNameEditState.initial(
      key: widget.unitKey,
      confirmed: confirmed,
      inheritedPreview: inherited,
    ).startEditing();
    _textController = TextEditingController(text: _state.draft);
    _scopeFocus.addListener(_onScopeFocusChanged);
    widget.controller.addListener(_onControllerChanged);
    widget.controller.registerOpenEditor(widget.unitKey);
    widget.controller.requestUnitRefresh(widget.unitKey);
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _textFocus.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.unregisterOpenEditor(widget.unitKey);
    _scopeFocus.removeListener(_onScopeFocusChanged);
    _scopeFocus.dispose();
    _textFocus.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) {
      return;
    }
    final next = _state.withConfirmed(
      confirmed: widget.controller.catalogue.resolveName(widget.unitKey),
      inheritedPreview: widget.controller.catalogue.previewInheritedName(
        widget.unitKey,
      ),
    );
    if (next != _state) {
      setState(() => _state = next);
    }
  }

  void _onScopeFocusChanged() {
    final hasFocus = _scopeFocus.hasFocus;
    if (_hadScopeFocus &&
        !hasFocus &&
        !_suppressBlurCommit &&
        _state.phase == EditPhase.editing) {
      _commit();
    }
    _hadScopeFocus = hasFocus;
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _cancel();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleTapOutside(PointerDownEvent event) {
    if (_state.phase == EditPhase.editing) {
      _commit();
    }
  }

  void _commit() {
    if (!mounted || _state.phase != EditPhase.editing) {
      return;
    }
    if (!_state.hasChange) {
      _cancel();
      return;
    }
    _save();
  }

  void _save() {
    if (!mounted) {
      return;
    }
    if (_state.phase != EditPhase.editing && _state.phase != EditPhase.failed) {
      return;
    }
    if (!_state.hasChange) {
      _cancel();
      return;
    }
    final next = _state.beginSave();
    setState(() => _state = next);
    unawaited(_performSave(next.submittedValue ?? next.normalizedDraft));
  }

  Future<void> _performSave(String value) async {
    try {
      await widget.controller.saveUnitName(key: widget.unitKey, name: value);
      if (!mounted) {
        return;
      }
      setState(() {
        _state = _state.markSaved();
      });
      widget.onClosed?.call();
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      final message = error is UnitNameSaveException
          ? error.message
          : error.toString();
      setState(() {
        _state = _state.fail(message);
      });
      _showErrorDialog(message);
    }
  }

  void _cancel() {
    if (!mounted) {
      return;
    }
    if (_state.phase == EditPhase.saving) {
      return;
    }
    _suppressBlurCommit = true;
    setState(() {
      _state = _state.cancel();
      _textController.text = _state.draft;
    });
    _suppressBlurCommit = false;
    widget.onClosed?.call();
  }

  void _cancelFromPointer() {
    if (_state.phase == EditPhase.saving) {
      return;
    }
    _cancel();
  }

  void _showErrorDialog(String message) {
    if (!mounted || _dialogOpen) {
      return;
    }
    _dialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            key: const Key('edit-error-dialog'),
            title: const Text('Save failed'),
            content: Text(message, key: const Key('edit-error-message')),
            actions: [
              TextButton(
                key: const Key('edit-error-ok'),
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('OK'),
              ),
            ],
          );
        },
      ).whenComplete(() => _dialogOpen = false),
    );
  }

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

  @override
  Widget build(BuildContext context) {
    final saving = _state.phase == EditPhase.saving;
    final failed = _state.phase == EditPhase.failed;
    final theme = Theme.of(context);
    final inherited = _state.inheritedName;
    final inheritedSource = _state.inheritedSource;
    final inheritedLabel = inherited.isEmpty
        ? 'no name (unit ID)'
        : '$inherited (${_sourceLabel(inheritedSource)})';

    return Focus(
      focusNode: _scopeFocus,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleKey,
      child: TapRegion(
        groupId: _tapRegionGroup,
        onTapOutside: _handleTapOutside,
        child: Container(
          key: const Key('unit-name-editor'),
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: TextField(
                      key: const Key('editor-field'),
                      controller: _textController,
                      focusNode: _textFocus,
                      readOnly: saving,
                      enabled: !saving,
                      onChanged: (value) {
                        if (_state.phase == EditPhase.editing ||
                            _state.phase == EditPhase.failed) {
                          setState(() => _state = _state.updateDraft(value));
                        }
                      },
                      onSubmitted: (_) => _save(),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Unit name',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (saving)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          key: Key('editor-saving-progress'),
                          strokeWidth: 2,
                        ),
                      ),
                    ),
                  Listener(
                    onPointerDown: (_) {
                      if (!saving) {
                        _save();
                      }
                    },
                    child: IconButton(
                      key: const Key('editor-save'),
                      tooltip: failed ? 'Retry' : 'Save',
                      icon: const Icon(Icons.check),
                      onPressed: saving ? null : _save,
                    ),
                  ),
                  Listener(
                    onPointerDown: (_) => _cancelFromPointer(),
                    child: IconButton(
                      key: const Key('editor-cancel'),
                      tooltip: 'Cancel',
                      icon: const Icon(Icons.close),
                      onPressed: saving ? null : _cancel,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              if (failed && _state.errorMessage != null)
                Text(
                  _state.errorMessage!,
                  key: const Key('editor-error'),
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              if (_state.otaAlias != null)
                Text(
                  'OTA alias: ${_state.otaAlias}',
                  key: const Key('editor-ota-hint'),
                  style: theme.textTheme.bodySmall,
                ),
              Text(
                'If cleared: $inheritedLabel',
                key: const Key('editor-inherited-preview'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
