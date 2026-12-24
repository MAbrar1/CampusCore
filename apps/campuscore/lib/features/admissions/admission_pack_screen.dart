import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../fees/print/receipt_document.dart';
import '../fees/print/receipt_printer.dart';
import 'admissions_models.dart';
import 'admissions_repository.dart';

/// Admission pack preview (A-04): admission order, book and uniform lists,
/// photo box, documents checklist, declaration, configurable form price and the
/// return-tracking QR, with a branded print/PDF action.
class AdmissionPackScreen extends StatefulWidget {
  const AdmissionPackScreen({
    super.key,
    required this.repository,
    required this.classLabel,
    this.enquiryId = '',
    this.printService,
    this.tenant,
  });

  final AdmissionsRepository repository;
  final String classLabel;
  final String enquiryId;
  final ReceiptPrintService? printService;
  final TenantIdentity? tenant;

  @override
  State<AdmissionPackScreen> createState() => _AdmissionPackScreenState();
}

class _AdmissionPackScreenState extends State<AdmissionPackScreen> {
  final GlobalKey _captureKey = GlobalKey();
  AdmissionPack? _pack;
  String? _error;
  String? _printStatus;
  bool _printing = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pack = await widget.repository.admissionPack(
        classLabel: widget.classLabel,
        enquiryId: widget.enquiryId,
      );
      if (!mounted) return;
      setState(() {
        _pack = pack;
        _loading = false;
      });
    } on AdmissionsRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _print() async {
    final service = widget.printService;
    if (service == null || _printing) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _printing = true;
      _printStatus = null;
    });
    try {
      await service.printPreview(
        boundaryKey: _captureKey,
        paper: ReceiptPaper.a4,
        documentName: 'admission_pack',
        title: 'Admission pack',
      );
      if (!mounted) return;
      setState(() {
        _printing = false;
        _printStatus = l10n.admissionsPdfDone;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _printing = false;
        _printStatus = '${l10n.admissionsPdfFailed}: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.admissionsPackTitle),
        actions: [
          if (widget.printService != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                key: const ValueKey('admissions-pack-print'),
                onPressed: _printing || _pack == null ? null : _print,
                icon: _printing
                    ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.print_outlined),
                label: Text(l10n.admissionsPrintPack),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? CampusCoreEmptyState(
                    title: l10n.admissionsErrorTitle,
                    description: _error!,
                    icon: Icons.cloud_off_outlined,
                    action: FilledButton(onPressed: _load, child: Text(l10n.admissionsRetry)),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                    child: Column(
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: RepaintBoundary(
                            key: _captureKey,
                            child: _packBody(context, _pack!),
                          ),
                        ),
                        if (_printStatus != null) ...[
                          const SizedBox(height: CampusCoreSpacing.x2),
                          Text(
                            _printStatus!,
                            key: const ValueKey('admissions-pack-print-status'),
                          ),
                        ],
                      ],
                    ),
                  ),
      ),
    );
  }

  Color? _hexColor(String? raw) {
    final text = (raw ?? '').trim().replaceFirst('#', '');
    if (text.length != 6) return null;
    final value = int.tryParse(text, radix: 16);
    return value == null ? null : Color(0xFF000000 | value);
  }

  Widget _packBody(BuildContext context, AdmissionPack pack) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isUrdu = l10n.localeName.startsWith('ur');
    final brand = TenantBrandScope.maybeOf(context);
    final tenant = widget.tenant;
    final brandName = (tenant?.name.trim().isNotEmpty ?? false)
        ? tenant!.name.trim()
        : (brand?.nameLatin.trim() ?? '');
    final brandUrdu = (tenant?.nameUr?.trim().isNotEmpty ?? false)
        ? tenant!.nameUr!.trim()
        : (brand?.nameUrdu.trim() ?? '');
    final brandColor = _hexColor(brand?.primaryColor) ?? theme.colorScheme.primary;

    return Container(
      width: 720,
      color: Colors.white,
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (tenant?.logoPng != null)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Image.memory(
                    tenant!.logoPng!,
                    height: 64,
                    width: 64,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => Icon(Icons.school_outlined, color: brandColor),
                  ),
                )
              else
                Container(
                  width: 56,
                  height: 56,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: brandColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: brandColor),
                  ),
                  child: Icon(Icons.school_outlined, color: brandColor),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (brandName.isNotEmpty)
                      Text(
                        brandName,
                        key: const ValueKey('admissions-pack-brand'),
                        style: theme.textTheme.titleLarge?.copyWith(color: brandColor, fontWeight: FontWeight.w700),
                      ),
                    if (brandUrdu.isNotEmpty)
                      Text(brandUrdu, style: theme.textTheme.titleMedium?.copyWith(fontFamily: 'Noto Nastaliq Urdu')),
                    if (tenant?.branchName?.trim().isNotEmpty == true)
                      Text(tenant!.branchName!.trim(), style: theme.textTheme.bodySmall),
                    for (final line in tenant?.addressLines ?? const <String>[])
                      if (line.trim().isNotEmpty)
                        Text(line.trim(), style: theme.textTheme.bodySmall),
                    if (tenant?.phone?.trim().isNotEmpty == true)
                      Text(tenant!.phone!.trim(), style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(height: 3, color: brandColor),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                key: const ValueKey('admissions-pack-photo-box'),
                width: 96,
                height: 112,
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.person_outline, color: theme.colorScheme.outline),
                    const SizedBox(height: 4),
                    Text(l10n.admissionsPhoto, textAlign: TextAlign.center, style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
              const SizedBox(width: CampusCoreSpacing.x4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.admissionsPackTitle, style: theme.textTheme.titleLarge),
                    if (pack.reference.isNotEmpty) Text(pack.reference),
                    if (pack.childName.isNotEmpty)
                      Text(pack.childName, style: theme.textTheme.titleMedium),
                    if (pack.childNameUrdu.isNotEmpty)
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(pack.childNameUrdu, style: const TextStyle(fontFamily: 'Noto Nastaliq Urdu')),
                      ),
                    if (pack.guardianName.isNotEmpty)
                      Text('${l10n.admissionsGuardianName}: ${pack.guardianName}'),
                    if (pack.previousSchool.isNotEmpty)
                      Text('${l10n.admissionsPreviousSchool}: ${pack.previousSchool}'),
                    Text('${l10n.admissionsClass}: ${pack.classLabel}'),
                    if (pack.academicYear.isNotEmpty) Text(pack.academicYear),
                  ],
                ),
              ),
              if (pack.trackingPayload.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Column(
                    children: [
                      QrImageView(
                        key: const ValueKey('admissions-pack-qr'),
                        data: pack.trackingPayload,
                        size: 112,
                        backgroundColor: Colors.white,
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                        semanticsLabel: '${l10n.admissionsPackQr}: ${pack.trackingPayload}',
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        width: 112,
                        child: Text(
                          l10n.admissionsPackQr,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const Divider(height: CampusCoreSpacing.x6),
          Row(
            children: [
              Expanded(child: Text(l10n.admissionsPackPrice, style: theme.textTheme.titleMedium)),
              Text(
                formatAdmissionMinor(pack.formPriceMinor, currency: pack.currency),
                style: theme.textTheme.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: CampusCoreSpacing.x2),
          if (pack.orderText.isNotEmpty) ...[
            Text(l10n.admissionsPackOrder, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            SelectableText(pack.orderText),
            const SizedBox(height: CampusCoreSpacing.x3),
          ],
          Text(l10n.admissionsBooks, style: theme.textTheme.titleMedium),
          if (pack.books.isEmpty)
            const Text('—')
          else
            for (final item in pack.books)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text(item.name)),
                    Text('× ${item.quantity}'),
                  ],
                ),
              ),
          const SizedBox(height: CampusCoreSpacing.x3),
          Text(l10n.admissionsUniforms, style: theme.textTheme.titleMedium),
          if (pack.uniforms.isEmpty)
            const Text('—')
          else
            for (final item in pack.uniforms)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text(item.name)),
                    Text('× ${item.quantity}'),
                  ],
                ),
              ),
          const SizedBox(height: CampusCoreSpacing.x3),
          Text(l10n.admissionsChecklist, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          for (final item in pack.documentsChecklist)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  const Icon(Icons.check_box_outline_blank, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(item)),
                ],
              ),
            ),
          const SizedBox(height: CampusCoreSpacing.x3),
          Text(l10n.admissionsDeclaration, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(pack.declaration),
          if (isUrdu) const SizedBox(height: CampusCoreSpacing.x2),
        ],
      ),
    );
  }
}
