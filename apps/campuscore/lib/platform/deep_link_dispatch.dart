import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'deep_link.dart';
import 'os_support.dart';
import 'os_support_text.dart';
import 'unsupported_feature_notice.dart';

/// Native runners send a CampusCore link here when the OS opens one.
const MethodChannel campusCoreDeepLinkChannel = MethodChannel(
  'app.campuscore/deep_links',
);

/// Opens a parsed CampusCore link, or shows a safe localized notice.
///
/// Valid links go through the router, so the existing role and permission
/// guards still apply. Tenant isolation stays in the workspace repositories
/// and on the server: this function never loads data itself.
Future<void> openCampusCoreDeepLink(
  BuildContext context,
  String raw, {
  DeviceOs? deviceOs,
  GoRouter? router,
}) async {
  final resolution = DeepLinkParser.parse(raw, deviceOs: deviceOs);
  if (resolution.isAvailable) {
    (router ?? GoRouter.of(context)).go(resolution.route!);
    return;
  }
  final l10n = AppLocalizations.of(context);
  final limit = resolution.limit;
  final title = localizedFeatureTitle(l10n, PlatformFeature.deepLinks);
  final message = limit == null
      ? l10n.osDeepLinksInvalidMessage
      : localizedFeatureUnavailableMessage(
          l10n,
          PlatformFeature.deepLinks,
          limit,
        );
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const Key('cc-deep-link-notice-dialog'),
      title: Text(l10n.osDeepLinkDialogTitle),
      content: SingleChildScrollView(
        child: UnsupportedFeatureNotice(
          title: title,
          message: message,
          alternativeLabel: localizedFeatureAlternative(
            l10n,
            PlatformFeature.deepLinks,
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('cc-deep-link-notice-close'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(l10n.actionClose),
        ),
      ],
    ),
  );
}
