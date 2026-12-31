import 'package:material_ui/material_ui.dart';

import 'notification_preferences.dart';

/// One alert ready for the in-app delivery path.
@immutable
class AppAlert {
  const AppAlert({
    required this.category,
    required this.title,
    required this.body,
    required this.at,
  });

  final NotificationCategory category;
  final String title;
  final String body;
  final DateTime at;
}

/// Why the delivery path accepted or held back one alert.
enum AlertDeliveryDecision { delivered, blockedByCategory, blockedByQuietHours }

/// Filters alerts with [NotificationPreferences] and delivers the accepted
/// ones to the app. School-critical alerts always pass.
class NotificationDeliveryService extends ChangeNotifier {
  NotificationDeliveryService({
    required NotificationPreferenceController preferences,
    DateTime Function()? clock,
  }) : _preferences = preferences,
       _clock = clock ?? DateTime.now;

  final NotificationPreferenceController _preferences;
  final DateTime Function() _clock;
  final List<AppAlert> _delivered = <AppAlert>[];

  AppAlert? _latest;

  /// The most recent delivered alert, or null before the first delivery.
  AppAlert? get latest => _latest;

  /// Delivered alerts in this session, oldest first. Kept bounded.
  List<AppAlert> get delivered => List<AppAlert>.unmodifiable(_delivered);

  Future<AlertDeliveryDecision> deliver({
    required NotificationCategory category,
    required String title,
    required String body,
  }) async {
    if (!_preferences.loaded) {
      try {
        await _preferences.load();
      } catch (_) {
        // Defaults are permissive except for quiet hours; delivery can still
        // decide with the defaults.
      }
    }
    final now = _clock().toLocal();
    final prefs = _preferences.preferences;
    if (!prefs.isEnabled(category)) {
      return AlertDeliveryDecision.blockedByCategory;
    }
    if (!prefs.allows(category, now)) {
      return AlertDeliveryDecision.blockedByQuietHours;
    }
    final alert = AppAlert(
      category: category,
      title: title.trim(),
      body: body.trim(),
      at: now,
    );
    _latest = alert;
    _delivered.add(alert);
    if (_delivered.length > 100) {
      _delivered.removeAt(0);
    }
    notifyListeners();
    return AlertDeliveryDecision.delivered;
  }
}

/// Supplies the preference-aware delivery service to screens below the app.
class NotificationDeliveryScope
    extends InheritedNotifier<NotificationDeliveryService> {
  const NotificationDeliveryScope({
    super.key,
    required NotificationDeliveryService service,
    required super.child,
  }) : super(notifier: service);

  static NotificationDeliveryService? maybeOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<NotificationDeliveryScope>()
        ?.notifier;
  }

  @override
  bool updateShouldNotify(NotificationDeliveryScope oldWidget) =>
      notifier != oldWidget.notifier;
}

/// Shows a snackbar in the shell when an alert passes the preference filters.
class NotificationDeliveryHost extends StatefulWidget {
  const NotificationDeliveryHost({
    super.key,
    required this.service,
    required this.child,
  });

  final NotificationDeliveryService service;
  final Widget child;

  @override
  State<NotificationDeliveryHost> createState() =>
      _NotificationDeliveryHostState();
}

class _NotificationDeliveryHostState extends State<NotificationDeliveryHost> {
  AppAlert? _seen;

  @override
  void initState() {
    super.initState();
    _seen = widget.service.latest;
    widget.service.addListener(_onDelivered);
  }

  @override
  void didUpdateWidget(covariant NotificationDeliveryHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      oldWidget.service.removeListener(_onDelivered);
      _seen = widget.service.latest;
      widget.service.addListener(_onDelivered);
    }
  }

  @override
  void dispose() {
    widget.service.removeListener(_onDelivered);
    super.dispose();
  }

  void _onDelivered() {
    final alert = widget.service.latest;
    if (alert == null || identical(alert, _seen)) return;
    _seen = alert;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      messenger.showSnackBar(
        SnackBar(
          key: Key('app-alert-${alert.category.wire}'),
          content: Text(
            alert.body.isEmpty ? alert.title : '${alert.title}: ${alert.body}',
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
