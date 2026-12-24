import 'package:material_ui/material_ui.dart';

import '../fees/print/receipt_document.dart';
import 'admissions_models.dart';

/// Print-ready Urdu fee quote (A-03). Every label is Urdu; amounts are the
/// integer minor units from the server quote, never recomputed here.
class AdmissionQuoteUrduPreview extends StatelessWidget {
  const AdmissionQuoteUrduPreview({
    super.key,
    required this.quote,
    this.tenant,
    this.reference = '',
    this.childName = '',
    this.captureKey,
  });

  final AdmissionQuote quote;
  final TenantIdentity? tenant;
  final String reference;
  final String childName;
  final GlobalKey? captureKey;

  static const String _font = 'Noto Nastaliq Urdu';

  @override
  Widget build(BuildContext context) {
    final school = tenant?.nameUr?.trim().isNotEmpty == true
        ? tenant!.nameUr!.trim()
        : (tenant?.name.trim().isNotEmpty == true ? tenant!.name.trim() : '—');
    final currency = quote.currency;
    final textStyle = const TextStyle(fontFamily: _font, fontSize: 15, color: Colors.black, height: 1.9);
    final titleStyle = const TextStyle(
      fontFamily: _font,
      fontSize: 26,
      fontWeight: FontWeight.w700,
      color: Colors.black,
      height: 1.9,
    );
    return Directionality(
      textDirection: TextDirection.rtl,
      child: RepaintBoundary(
        key: captureKey,
        child: Container(
          key: const ValueKey('admissions-urdu-quote-preview'),
          width: 720,
          color: Colors.white,
          padding: const EdgeInsets.all(40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(school, textAlign: TextAlign.center, style: titleStyle.copyWith(fontSize: 20)),
              if (tenant?.branchName?.trim().isNotEmpty == true)
                Text(tenant!.branchName!.trim(), textAlign: TextAlign.center, style: textStyle),
              for (final line in tenant?.addressLines ?? const <String>[])
                if (line.trim().isNotEmpty)
                  Text(line.trim(), textAlign: TextAlign.center, style: textStyle.copyWith(fontSize: 13)),
              if (tenant?.phone?.trim().isNotEmpty == true)
                Text(tenant!.phone!.trim(), textAlign: TextAlign.center, style: textStyle.copyWith(fontSize: 13)),
              const SizedBox(height: 12),
              Text('فیس کا تخمینہ', textAlign: TextAlign.center, style: titleStyle),
              const SizedBox(height: 8),
              if (childName.trim().isNotEmpty)
                Text('طالب علم: $childName', style: textStyle),
              if (reference.trim().isNotEmpty)
                Text('حوالہ: $reference', style: textStyle),
              Text('کلاس: ${quote.classLabel}', style: textStyle),
              const Divider(color: Colors.black, height: 24),
              for (final line in quote.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('${line.name} (${line.frequency})', style: textStyle),
                      ),
                      Text(
                        formatAdmissionMinor(line.amountMinor, currency: currency),
                        style: textStyle.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              const Divider(color: Colors.black, height: 24),
              _row('ماہانہ فیس', formatAdmissionMinor(quote.monthlyMinor, currency: currency), textStyle),
              _row(
                'رعایت',
                '${quote.discountPercent}% · ${formatAdmissionMinor(quote.discountMinor, currency: currency)}',
                textStyle,
              ),
              _row(
                'ماہانہ قابل ادائیگی',
                formatAdmissionMinor(quote.payableMonthlyMinor, currency: currency),
                textStyle,
              ),
              _row(
                'یکمشت قابل ادائیگی',
                formatAdmissionMinor(quote.payableOneTimeMinor, currency: currency),
                textStyle,
              ),
              const SizedBox(height: 16),
              Text(
                'یہ تخمینہ ${quote.classLabel} کے لیے ہے اور فیسوں کی منظوری کے تابع ہے۔',
                style: textStyle.copyWith(fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String label, String amount, TextStyle style) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(child: Text(label, style: style)),
            Text(amount, style: style.copyWith(fontWeight: FontWeight.w700)),
          ],
        ),
      );
}
