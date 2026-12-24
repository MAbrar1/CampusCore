import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'duplex.dart';
import 'imposition.dart';

/// Draws one imposition sheet with card bleed boxes, trim boxes and crop marks.
///
/// The preview is geometry-only: it does not invent card data or sign anything.
class IdStudioSheetPreview extends StatelessWidget {
  const IdStudioSheetPreview({
    super.key,
    required this.sheet,
    required this.paperWidthMm,
    required this.paperHeightMm,
    this.side = 'front',
    this.labels = const <int, String>{},
  });

  final ImpositionSheet sheet;
  final double paperWidthMm;
  final double paperHeightMm;
  final String side;
  final Map<int, String> labels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? math.min(520.0, constraints.maxWidth)
            : 520.0;
        final scale = available / paperWidthMm;
        final width = paperWidthMm * scale;
        final height = paperHeightMm * scale;
        return Center(
          child: SizedBox(
            key: const Key('idstudio-sheet-preview'),
            width: width,
            height: height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final card in sheet.cards) ...[
                    Positioned(
                      left: card.bleedXMm * scale,
                      top: card.bleedYMm * scale,
                      width: card.bleedWidthMm * scale,
                      height: card.bleedHeightMm * scale,
                      child: Container(
                        key: Key('idstudio-print-card-${card.index}'),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.65),
                          border: Border.all(color: theme.colorScheme.outlineVariant, width: 0.5),
                        ),
                      ),
                    ),
                    Positioned(
                      left: card.trimXMm * scale,
                      top: card.trimYMm * scale,
                      width: card.trimWidthMm * scale,
                      height: card.trimHeightMm * scale,
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border.all(color: theme.colorScheme.outline, width: 0.8),
                        ),
                        child: Text(
                          labels[card.index] ?? '${side == 'back' ? 'B' : 'F'}${card.index + 1}',
                          style: theme.textTheme.labelSmall,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                  for (final mark in sheet.cropMarks)
                    Positioned(
                      left: mark.minX * scale,
                      top: mark.minY * scale,
                      width: math.max(0.8, (mark.maxX - mark.minX) * scale),
                      height: math.max(0.8, (mark.maxY - mark.minY) * scale),
                      child: IgnorePointer(
                        child: ColoredBox(color: theme.colorScheme.onSurface),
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
}

/// Front/back view of one duplex sheet.
class IdStudioDuplexSheetPreview extends StatefulWidget {
  const IdStudioDuplexSheetPreview({
    super.key,
    required this.duplex,
    required this.sheetIndex,
  });

  final DuplexLayout duplex;
  final int sheetIndex;

  @override
  State<IdStudioDuplexSheetPreview> createState() =>
      _IdStudioDuplexSheetPreviewState();
}

class _IdStudioDuplexSheetPreviewState extends State<IdStudioDuplexSheetPreview> {
  bool _showBack = false;

  @override
  Widget build(BuildContext context) {
    final sheets = widget.duplex.sheets;
    final sheet = sheets.isEmpty
        ? null
        : sheets[widget.sheetIndex.clamp(0, sheets.length - 1)];
    final layout = widget.duplex.source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              'Sheet ${sheet == null ? 0 : sheet.index + 1} · ${widget.duplex.flip == DuplexFlip.longEdge ? 'long edge' : 'short edge'}',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const Spacer(),
            ChoiceChip(
              key: const Key('idstudio-print-front'),
              label: const Text('Front'),
              selected: !_showBack,
              onSelected: (_) => setState(() => _showBack = false),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              key: const Key('idstudio-print-back'),
              label: const Text('Back'),
              selected: _showBack,
              onSelected: (_) => setState(() => _showBack = true),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (sheet == null)
          const Text('No sheets to preview.')
        else
          IdStudioSheetPreview(
            sheet: _showBack ? sheet.back : sheet.front,
            paperWidthMm: layout.paperWidthMm,
            paperHeightMm: layout.paperHeightMm,
            side: _showBack ? 'back' : 'front',
          ),
      ],
    );
  }
}
