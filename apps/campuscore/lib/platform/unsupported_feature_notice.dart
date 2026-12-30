import 'package:material_ui/material_ui.dart';

/// Shows a clear message and an alternative when a feature cannot run on this
/// device (AP-11 graceful degradation).
///
/// The caller supplies the strings so a later l10n slice can pass English and
/// Urdu text without changing this widget. When [onAlternative] is null the
/// alternative is shown as plain guidance text instead of a button.
class UnsupportedFeatureNotice extends StatelessWidget {
  const UnsupportedFeatureNotice({
    super.key,
    required this.title,
    required this.message,
    required this.alternativeLabel,
    this.onAlternative,
  });

  final String title;
  final String message;
  final String alternativeLabel;
  final VoidCallback? onAlternative;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Card(
        key: const Key('unsupported_feature_notice'),
        margin: const EdgeInsets.all(8),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  ExcludeSemantics(
                    child: Icon(
                      Icons.info_outline,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleMedium),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(message, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
              if (onAlternative == null)
                Text(
                  alternativeLabel,
                  key: const Key('unsupported_feature_alternative'),
                  style: theme.textTheme.bodyMedium,
                )
              else
                FilledButton(
                  key: const Key('unsupported_feature_alternative'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: onAlternative,
                  child: Text(alternativeLabel),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
