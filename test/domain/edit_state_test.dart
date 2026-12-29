import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/edit_state.dart';
import 'package:trp_quick_edit/domain/name_resolver.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';

ResolvedName resolved({
  bool hasExplicit = false,
  String? explicitName,
  String? patternName,
  String? otaAlias,
}) {
  return ResolvedName(
    hasExplicit: hasExplicit,
    explicitName: explicitName,
    patternName: patternName,
    otaAlias: otaAlias,
  );
}

UnitNameEditState initialState({bool hasExplicit = false, String? explicit}) {
  return UnitNameEditState.initial(
    key: const UnitKey(7, 7187),
    confirmed: resolved(
      hasExplicit: hasExplicit,
      explicitName: explicit,
      patternName: 'Engine 187',
      otaAlias: 'OTA 7187',
    ),
    inheritedPreview: resolved(patternName: 'Engine 187', otaAlias: 'OTA 7187'),
  );
}

void main() {
  test('starts viewing with confirmed explicit name and inherited preview', () {
    final state = initialState(hasExplicit: true, explicit: 'Medic 13');
    expect(state.phase, EditPhase.viewing);
    expect(state.originalExplicit, 'Medic 13');
    expect(state.draft, 'Medic 13');
    expect(state.inheritedName, 'Engine 187');
    expect(state.inheritedSource, NameSource.pattern);
    expect(state.otaAlias, 'OTA 7187');
    expect(state.hasChange, isFalse);
  });

  test('editing starts blank when only an inherited name exists', () {
    final state = initialState().startEditing();
    expect(state.phase, EditPhase.editing);
    expect(state.originalExplicit, isNull);
    expect(state.draft, '');
    expect(state.hasChange, isFalse);
    expect(state.displayName, 'Engine 187');
  });

  test('trimmed comparison makes unchanged values a no-op and blanks a change '
      'when an explicit row exists', () {
    final explicit = initialState(
      hasExplicit: true,
      explicit: 'Medic 13',
    ).startEditing();
    expect(explicit.updateDraft('  Medic 13  ').hasChange, isFalse);

    final cleared = explicit.updateDraft('   ').beginSave();
    expect(cleared.phase, EditPhase.saving);
    expect(cleared.submittedValue, '');

    final noRow = initialState().startEditing();
    expect(noRow.updateDraft('   ').hasChange, isFalse);
    expect(noRow.updateDraft('  New  ').normalizedDraft, 'New');
  });

  test(
    'failure keeps draft and submitted value; cancel restores confirmed',
    () {
      final saving = initialState(
        hasExplicit: true,
        explicit: 'Medic 13',
      ).startEditing().updateDraft('  Medic 14 ').beginSave();
      expect(saving.submittedValue, 'Medic 14');

      final failed = saving.fail('timed out');
      expect(failed.phase, EditPhase.failed);
      expect(failed.draft, '  Medic 14 ');
      expect(failed.submittedValue, 'Medic 14');
      expect(failed.errorMessage, 'timed out');

      final retried = failed.beginSave();
      expect(retried.phase, EditPhase.saving);
      expect(retried.errorMessage, isNull);
      expect(retried.submittedValue, 'Medic 14');

      final cancelled = failed.cancel();
      expect(cancelled.phase, EditPhase.viewing);
      expect(cancelled.draft, 'Medic 13');
      expect(cancelled.errorMessage, isNull);
      expect(cancelled.submittedValue, isNull);
    },
  );

  test('saving closes back to viewing with the saved name', () {
    final saved = initialState()
        .startEditing()
        .updateDraft('New Name')
        .beginSave()
        .markSaved();
    expect(saved.phase, EditPhase.viewing);
    expect(saved.draft, 'New Name');
    expect(saved.submittedValue, isNull);
  });

  test('confirmed updates refresh preview without replacing an open draft', () {
    final editing = initialState().startEditing().updateDraft('Typed draft');
    final next = editing.withConfirmed(
      confirmed: resolved(
        hasExplicit: true,
        explicitName: 'Remote Edit',
        patternName: 'Engine 187',
        otaAlias: 'OTA 7187',
      ),
      inheritedPreview: resolved(
        patternName: 'Engine 187',
        otaAlias: 'OTA 7187',
      ),
    );
    expect(next.phase, EditPhase.editing);
    expect(next.draft, 'Typed draft');
    expect(next.originalExplicit, 'Remote Edit');

    final failed = editing.beginSave().fail('nope');
    final late = failed.withConfirmed(
      confirmed: resolved(
        hasExplicit: true,
        explicitName: 'Late Save',
        patternName: 'Engine 187',
        otaAlias: 'OTA 7187',
      ),
      inheritedPreview: resolved(
        patternName: 'Engine 187',
        otaAlias: 'OTA 7187',
      ),
    );
    expect(late.phase, EditPhase.failed);
    expect(late.draft, 'Typed draft');
    expect(late.errorMessage, 'nope');
    expect(late.originalExplicit, 'Late Save');
  });
}
