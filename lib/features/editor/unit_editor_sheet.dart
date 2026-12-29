import 'package:flutter/material.dart';

import '../../app/app_controller.dart';
import '../../domain/unit_key.dart';
import 'unit_name_editor.dart';

/// Shows the shared phone/tablet unit-name editor sheet.
///
/// Playback is paused only when it was playing, and resumed when the sheet
/// closes if this sheet paused it and the call is still active and available.
Future<void> showUnitEditorSheet(
  BuildContext context,
  AppController controller,
  UnitKey key,
) async {
  if (!controller.canStartEdit) {
    return;
  }
  controller.playback.pauseForEdit();
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      builder: (sheetContext) {
        return SizedBox(
          key: const Key('unit-editor-sheet'),
          width: double.infinity,
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: 16 + MediaQuery.viewInsetsOf(sheetContext).bottom,
              ),
              child: UnitNameEditor(
                controller: controller,
                unitKey: key,
                onClosed: () {
                  final navigator = Navigator.of(sheetContext);
                  if (navigator.canPop()) {
                    navigator.pop();
                  }
                },
              ),
            ),
          ),
        );
      },
    );
  } finally {
    controller.playback.resumeAfterEdit();
  }
}
