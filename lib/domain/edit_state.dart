import 'name_resolver.dart';
import 'unit_key.dart';

/// Explicit phases of the unit-name editor's state machine.
enum EditPhase { viewing, editing, saving, failed }

/// Immutable state for one unit-name editor.
///
/// The machine keeps the confirmed explicit value separately from the draft so
/// focus changes can commit without guessing and an incoming confirmed update
/// cannot overwrite typed text.
class UnitNameEditState {
  const UnitNameEditState({
    required this.key,
    required this.phase,
    required this.originalExplicit,
    required this.draft,
    required this.inheritedName,
    required this.inheritedSource,
    this.otaAlias,
    this.submittedValue,
    this.errorMessage,
  });

  factory UnitNameEditState.initial({
    required UnitKey key,
    required ResolvedName confirmed,
    required ResolvedName inheritedPreview,
  }) {
    return UnitNameEditState(
      key: key,
      phase: EditPhase.viewing,
      originalExplicit: confirmed.hasExplicit ? confirmed.explicitName : null,
      draft: confirmed.explicitName ?? '',
      inheritedName: inheritedPreview.currentName,
      inheritedSource: inheritedPreview.source,
      otaAlias: (confirmed.otaAlias ?? inheritedPreview.otaAlias),
    );
  }

  final UnitKey key;
  final EditPhase phase;

  /// Confirmed trimmed own-row name; null when the unit has no own row.
  final String? originalExplicit;

  /// Current text in the editor field.
  final String draft;

  /// Name that would show if the explicit own row were absent.
  final String inheritedName;
  final NameSource inheritedSource;

  /// Raw OTA alias, always shown as a hint when present.
  final String? otaAlias;

  /// Trimmed value currently being saved (or that failed to save).
  final String? submittedValue;
  final String? errorMessage;

  bool get hasExplicit => originalExplicit != null;

  String get normalizedDraft => draft.trim();

  String get normalizedExplicit => (originalExplicit ?? '').trim();

  /// Whether committing would send a change to the recorder.
  bool get hasChange => normalizedDraft != normalizedExplicit;

  bool get isEditing => phase == EditPhase.editing;

  bool get isSaving => phase == EditPhase.saving;

  bool get hasFailed => phase == EditPhase.failed;

  String get displayName {
    if (normalizedDraft.isNotEmpty) {
      return normalizedDraft;
    }
    return inheritedName;
  }

  UnitNameEditState _copyWith({
    EditPhase? phase,
    String? originalExplicit,
    bool clearOriginalExplicit = false,
    String? draft,
    String? inheritedName,
    NameSource? inheritedSource,
    String? otaAlias,
    bool clearOtaAlias = false,
    String? submittedValue,
    bool clearSubmittedValue = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return UnitNameEditState(
      key: key,
      phase: phase ?? this.phase,
      originalExplicit: clearOriginalExplicit
          ? null
          : (originalExplicit ?? this.originalExplicit),
      draft: draft ?? this.draft,
      inheritedName: inheritedName ?? this.inheritedName,
      inheritedSource: inheritedSource ?? this.inheritedSource,
      otaAlias: clearOtaAlias ? null : (otaAlias ?? this.otaAlias),
      submittedValue: clearSubmittedValue
          ? null
          : (submittedValue ?? this.submittedValue),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  /// Opens the editor with the confirmed explicit value, or a blank draft when
  /// only an inherited name exists.
  UnitNameEditState startEditing() {
    return _copyWith(
      phase: EditPhase.editing,
      draft: originalExplicit ?? '',
      clearSubmittedValue: true,
      clearError: true,
    );
  }

  UnitNameEditState updateDraft(String value) {
    return _copyWith(draft: value);
  }

  UnitNameEditState beginSave() {
    return _copyWith(
      phase: EditPhase.saving,
      submittedValue: normalizedDraft,
      clearError: true,
    );
  }

  UnitNameEditState markSaved() {
    final saved = submittedValue ?? normalizedDraft;
    return _copyWith(
      phase: EditPhase.viewing,
      draft: saved,
      clearSubmittedValue: true,
      clearError: true,
    );
  }

  UnitNameEditState fail(String message) {
    return _copyWith(phase: EditPhase.failed, errorMessage: message);
  }

  UnitNameEditState cancel() {
    return _copyWith(
      phase: EditPhase.viewing,
      draft: originalExplicit ?? '',
      clearSubmittedValue: true,
      clearError: true,
    );
  }

  /// Updates the confirmed and inherited side without replacing an open draft
  /// or disturbing a save/failure.
  UnitNameEditState withConfirmed({
    required ResolvedName confirmed,
    required ResolvedName inheritedPreview,
  }) {
    final nextOriginal = confirmed.hasExplicit ? confirmed.explicitName : null;
    final unchanged =
        nextOriginal == originalExplicit &&
        inheritedPreview.currentName == inheritedName &&
        inheritedPreview.source == inheritedSource &&
        (confirmed.otaAlias ?? inheritedPreview.otaAlias) == otaAlias;
    if (unchanged) {
      return this;
    }
    return UnitNameEditState(
      key: key,
      phase: phase,
      originalExplicit: nextOriginal,
      draft: phase == EditPhase.viewing ? (nextOriginal ?? '') : draft,
      inheritedName: inheritedPreview.currentName,
      inheritedSource: inheritedPreview.source,
      otaAlias: confirmed.otaAlias ?? inheritedPreview.otaAlias,
      submittedValue: submittedValue,
      errorMessage: errorMessage,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is UnitNameEditState &&
        other.key == key &&
        other.phase == phase &&
        other.originalExplicit == originalExplicit &&
        other.draft == draft &&
        other.inheritedName == inheritedName &&
        other.inheritedSource == inheritedSource &&
        other.otaAlias == otaAlias &&
        other.submittedValue == submittedValue &&
        other.errorMessage == errorMessage;
  }

  @override
  int get hashCode => Object.hash(
    key,
    phase,
    originalExplicit,
    draft,
    inheritedName,
    inheritedSource,
    otaAlias,
    submittedValue,
    errorMessage,
  );
}
