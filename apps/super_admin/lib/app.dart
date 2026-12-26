import 'dart:async';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'core/console_api.dart';
import 'features/tenants/tenant_detail_screen.dart';
import 'features/tenants/tenants_screen.dart';

/// Separately signed platform console app.
/// Shares `campuscore_ui_kit` tokens/guardrails and `campuscore_l10n`,
/// without tenant-specific branding.
class CampusCoreConsoleApp extends StatelessWidget {
  const CampusCoreConsoleApp({
    super.key,
    this.localeOverride,
    this.onBootstrapComplete,
    this.bootstrapRunner,
    this.api,
  });

  final Locale? localeOverride;
  final VoidCallback? onBootstrapComplete;
  final Future<void> Function(BuildContext context)? bootstrapRunner;

  /// When an API is supplied the console opens on the tenant directory; without one it
  /// stays on the neutral bootstrap screen, so the app never pretends to be connected.
  final ConsoleApi? api;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      onGenerateTitle: (ctx) => AppLocalizations.of(ctx).consoleTitle,
      debugShowCheckedModeBanner: false,
      theme: CampusCoreTheme.light(),
      darkTheme: CampusCoreTheme.dark(),
      locale: localeOverride,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (ctx, child) {
        final effectiveLocale = localeOverride ?? Localizations.localeOf(ctx);
        final baseTheme = Theme.of(ctx);
        return Theme(
          data: CampusCoreTheme.forLocale(baseTheme, effectiveLocale),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: api == null
          ? ConsoleBootstrapScreen(
              onBootstrapComplete: onBootstrapComplete,
              bootstrapRunner: bootstrapRunner,
            )
          : TenantsScreen(
              repository: api!.tenants,
              detailBuilder: (tenant) => TenantDetailScreen(
                tenant: tenant,
                invites: api!.invites,
                branches: api!.branches,
                trials: api!.trials,
                devices: api!.devices,
                support: api!.support,
                cost: api!.cost,
              ),
            ),
    );
  }
}

enum _BootstrapPhase { initializing, ready, failed }

class ConsoleBootstrapScreen extends StatefulWidget {
  const ConsoleBootstrapScreen({
    super.key,
    this.onBootstrapComplete,
    this.bootstrapRunner,
  });

  final VoidCallback? onBootstrapComplete;
  final Future<void> Function(BuildContext context)? bootstrapRunner;

  @override
  State<ConsoleBootstrapScreen> createState() => _ConsoleBootstrapScreenState();
}

class _ConsoleBootstrapScreenState extends State<ConsoleBootstrapScreen> {
  _BootstrapPhase _phase = _BootstrapPhase.initializing;
  String? _errorDetail;

  @override
  void initState() {
    super.initState();
    unawaited(_runBootstrap());
  }

  Future<void> _runBootstrap() async {
    if (!mounted) return;
    setState(() {
      _phase = _BootstrapPhase.initializing;
      _errorDetail = null;
    });

    try {
      if (widget.bootstrapRunner != null) {
        await widget.bootstrapRunner!(context);
      } else {
        // Default minimal frame-ready step; replace with session/config init.
        // A microtask, not a zero-duration timer, so a widget test leaves no pending timer.
        await Future<void>.microtask(() {});
      }
      if (!mounted) return;
      setState(() => _phase = _BootstrapPhase.ready);
      widget.onBootstrapComplete?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _BootstrapPhase.failed;
        _errorDetail = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.consoleTitle),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x8),
            child: _buildContent(theme, l10n),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(ThemeData theme, AppLocalizations l10n) {
    switch (_phase) {
      case _BootstrapPhase.initializing:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.consoleScaffoldBody,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x6),
            const LinearProgressIndicator(),
          ],
        );

      case _BootstrapPhase.ready:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.consoleScaffoldBody,
              style: theme.textTheme.bodyMedium,
            ),
            if (widget.onBootstrapComplete != null) ...[
              const SizedBox(height: CampusCoreSpacing.x4),
              FilledButton(
                onPressed: widget.onBootstrapComplete,
                child: const Text('Continue'),
              ),
            ],
          ],
        );

      case _BootstrapPhase.failed:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline,
              color: theme.colorScheme.error,
              size: 32,
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text(
              _errorDetail ?? 'Console initialization failed.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x4),
            FilledButton.icon(
              onPressed: () => unawaited(_runBootstrap()),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        );
    }
  }
}
