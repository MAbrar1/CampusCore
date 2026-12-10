import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'theme.dart';

class CampusCorePageHeader extends StatelessWidget {
  const CampusCorePageHeader({super.key, required this.title, this.subtitle, this.eyebrow, this.actions = const []});
  final String title;
  final String? subtitle;
  final String? eyebrow;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
        final compact = constraints.maxWidth < 620;
        final heading = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (eyebrow != null)
            Text(eyebrow!.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: CampusCoreColors.goldDeep, letterSpacing: 1.2, fontWeight: FontWeight.w700)),
          Text(title, style: Theme.of(context).textTheme.headlineMedium),
          if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: CampusCoreColors.secondary)),
        ]);
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: compact
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, if (actions.isNotEmpty) ...[const SizedBox(height: 12), Wrap(spacing: 8, runSpacing: 8, children: actions)]])
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: heading), ...actions]),
        );
      });
}

class CampusCoreMetricCard extends StatelessWidget {
  const CampusCoreMetricCard({super.key, required this.label, required this.value, this.helper, this.icon, this.tone = CampusCoreTone.neutral});
  final String label;
  final String value;
  final String? helper;
  final IconData? icon;
  final CampusCoreTone tone;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      CampusCoreTone.success => CampusCoreColors.success,
      CampusCoreTone.warning => CampusCoreColors.warning,
      CampusCoreTone.danger => CampusCoreColors.danger,
      CampusCoreTone.info => CampusCoreColors.sapphire,
      CampusCoreTone.neutral => CampusCoreColors.emerald,
    };
    return Card(child: Padding(
      padding: const EdgeInsets.all(CampusCoreSpacing.x4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: CampusCoreColors.secondary))), if (icon != null) Icon(icon, size: 19, color: color)]),
        const SizedBox(height: 14),
        Text(value, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
        if (helper != null) ...[const SizedBox(height: 6), Text(helper!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: CampusCoreColors.muted))],
      ]),
    ));
  }
}

enum CampusCoreTone { neutral, success, warning, danger, info }

class CampusCoreStatusPill extends StatelessWidget {
  const CampusCoreStatusPill({super.key, required this.label, this.tone = CampusCoreTone.neutral});
  final String label;
  final CampusCoreTone tone;
  @override
  Widget build(BuildContext context) {
    final foreground = switch (tone) {
      CampusCoreTone.success => CampusCoreColors.success,
      CampusCoreTone.warning => CampusCoreColors.warning,
      CampusCoreTone.danger => CampusCoreColors.danger,
      CampusCoreTone.info => CampusCoreColors.sapphire,
      CampusCoreTone.neutral => CampusCoreColors.secondary,
    };
    final background = switch (tone) {
      CampusCoreTone.success => const Color(0xFFE6F5ED),
      CampusCoreTone.warning => const Color(0xFFFBF0D9),
      CampusCoreTone.danger => const Color(0xFFFDE9EC),
      CampusCoreTone.info => const Color(0xFFEAF1FF),
      CampusCoreTone.neutral => const Color(0xFFEEF2EF),
    };
    return Semantics(label: 'Status: $label', child: DecoratedBox(
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: foreground, fontWeight: FontWeight.w700)),
      ),
    ));
  }
}

class CampusCoreEmptyState extends StatelessWidget {
  const CampusCoreEmptyState({super.key, required this.title, required this.description, this.action});
  final String title;
  final String description;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: Padding(padding: const EdgeInsets.all(32), child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.inbox_outlined, size: 38, color: CampusCoreColors.muted),
      const SizedBox(height: 12),
      Text(title, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 6),
      Text(description, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: CampusCoreColors.secondary), textAlign: TextAlign.center),
      if (action != null) ...[const SizedBox(height: 16), action!],
    ])),
  ));
}

class CampusCoreSyncBadge extends StatelessWidget {
  const CampusCoreSyncBadge({super.key, required this.state, this.detail});
  final String state;
  final String? detail;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
    const Icon(Icons.cloud_done_outlined, size: 16, color: CampusCoreColors.success),
    const SizedBox(width: 6),
    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(state, style: Theme.of(context).textTheme.labelMedium),
      if (detail != null) Text(detail!, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: CampusCoreColors.muted)),
    ]),
  ]);
}
