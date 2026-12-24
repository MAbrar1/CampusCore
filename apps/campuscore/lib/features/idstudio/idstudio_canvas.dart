import 'dart:math' as math;

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'idstudio_models.dart';

/// Mechanical canvas preview with bleed, trim and safe-zone guides.
///
/// Sample text is generic and never contains real student data.
class IdStudioCanvas extends StatelessWidget {
  const IdStudioCanvas({
    super.key,
    required this.template,
    required this.side,
    required this.selectedIdentity,
    required this.lockedIdentities,
    required this.onSelect,
    this.onDragStart,
    this.onDragUpdateMm,
    this.onDragEnd,
    this.onBackgroundTap,
  });

  final IdStudioTemplate template;
  final String side;
  final String? selectedIdentity;
  final Set<String> lockedIdentities;
  final ValueChanged<IdStudioField> onSelect;
  final VoidCallback? onDragStart;
  final ValueChanged<Offset>? onDragUpdateMm;
  final VoidCallback? onDragEnd;
  final VoidCallback? onBackgroundTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? math.min(620.0, constraints.maxWidth)
            : 620.0;
        final outerWidthMm = template.widthMm + 2 * template.bleedMm;
        final outerHeightMm = template.heightMm + 2 * template.bleedMm;
        final scale = available / outerWidthMm;
        final displayWidth = outerWidthMm * scale;
        final displayHeight = outerHeightMm * scale;
        final bleedPx = template.bleedMm * scale;
        final trimWidth = template.widthMm * scale;
        final trimHeight = template.heightMm * scale;
        final safePx = template.safeInsetMm * scale;
        final fields = template.fieldsOn(side);

