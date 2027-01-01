import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/about/about_repository.dart';
import '../platform/about_info.dart';
import '../platform/app_lock.dart';
import '../platform/app_lock_settings_panel.dart';
import '../platform/notification_delivery.dart';
import '../platform/notification_preference_screen.dart';
import '../platform/notification_preferences.dart';
import '../platform/os_support.dart';
import '../platform/permission_rationale.dart';
import '../platform/settings_profile_panel.dart';
import '../platform/settings_profile_shortcuts.dart';
import '../platform/unsupported_feature_notice.dart';
import 'sync_status.dart';

/// Shortcut actions with a real destination in the shell. Actions that have no
/// screen yet stay stored in the profile but are not bound.
const Map<String, String> _shortcutDestinations = <String, String>{
  'openAbout': 'about',
  'openSettings': '/settings',
  'collectFee': '/fees',
  'markAttendance': '/attendance',
  'newAdmission': '/admissions',
  'search': '/students',
  'syncNow': '/sync',
};

/// A navigation destination in the desktop shell.
@immutable
class ShellDestination {
  const ShellDestination({
    required this.path,
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String path;
  final String Function(AppLocalizations l10n) label;
  final IconData icon;
  final IconData selectedIcon;
}

/// The role-aware application frame.
///
/// Layout follows `docs/design/UI_UX_BLUEPRINT.md`:
/// * 1024 px and wider — fixed 264 px sidebar.
/// * 900 to 1023 px — 76 px icon rail with tooltips.
/// * below 900 px — drawer, opened from the header.
///
/// Navigation is logical (start/end), so it mirrors correctly under Urdu RTL. The
/// horizontal content order is never flipped by hand; [Directionality] does it.
class CampusCoreShell extends StatelessWidget {
  const CampusCoreShell({
    super.key,
    required this.destinations,
    required this.selectedPath,
    required this.onSelect,
    required this.child,
    this.deviceOs,
    this.aboutRepository,
    this.aboutLinkLauncher,
    this.notificationPreferences,
    this.permissionRationale,
    this.appLock,
    this.canManageIdleTimeout = false,
  });

  final List<ShellDestination> destinations;
  final String selectedPath;
  final ValueChanged<String> onSelect;
  final Widget child;
  final AboutInfoRepository? aboutRepository;
  final ExternalLinkLauncher? aboutLinkLauncher;
  final NotificationPreferenceController? notificationPreferences;
  final PermissionRationaleController? permissionRationale;
  final AppLockController? appLock;
  final bool canManageIdleTimeout;

  /// Device facts used by the About entry; null uses [detectDeviceOs].
  final DeviceOs? deviceOs;

  static const double sidebarBreakpoint = 1024;
  static const double railBreakpoint = 900;

  @override
  Widget build(BuildContext context) {
    final controller = SettingsProfileStoreScope.controllerOf(context);
    final sidebarWidth = controller?.sidebarWidth ?? CampusCoreLayout.sidebar;
    final shortcuts = controller?.shortcuts ?? const <String, String>{};
    final bindings = <ShortcutActivator, VoidCallback>{};
    for (final entry in _shortcutDestinations.entries) {
      final chord = shortcuts[entry.key];
      if (chord == null) continue;
      final activator = parseSettingsShortcutChord(chord);
      if (activator == null) continue;
      final destination = entry.value;
      bindings.putIfAbsent(activator, () {
        return () {
          if (destination == 'about') {
            _showAboutDialog(
              context,
              deviceOs,
              aboutRepository,
              aboutLinkLauncher,
            );
          } else {
            onSelect(destination);
          }
        };
      });
    }
    final frame = LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width >= sidebarBreakpoint) {
          return _Frame(
            deviceOs: deviceOs,
            navigation: _NavigationPanel(
              key: const Key('cc-sidebar'),
              destinations: destinations,
              selectedPath: selectedPath,
              onSelect: onSelect,
              width: sidebarWidth,
              showLabels: true,
            ),
            aboutRepository: aboutRepository,
            aboutLinkLauncher: aboutLinkLauncher,
            notificationPreferences: notificationPreferences,
            permissionRationale: permissionRationale,
            appLock: appLock,
            canManageIdleTimeout: canManageIdleTimeout,
            child: child,
          );
        }
        if (width >= railBreakpoint) {
          return _Frame(
            deviceOs: deviceOs,
            navigation: _NavigationPanel(
              key: const Key('cc-rail'),
              destinations: destinations,
              selectedPath: selectedPath,
              onSelect: onSelect,
              width: CampusCoreLayout.sidebarCollapsed,
              showLabels: false,
            ),
            aboutRepository: aboutRepository,
            aboutLinkLauncher: aboutLinkLauncher,
            notificationPreferences: notificationPreferences,
            permissionRationale: permissionRationale,
            appLock: appLock,
            canManageIdleTimeout: canManageIdleTimeout,
            child: child,
          );
        }
        return _Frame(
          deviceOs: deviceOs,
          drawer: Drawer(
            child: SafeArea(
              child: _NavigationPanel(
                key: const Key('cc-drawer'),
                destinations: destinations,
                selectedPath: selectedPath,
                onSelect: (path) {
                  Navigator.of(context).pop();
                  onSelect(path);
                },
                width: sidebarWidth,
                showLabels: true,
              ),
            ),
          ),
          aboutRepository: aboutRepository,
          aboutLinkLauncher: aboutLinkLauncher,
          notificationPreferences: notificationPreferences,
          permissionRationale: permissionRationale,
          appLock: appLock,
          canManageIdleTimeout: canManageIdleTimeout,
          child: child,
        );
      },
    );
    final delivery = NotificationDeliveryScope.maybeOf(context);
    final hosted = delivery == null
        ? frame
        : NotificationDeliveryHost(service: delivery, child: frame);
    if (bindings.isEmpty) return hosted;
    // The autofocus node receives key events until a field takes focus. Keys
    // still bubble through this subtree while a field is focused.
    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(autofocus: true, child: hosted),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({
    required this.child,
    this.navigation,
    this.drawer,
    this.deviceOs,
    this.aboutRepository,
    this.aboutLinkLauncher,
    this.notificationPreferences,
    this.permissionRationale,
    this.appLock,
    this.canManageIdleTimeout = false,
  });

