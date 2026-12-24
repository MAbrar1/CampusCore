import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'admissions_models.dart';
import 'admissions_repository.dart';

/// Three-step enquiry capture: child, guardian, review with family matches.
/// When a [queue] is supplied, an offline submit keeps its operation id and
/// waits for replay instead of failing.
class AdmissionEnquiryFormScreen extends StatefulWidget {
  const AdmissionEnquiryFormScreen({
    super.key,
    required this.repository,
    this.queue,
  });

  final AdmissionsRepository repository;
  final AdmissionsQueue? queue;

  @override
  State<AdmissionEnquiryFormScreen> createState() => _AdmissionEnquiryFormScreenState();
}

class _AdmissionEnquiryFormScreenState extends State<AdmissionEnquiryFormScreen> {
  final _childName = TextEditingController();
  final _childUrdu = TextEditingController();
  final _previousSchool = TextEditingController();
  final _classLabel = TextEditingController();
  final _academicYear = TextEditingController(text: '2026-2027');
  final _guardianName = TextEditingController();
  final _phone = TextEditingController();
  final _cnic = TextEditingController();
  final _notes = TextEditingController();
  AdmissionSource _source = AdmissionSource.walkIn;
  int _step = 0;
  String? _error;
  bool _loadingMatches = false;
  bool _submitting = false;
  bool _duplicatePhone = false;
  List<String> _existingReferences = const [];
  List<AdmissionFamilyMatch> _matches = const [];
  String _linkedFamilyId = '';

  @override
  void dispose() {
    _childName.dispose();
    _childUrdu.dispose();
    _previousSchool.dispose();
    _classLabel.dispose();
    _academicYear.dispose();
    _guardianName.dispose();
    _phone.dispose();
    _cnic.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _next() {
    final l10n = AppLocalizations.of(context);
    if (_step == 0) {
      if (_childName.text.trim().isEmpty || _classLabel.text.trim().isEmpty) {
        setState(() => _error = l10n.admissionsChildRequired);
        return;
      }
      setState(() {
        _error = null;
        _step = 1;
      });
      return;
    }
    if (_step == 1) {
      if (_guardianName.text.trim().isEmpty || _phone.text.trim().isEmpty) {
        setState(() => _error = l10n.admissionsGuardianRequired);
        return;
      }
      setState(() {
        _error = null;
        _step = 2;
      });
      _loadMatches();
    }
  }

  Future<void> _loadMatches() async {
    setState(() {
      _loadingMatches = true;
      _matches = const [];
    });
    try {
      final matches = await widget.repository.familyMatches(
        phone: _phone.text.trim(),
        cnic: _cnic.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _matches = matches;
        _loadingMatches = false;
      });
    } catch (_) {
      if (!mounted) return;
      // Match suggestions are an aid; a lookup failure must not block capture.
      setState(() {
        _matches = const [];
        _loadingMatches = false;
      });
    }
  }