        return Center(
          child: SizedBox(
            width: displayWidth,
            height: displayHeight,
            child: GestureDetector(
              onTap: onBackgroundTap,
              child: Stack(
                key: const Key('idstudio-canvas'),
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Container(
                      key: const Key('idstudio-bleed-guide'),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  Positioned(
                    left: bleedPx,
                    top: bleedPx,
                    width: trimWidth,
                    height: trimHeight,
                    child: Container(
                      key: const Key('idstudio-trim-guide'),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        border: Border.all(color: theme.colorScheme.outline, width: 1.5),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  Positioned(
                    left: bleedPx + safePx,
                    top: bleedPx + safePx,
                    width: trimWidth - 2 * safePx,
                    height: trimHeight - 2 * safePx,
                    child: IgnorePointer(
                      child: Container(
                        key: const Key('idstudio-safe-guide'),
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: theme.colorScheme.primary.withValues(alpha: 0.65),
                            width: 1,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                  for (final field in fields)
                    _fieldWidget(
                      context,
                      field,
                      scale,
                      bleedPx,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _fieldWidget(
    BuildContext context,
    IdStudioField field,
    double scale,
    double bleedPx,
  ) {
    final theme = Theme.of(context);
    final selected = selectedIdentity == field.identity;
    final locked = lockedIdentities.contains(field.identity);
    final left = bleedPx + field.xMm * scale;
    final top = bleedPx + field.yMm * scale;
    final width = field.widthMm * scale;
    final height = field.heightMm * scale;
    final fontSize = math.max(5.0, field.fontSizePt * 0.3528 * scale);

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: GestureDetector(
        key: Key('idstudio-field-${field.side}-${field.key}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onSelect(field),
        onPanStart: locked ? null : (_) => onDragStart?.call(),
        onPanUpdate: locked
            ? null
            : (details) {
                onDragUpdateMm?.call(Offset(details.delta.dx / scale, details.delta.dy / scale));
              },
        onPanEnd: locked ? null : (_) => onDragEnd?.call(),
        onPanCancel: locked ? null : () => onDragEnd?.call(),
        child: Container(
          decoration: BoxDecoration(
            color: selected
                ? theme.colorScheme.primary.withValues(alpha: 0.08)
                : theme.colorScheme.surface.withValues(alpha: 0.35),
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
              width: selected ? 1.5 : 0.8,
            ),
            borderRadius: BorderRadius.circular(2),
          ),
          alignment: _alignmentFor(field.alignment),
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: _fieldPreview(context, field, fontSize, locked),
        ),
      ),
    );
  }

  Alignment _alignmentFor(String alignment) => switch (alignment) {
        'center' => Alignment.center,
        'right' => Alignment.centerRight,
        _ => Alignment.centerLeft,
      };

  Widget _fieldPreview(
    BuildContext context,
    IdStudioField field,
    double fontSize,
    bool locked,
  ) {
    final theme = Theme.of(context);
    if (field.key == 'qr') {
      return Center(
        child: FittedBox(
          fit: BoxFit.contain,
          child: CustomPaint(
            key: const Key('idstudio-qr-preview'),
            size: const Size(48, 48),
            painter: _QrPatternPainter(theme.colorScheme.onSurface),
          ),
        ),
      );
    }
    if (field.key == 'school_logo') {
      return Icon(Icons.school_outlined, size: math.max(10, fontSize * 1.8));
    }
    if (field.key == 'photo') {
      return Icon(Icons.person_outline, size: math.max(12, fontSize * 2.2));
    }
    final label = _sampleText(field, TenantBrandScope.maybeOf(context));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (locked)
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: Icon(Icons.lock, size: math.max(7, fontSize * 0.75)),
          ),
        Flexible(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.clip,
            textAlign: switch (field.alignment) {
              'center' => TextAlign.center,
              'right' => TextAlign.right,
              _ => TextAlign.left,
            },
            style: TextStyle(
              fontSize: fontSize,
              color: theme.colorScheme.onSurface,
              height: 1.1,
            ),
          ),
        ),
      ],
    );
  }

  String _sampleText(IdStudioField field, TenantBrandVersion? brand) {
    if (field.binding.startsWith('custom.')) return field.binding.substring(7);
    return switch (field.binding) {
      'tenant.identity.name' => brand != null && brand.nameLatin.trim().isNotEmpty
          ? brand.nameLatin.trim()
          : 'School Name',
      'subject.full_name' => template.subjectType == 'staff' ? 'Staff Member' : 'Student Name',
      'subject.admission_number' => 'ADM-0000',
      'subject.employee_number' => 'EMP-0000',
      'subject.class' => 'Class 7',
      'subject.section' => 'A',
      'subject.role' => 'Teacher',
      'subject.valid_until' => 'Valid to 03/2027',
      'subject.credential_reference' => 'Credential reference',
      'subject.verification_instructions' => 'Scan to verify',
      'subject.issue_date' => 'Issue date',
      'subject.signature_label' => 'Signature',
      _ => field.key,
    };
  }
}

/// Draws a deterministic non-real QR pattern. It is not a credential QR.
class _QrPatternPainter extends CustomPainter {
  const _QrPatternPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / 10;
    final paint = Paint()..color = color;
    const pattern = <String>[
      '1111111000',
      '1000001001',
      '1011101001',
      '1011101010',
      '1011101001',
      '1000001001',
      '1111111010',
      '0001000101',
      '1010110111',
      '0011101001',
    ];
    for (var y = 0; y < pattern.length; y++) {
      for (var x = 0; x < pattern[y].length; x++) {
        if (pattern[y][x] == '1') {
          canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPatternPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Legend used under the canvas.
class IdStudioGuideLegend extends StatelessWidget {
  const IdStudioGuideLegend({super.key, required this.template});
  final IdStudioTemplate template;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget chip(String label, Color color) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.25),
                border: Border.all(color: color),
              ),
            ),
            const SizedBox(width: 4),
            Text(label, style: theme.textTheme.labelSmall),
          ],
        );
    return Wrap(
      spacing: CampusCoreSpacing.x3,
      runSpacing: CampusCoreSpacing.x1,
      children: [
        chip('Trim', theme.colorScheme.outline),
        chip('Bleed ${template.bleedMm.toStringAsFixed(0)} mm', theme.colorScheme.surfaceContainerHighest),
        chip('Safe zone ${template.safeInsetMm.toStringAsFixed(0)} mm', theme.colorScheme.primary),
      ],
    );
  }
}
