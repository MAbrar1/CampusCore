import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'admissions_models.dart';
import 'admissions_repository.dart';

/// Legal forward targets for one pipeline stage: the next stage, or lost.
List<AdmissionStage> admissionStageOptions(AdmissionStage current) {
  if (current == AdmissionStage.lost) return const [AdmissionStage.enquiry];
  final index = admissionPipeline.indexOf(current);
  return [
    if (index >= 0 && index < admissionPipeline.length - 1) admissionPipeline[index + 1],
    AdmissionStage.lost,
  ];
}

/// Stage change dialog shared by the detail screen and the drag/drop board.
/// Every move takes a reason and is saved through the repository.
Future<AdmissionEnquiry?> showAdmissionStageDialog(
  BuildContext context, {
  required AdmissionsRepository repository,
  required AdmissionEnquiry enquiry,
  AdmissionStage? initialTarget,
}) async {
  final l10n = AppLocalizations.of(context);
  final options = admissionStageOptions(enquiry.stage);
  final target0 = initialTarget != null && options.contains(initialTarget) ? initialTarget : options.first;
  var target = target0;
  final reason = TextEditingController();
  String? dialogError;
  var saving = false;

  final changed = await showDialog<AdmissionEnquiry>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        title: Text(l10n.admissionsChangeStage),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<AdmissionStage>(
              key: const ValueKey('admissions-stage-target'),
              initialValue: target,
              decoration: InputDecoration(labelText: l10n.admissionsAdvance),
              items: [
                for (final stage in options)
                  DropdownMenuItem(
                    value: stage,
                    child: Text(
                      enquiry.stage == AdmissionStage.lost && stage == AdmissionStage.enquiry
                          ? l10n.admissionsStageEnquiry
                          : stage.labelFor(l10n.localeName.startsWith('ur')),
                    ),
                  ),
              ],
              onChanged: (value) => setDialogState(() => target = value ?? options.first),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            TextField(
              key: const ValueKey('admissions-stage-reason'),
              controller: reason,
              maxLines: 2,
              decoration: InputDecoration(labelText: l10n.admissionsReasonLabel),
            ),
            if (dialogError != null) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(dialogError!, style: TextStyle(color: Theme.of(dialogContext).colorScheme.error)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.admissionsBack),
          ),
          FilledButton(
            key: const ValueKey('admissions-stage-confirm'),
            onPressed: saving
                ? null
                : () async {
                    if (reason.text.trim().isEmpty) {
                      setDialogState(() => dialogError = l10n.admissionsReasonRequired);
                      return;
                    }
                    setDialogState(() {
                      saving = true;
                      dialogError = null;
                    });
                    try {
                      final updated = await repository.changeStage(
                        enquiry.id,
                        toStage: target,
                        reason: reason.text.trim(),
                      );
                      if (!dialogContext.mounted) return;
                      Navigator.of(dialogContext).pop(updated);
                    } on AdmissionsRepositoryException catch (error) {
                      if (!dialogContext.mounted) return;
                      setDialogState(() {
                        saving = false;
                        dialogError = error.message;
                      });
                    } catch (error) {
                      if (!dialogContext.mounted) return;
                      setDialogState(() {
                        saving = false;
                        dialogError = '$error';
                      });
                    }
                  },
            child: saving
                ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(l10n.admissionsAdvance),
          ),
        ],
      ),
    ),
  );
  return changed;
}