  Future<void> _submit() async {
    final draft = AdmissionEnquiryDraft(
      childName: _childName.text,
      childNameUrdu: _childUrdu.text,
      previousSchool: _previousSchool.text,
      guardianName: _guardianName.text,
      guardianPhone: _phone.text,
      guardianCnic: _cnic.text,
      source: _source,
      classLabel: _classLabel.text,
      academicYear: _academicYear.text,
      notes: _notes.text,
      familyId: _linkedFamilyId,
    );
    setState(() {
      _submitting = true;
      _error = null;
      _duplicatePhone = false;
      _existingReferences = const [];
    });
    try {
      final result = widget.queue != null
          ? await widget.queue!.submit(draft)
          : AdmissionsSubmitResult(enquiry: await widget.repository.createEnquiry(draft));
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } on AdmissionsRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _duplicatePhone = error.isDuplicatePhone;
        _existingReferences = error.existingReferences;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.admissionsNewEnquiry)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(CampusCoreSpacing.x4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    Expanded(
                      child: Column(
                        children: [
                          Icon(
                            i <= _step ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [l10n.admissionsStepChild, l10n.admissionsStepGuardian, l10n.admissionsStepReview][i],
                            style: TextStyle(fontWeight: i == _step ? FontWeight.w700 : FontWeight.w400),
                          ),
                        ],
                      ),
                    ),
                    if (i < 2) const Icon(Icons.chevron_right),
                  ],
                ],
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
              if (_step == 0) ...[
                TextField(
                  key: const ValueKey('admissions-child-name'),
                  controller: _childName,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(labelText: l10n.admissionsChildName),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  key: const ValueKey('admissions-child-name-urdu'),
                  controller: _childUrdu,
                  textDirection: TextDirection.rtl,
                  decoration: InputDecoration(labelText: l10n.admissionsChildNameUrdu),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  key: const ValueKey('admissions-previous-school'),
                  controller: _previousSchool,
                  decoration: InputDecoration(labelText: l10n.admissionsPreviousSchool),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  key: const ValueKey('admissions-class'),
                  controller: _classLabel,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(labelText: l10n.admissionsClass),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  controller: _academicYear,
                  decoration: InputDecoration(labelText: l10n.admissionsAcademicYear),
                ),
              ],
              if (_step == 1) ...[
                TextField(
                  key: const ValueKey('admissions-guardian-name'),
                  controller: _guardianName,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(labelText: l10n.admissionsGuardianName),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  key: const ValueKey('admissions-phone'),
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(labelText: l10n.admissionsPhone),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  key: const ValueKey('admissions-cnic'),
                  controller: _cnic,
                  decoration: InputDecoration(labelText: l10n.admissionsCnic),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                DropdownButtonFormField<AdmissionSource>(
                  key: const ValueKey('admissions-source'),
                  initialValue: _source,
                  decoration: InputDecoration(labelText: l10n.admissionsSource),
                  items: [
                    for (final source in AdmissionSource.values)
                      DropdownMenuItem(value: source, child: Text(source.labelFor(l10n.localeName.startsWith('ur')))),
                  ],
                  onChanged: (value) => setState(() => _source = value ?? AdmissionSource.walkIn),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  controller: _notes,
                  maxLines: 2,
                  decoration: InputDecoration(labelText: l10n.admissionsNotes),
                ),
              ],
              if (_step == 2) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_childName.text.trim(), style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text('${l10n.admissionsClass}: ${_classLabel.text.trim()}'),
                        Text('${l10n.admissionsGuardianName}: ${_guardianName.text.trim()}'),
                        Text('${l10n.admissionsPhone}: ${_phone.text.trim()}'),
                        Text('${l10n.admissionsSource}: ${_source.labelFor(l10n.localeName.startsWith('ur'))}'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x3),
                Text(l10n.admissionsFamilyMatches, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x1),
                if (_loadingMatches)
                  const Padding(
                    padding: EdgeInsets.all(CampusCoreSpacing.x2),
                    child: LinearProgressIndicator(),
                  )
                else if (_matches.isEmpty)
                  Text(l10n.admissionsFamilyNone)
                else
                  for (final match in _matches)
                    Card(
                      key: ValueKey('admissions-family-match-${match.family.id}'),
                      child: ListTile(
                        leading: Icon(
                          _linkedFamilyId == match.family.id
                              ? Icons.check_circle
                              : Icons.family_restroom_outlined,
                        ),
                        title: Text(match.family.name.isEmpty ? match.family.phoneE164 : match.family.name),
                        subtitle: Text('${match.family.phoneE164} · ${match.reasons.join(', ')}'),
                        trailing: TextButton(
                          key: ValueKey('admissions-link-family-${match.family.id}'),
                          onPressed: () => setState(() => _linkedFamilyId = match.family.id),
                          child: Text(l10n.admissionsLinkFamily),
                        ),
                      ),
                    ),
                if (_linkedFamilyId.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                    child: Text(
                      l10n.admissionsLinkedFamily,
                      style: TextStyle(color: Theme.of(context).colorScheme.primary),
                    ),
                  ),
                const SizedBox(height: CampusCoreSpacing.x4),
              ],
              if (_error != null) ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                Container(
                  key: const ValueKey('admissions-form-error'),
                  padding: const EdgeInsets.all(CampusCoreSpacing.x2),
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _duplicatePhone ? l10n.admissionsDuplicatePhone : _error!,
                        style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                      ),
                      if (_duplicatePhone) ...[
                        const SizedBox(height: 4),
                        Text(l10n.admissionsDuplicatePhoneHelp),
                        if (_existingReferences.isNotEmpty) Text(_existingReferences.join(', ')),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: CampusCoreSpacing.x3),
              Row(
                children: [
                  if (_step > 0)
                    OutlinedButton(
                      key: const ValueKey('admissions-back'),
                      onPressed: _submitting ? null : () => setState(() => _step--),
                      child: Text(l10n.admissionsBack),
                    ),
                  const Spacer(),
                  if (_step < 2)
                    FilledButton(
                      key: const ValueKey('admissions-next'),
                      onPressed: _next,
                      child: Text(l10n.admissionsNext),
                    )
                  else
                    FilledButton(
                      key: const ValueKey('admissions-submit'),
                      onPressed: _submitting ? null : _submit,
                      child: _submitting
                          ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(l10n.admissionsSubmit),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
