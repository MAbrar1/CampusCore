import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Shared CampusCore components. Colours come from the active [ThemeData] and the
/// [CampusCoreSemantic] extension only: a component that hardcodes a colour would break
/// dark mode and the tenant brand gate, so `token_literal_guard_test.dart` forbids it.
enum CampusCoreTone { neutral, success, warning, danger, info, restricted }

extension on CampusCoreSemantic {
  (Color fg, Color bg) tone(CampusCoreTone tone) => switch (tone) {
        CampusCoreTone.neutral => (neutralFg, neutralBg),
        CampusCoreTone.success => (successFg, successBg),
        CampusCoreTone.warning => (warningFg, warningBg),
        CampusCoreTone.danger => (dangerFg, dangerBg),
        CampusCoreTone.info => (infoFg, infoBg),
        CampusCoreTone.restricted => (restrictedFg, restrictedBg),
      };
}

class CampusCorePageHeader extends StatelessWidget {
  const CampusCorePageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final String? eyebrow;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth < 620;
      final heading = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (eyebrow != null)
            Text(
              eyebrow!.toUpperCase(),
              style: theme.textTheme.labelSmall?.copyWith(
                color: CampusCoreSemantic.of(context).warningFg,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w700,
              ),
            ),
          Text(title, style: theme.textTheme.headlineMedium),
          if (subtitle != null)
            Text(subtitle!, style: theme.textTheme.bodyMedium),
        ],
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x5),
        child: compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading,
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: CampusCoreSpacing.x3),
                    Wrap(spacing: CampusCoreSpacing.x2, runSpacing: CampusCoreSpacing.x2, children: actions),
                  ],
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Expanded(child: heading), ...actions],
              ),
      );
    });
  }
}

class CampusCoreMetricCard extends StatelessWidget {
  const CampusCoreMetricCard({
    super.key,
    required this.label,
    required this.value,
    this.helper,
    this.icon,
    this.tone = CampusCoreTone.neutral,
  });

  final String label;
  final String value;
  final String? helper;
  final IconData? icon;
  final CampusCoreTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (fg, _) = CampusCoreSemantic.of(context).tone(tone);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: theme.textTheme.labelMedium)),
                if (icon != null) Icon(icon, size: 19, color: fg),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text(
              value,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (helper != null) ...[
              const SizedBox(height: CampusCoreSpacing.x1 + 2),
              Text(helper!, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}

class CampusCoreStatusPill extends StatelessWidget {
  const CampusCoreStatusPill({super.key, required this.label, this.tone = CampusCoreTone.neutral});

  final String label;
  final CampusCoreTone tone;

  @override
  Widget build(BuildContext context) {
    final (foreground, background) = CampusCoreSemantic.of(context).tone(tone);
    // Text label is always present: status is never colour alone.
    return Semantics(
      label: 'Status: $label',
      child: DecoratedBox(
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(CampusCoreRadius.pill)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: CampusCoreSpacing.x2 + 2, vertical: CampusCoreSpacing.x1 + 2),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      ),
    );
  }
}

class CampusCoreEmptyState extends StatelessWidget {
  const CampusCoreEmptyState({
    super.key,
    required this.title,
    required this.description,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  final String title;
  final String description;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(CampusCoreSpacing.x8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 38, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: CampusCoreSpacing.x3),
              Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: CampusCoreSpacing.x1 + 2),
              Text(description, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              if (action != null) ...[
                const SizedBox(height: CampusCoreSpacing.x4),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class CampusCoreSyncBadge extends StatelessWidget {
  const CampusCoreSyncBadge({
    super.key,
    required this.state,
    this.detail,
    this.tone = CampusCoreTone.neutral,
    this.icon = Icons.cloud_done_outlined,
  });

  final String state;
  final String? detail;
  final CampusCoreTone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (fg, _) = CampusCoreSemantic.of(context).tone(tone);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: fg),
        const SizedBox(width: CampusCoreSpacing.x1 + 2),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(state, style: theme.textTheme.labelMedium),
            if (detail != null) Text(detail!, style: theme.textTheme.labelSmall),
          ],
        ),
      ],
    );
  }
}
