import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The permissions CampusCore asks for only when a feature needs them (AP-10).
enum PermissionKind { camera, location, contacts, notifications }

class PermissionRationale {
  const PermissionRationale({
    required this.kind,
    required this.title,
    required this.reason,
    required this.deniedFallback,
  });

  final PermissionKind kind;
  final String title;
  final String reason;

  /// What still works when the person denies or the OS refuses the permission.
  final String deniedFallback;
}

const Map<PermissionKind, PermissionRationale> kPermissionRationales = {
  PermissionKind.camera: PermissionRationale(
    kind: PermissionKind.camera,
    title: 'Camera',
    reason:
        'The camera is used only to take a student photo, a receipt or expense evidence when you choose that action. Photos are saved only in the workspace you select.',
    deniedFallback:
        'You can still pick an existing photo from a file. Camera actions stay hidden.',
  ),
  PermissionKind.location: PermissionRationale(
    kind: PermissionKind.location,
    title: 'Location',
    reason:
        'Location is used only during a transport trip or gate check that needs the current stop or branch position. It is not tracked in the background.',
    deniedFallback:
        'You can still record the trip or gate entry manually; distance and live position stay unavailable.',
  ),
  PermissionKind.contacts: PermissionRationale(
    kind: PermissionKind.contacts,
    title: 'Contacts',
    reason:
        'Contacts are used only when you tap to pick a guardian phone number for a message or call. The address book is never uploaded.',
    deniedFallback:
        'You can still type the phone number by hand.',
  ),
  PermissionKind.notifications: PermissionRationale(
    kind: PermissionKind.notifications,
    title: 'Notifications',
    reason:
        'Notifications show school alerts, approvals and fee reminders. Each person can choose categories and quiet hours inside the app.',
    deniedFallback:
        'The in-app inbox and alerts still show inside CampusCore; only OS notifications stay off.',
  ),
};

enum PermissionStatus { notRequested, granted, denied, permanentlyDenied }

/// The OS permission boundary. The default channel degrades gracefully when a
/// platform has no native handler or the person denies the request.
abstract interface class PermissionGateway {
  Future<PermissionStatus> status(PermissionKind kind);
  Future<PermissionStatus> request(PermissionKind kind);
}

class MethodChannelPermissionGateway implements PermissionGateway {
  const MethodChannelPermissionGateway({
    MethodChannel channel = const MethodChannel('campuscore/permissions'),
  }) : _channel = channel;

  final MethodChannel _channel;

  @override
  Future<PermissionStatus> status(PermissionKind kind) async {
    try {
      final raw = await _channel.invokeMethod<String>('status', {
        'permission': kind.name,
      });
      return _statusFromWire(raw);
    } catch (_) {
      return PermissionStatus.notRequested;
    }
  }

  @override
  Future<PermissionStatus> request(PermissionKind kind) async {
    try {
      final raw = await _channel.invokeMethod<String>('request', {
        'permission': kind.name,
      });
      return _statusFromWire(raw);
    } catch (_) {
      // No native handler or the prompt failed: treat as denied and let the
      // feature use its plain fallback. Never crash and never loop prompts.
      return PermissionStatus.denied;
    }
  }
}

class MemoryPermissionGateway implements PermissionGateway {
  final Map<PermissionKind, PermissionStatus> statuses =
      <PermissionKind, PermissionStatus>{};
  final Map<PermissionKind, PermissionStatus> requestResults =
      <PermissionKind, PermissionStatus>{};
  final List<PermissionKind> requested = <PermissionKind>[];

  @override
  Future<PermissionStatus> status(PermissionKind kind) async =>
      statuses[kind] ?? PermissionStatus.notRequested;

  @override
  Future<PermissionStatus> request(PermissionKind kind) async {
    requested.add(kind);
    final result = requestResults[kind] ?? PermissionStatus.granted;
    statuses[kind] = result;
    return result;
  }
}

PermissionStatus _statusFromWire(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'granted':
      return PermissionStatus.granted;
    case 'denied':
      return PermissionStatus.denied;
    case 'permanently_denied':
    case 'restricted':
      return PermissionStatus.permanentlyDenied;
    default:
      return PermissionStatus.notRequested;
  }
}

/// Shows a plain-language reason before the OS prompt (AP-10).
///
/// The controller asks only when a feature needs the permission. A denied or
/// unavailable permission becomes a graceful fallback message, not a crash.
class PermissionRationaleController extends ChangeNotifier {
  PermissionRationaleController({PermissionGateway? gateway})
      : _gateway = gateway ?? const MethodChannelPermissionGateway();

  final PermissionGateway _gateway;
  final Map<PermissionKind, PermissionStatus> _statuses =
      <PermissionKind, PermissionStatus>{};

  PermissionStatus statusOf(PermissionKind kind) => _statuses[kind] ??
      PermissionStatus.notRequested;

  PermissionRationale rationaleFor(PermissionKind kind) =>
      kPermissionRationales[kind]!;

  /// Called before the OS prompt. Returns true only when [accepted] and the OS
  /// granted the permission. The reason is always shown for a first request.
  Future<bool> requestWhenNeeded(
    PermissionKind kind, {
    required Future<bool> Function(PermissionRationale rationale) showRationale,
  }) async {
    final current = await _gateway.status(kind);
    if (current == PermissionStatus.granted) {
      _statuses[kind] = current;
      notifyListeners();
      return true;
    }
    if (current == PermissionStatus.permanentlyDenied) {
      _statuses[kind] = current;
      notifyListeners();
      return false;
    }
    final accepted = await showRationale(rationaleFor(kind));
    if (!accepted) {
      _statuses[kind] = PermissionStatus.denied;
      notifyListeners();
      return false;
    }
    final result = await _gateway.request(kind);
    _statuses[kind] = result;
    notifyListeners();
    return result == PermissionStatus.granted;
  }

  /// A short honest sentence for a denied permission, used by the feature.
  String fallbackMessage(PermissionKind kind) =>
      rationaleFor(kind).deniedFallback;
}