  final Widget child;
  final Widget? navigation;
  final Widget? drawer;
  final DeviceOs? deviceOs;
  final AboutInfoRepository? aboutRepository;
  final ExternalLinkLauncher? aboutLinkLauncher;
  final NotificationPreferenceController? notificationPreferences;
  final PermissionRationaleController? permissionRationale;
  final AppLockController? appLock;
  final bool canManageIdleTimeout;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final brand = TenantBrandScope.maybeOf(context);
    final title = brand != null && brand.nameLatin.trim().isNotEmpty
        ? brand.nameLatin.trim()
        : l10n.appTitle;
    return Scaffold(
      drawer: drawer,
      appBar: AppBar(
        title: Row(
          children: [
            Icon(
              Icons.school_outlined,
              size: 20,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: CampusCoreSpacing.x2),
            Flexible(
              child: Text(
                title,
                key: const Key('cc-shell-title'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          if (appLock != null)
            IconButton(
              key: const Key('cc-app-lock'),
              tooltip: 'App lock',
              icon: const Icon(Icons.lock),
              onPressed: () => showAppLockSettingsDialog(
                context,
                controller: appLock!,
                canSetIdleTimeout: canManageIdleTimeout,
                deviceOs: deviceOs ?? detectDeviceOs(),
              ),
            ),
          if (notificationPreferences != null)
            IconButton(
              key: const Key('cc-notification-preferences'),
              tooltip: 'Notification preferences',
              icon: const Icon(Icons.notifications_outlined),
              onPressed: () {
                final limited = const OsSupportPolicy().check(
                  deviceOs ?? detectDeviceOs(),
                  PlatformFeature.notificationPreferences,
                );
                if (limited != null) {
                  final urdu =
                      Localizations.localeOf(context).languageCode == 'ur';
                  showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      key: const Key('cc-notification-notice-dialog'),
                      title: Text(
                        urdu
                            ? 'اطلاعات کی ترجیحات'
                            : 'Notification preferences',
                      ),
                      content: SingleChildScrollView(
                        child: UnsupportedFeatureNotice(
                          title: urdu
                              ? 'اس ڈیوائس پر اطلاعات کی ترجیحات دستیاب نہیں'
                              : 'Notification preferences are not available on this device',
                          message: urdu
                              ? 'یہ آپریٹنگ سسٹم اس فیچر کو سپورٹ نہیں کرتا۔ الرٹس ایپ کے اندر دکھائی دیتے رہیں گے۔'
                              : 'This operating system does not support this feature. Alerts still show inside CampusCore.',
                          alternativeLabel: urdu
                              ? 'ایپ کے اندر الرٹس دیکھتے رہیں'
                              : 'Keep reading alerts inside the app',
                        ),
                      ),
                      actions: [
                        TextButton(
                          key: const Key('cc-notification-notice-close'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(urdu ? 'بند کریں' : 'Close'),
                        ),
                      ],
                    ),
                  );
                  return;
                }
                showDialog<void>(
                  context: context,
                  builder: (_) => NotificationPreferenceCentreDialog(
                    controller: notificationPreferences!,
                    permissionController: permissionRationale,
                  ),
                );
              },
            ),
          const _SyncChip(),
          _AboutButton(
            deviceOs: deviceOs,
            aboutRepository: aboutRepository,
            aboutLinkLauncher: aboutLinkLauncher,
          ),
          const SizedBox(width: CampusCoreSpacing.x4),
        ],
      ),
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (navigation != null) navigation!,
            if (navigation != null) const VerticalDivider(width: 1),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _NavigationPanel extends StatelessWidget {
  const _NavigationPanel({
    super.key,
    required this.destinations,
    required this.selectedPath,
    required this.onSelect,
    required this.width,
    required this.showLabels,
  });

  final List<ShellDestination> destinations;
  final String selectedPath;
  final ValueChanged<String> onSelect;
  final double width;
  final bool showLabels;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Container(
      width: width,
      color: theme.colorScheme.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          vertical: CampusCoreSpacing.x3,
          horizontal: CampusCoreSpacing.x2,
        ),
        child: Column(
          children: [
            for (final destination in destinations)
              Padding(
                padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x1),
                child: _NavItem(
                  key: Key('cc-nav-${destination.path}'),
                  destination: destination,
                  label: destination.label(l10n),
                  selected: destination.path == selectedPath,
                  showLabel: showLabels,
                  onTap: () => onSelect(destination.path),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    super.key,
    required this.destination,
    required this.label,
    required this.selected,
    required this.showLabel,
    required this.onTap,
  });

  final ShellDestination destination;
  final String label;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = selected
        ? theme.colorScheme.primaryContainer
        : theme.colorScheme.surface;
    final foreground = selected
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSurfaceVariant;

    final content = Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: CampusCoreLayout.touchMin,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: showLabel ? CampusCoreSpacing.x3 : 0,
            vertical: CampusCoreSpacing.x2 + 2,
          ),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
          ),
          child: Row(
            mainAxisAlignment: showLabel
                ? MainAxisAlignment.start
                : MainAxisAlignment.center,
            children: [
              Icon(
                selected ? destination.selectedIcon : destination.icon,
                size: 20,
                color: foreground,
              ),
              if (showLabel) ...[
                const SizedBox(width: CampusCoreSpacing.x3),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: foreground,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return showLabel ? content : Tooltip(message: label, child: content);
  }
}

void _showAboutDialog(
  BuildContext context,
  DeviceOs? deviceOs, [
  AboutInfoRepository? aboutRepository,
  ExternalLinkLauncher? aboutLinkLauncher,
]) {
  final l10n = AppLocalizations.of(context);
  final snapshot = SyncStatusScope.of(context);
  showDialog<void>(
    context: context,
    builder: (_) => CampusCoreAboutDialog(
      deviceOs: deviceOs ?? detectDeviceOs(),
      workspaceStatus: _syncSummary(l10n, snapshot),
      aboutRepository: aboutRepository,
      linkLauncher: aboutLinkLauncher,
    ),
  );
}

class _AboutButton extends StatelessWidget {
  const _AboutButton({
    this.deviceOs,
    this.aboutRepository,
    this.aboutLinkLauncher,
  });

  final DeviceOs? deviceOs;
  final AboutInfoRepository? aboutRepository;
  final ExternalLinkLauncher? aboutLinkLauncher;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final urdu = l10n.localeName.startsWith('ur');
    final label = urdu ? 'CampusCore کے بارے میں' : 'About CampusCore';
    return IconButton(
      key: const Key('cc-info-button'),
      tooltip: label,
      icon: const Icon(Icons.info_outline),
      onPressed: () => _showAboutDialog(
        context,
        deviceOs,
        aboutRepository,
        aboutLinkLauncher,
      ),
    );
  }
}

String _syncSummary(AppLocalizations l10n, SyncSnapshot snapshot) =>
    switch (snapshot.state) {
      SyncState.synced => l10n.syncedStatus,
      SyncState.syncing => l10n.syncPending,
      SyncState.offline =>
        snapshot.pendingCount > 0
            ? '${l10n.offlineStatus} · ${snapshot.pendingCount}'
            : l10n.offlineStatus,
      SyncState.reviewNeeded => l10n.reviewNeeded,
    };

class _SyncChip extends StatelessWidget {
  const _SyncChip();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final snapshot = SyncStatusScope.of(context);
    final tone = switch (snapshot.state) {
      SyncState.synced => CampusCoreTone.success,
      SyncState.syncing => CampusCoreTone.info,
      SyncState.offline => CampusCoreTone.warning,
      SyncState.reviewNeeded => CampusCoreTone.danger,
    };
    return CampusCoreStatusPill(
      label: _syncSummary(l10n, snapshot),
      tone: tone,
    );
  }
}
