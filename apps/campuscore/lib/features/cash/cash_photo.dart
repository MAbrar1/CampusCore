import 'dart:typed_data';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import 'cash_repository.dart';

/// One photo the cashier took for an expense that needs evidence.
class CashPhoto {
  const CashPhoto({required this.bytes, required this.contentType});

  final Uint8List bytes;
  final String contentType;
}

/// Opens the camera, or the file picker when the device has no camera. Returns
/// null when the person cancels.
typedef CashPhotoCapture = Future<CashPhoto?> Function();

Future<CashPhoto?> pickCashPhoto() async {
  final picker = ImagePicker();
  XFile? file;
  try {
    file = await picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      imageQuality: 80,
    );
  } catch (_) {
    // A desktop has no camera. Fall back to the file picker.
    file = null;
  }
  file ??= await picker.pickImage(
    source: ImageSource.gallery,
    maxWidth: 1600,
    imageQuality: 80,
  );
  if (file == null) return null;
  return CashPhoto(
    bytes: await file.readAsBytes(),
    contentType: photoContentType(file.name),
  );
}

/// Opens the stored evidence photo of an expense, so an approver or an auditor
/// can see it instead of only reading that a photo exists.
Future<void> showExpensePhoto(
  BuildContext context, {
  required CashRepository repository,
  required String photoFileId,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _ExpensePhotoDialog(
      repository: repository,
      photoFileId: photoFileId,
    ),
  );
}

class _ExpensePhotoDialog extends StatefulWidget {
  const _ExpensePhotoDialog({required this.repository, required this.photoFileId});

  final CashRepository repository;
  final String photoFileId;

  @override
  State<_ExpensePhotoDialog> createState() => _ExpensePhotoDialogState();
}

class _ExpensePhotoDialogState extends State<_ExpensePhotoDialog> {
  late final Future<Uint8List> _bytes = widget.repository.expensePhoto(widget.photoFileId);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      key: const Key('cash-photo-dialog'),
      title: Text(l10n.cashPhotoTitle),
      content: SizedBox(
        width: 520,
        height: 420,
        child: FutureBuilder<Uint8List>(
          future: _bytes,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final bytes = snapshot.data;
            if (snapshot.hasError || bytes == null || bytes.isEmpty) {
              return Center(
                child: Text(
                  l10n.cashPhotoLoadFailed,
                  key: const Key('cash-photo-error'),
                  textAlign: TextAlign.center,
                ),
              );
            }
            return Center(
              child: Image.memory(
                bytes,
                key: const Key('cash-photo-image'),
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) => Text(
                  l10n.cashPhotoLoadFailed,
                  key: const Key('cash-photo-error'),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          key: const Key('cash-photo-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cashPhotoClose),
        ),
      ],
    );
  }
}

/// Reads a known image type from a file name. The server accepts only these
/// three, so an unknown suffix is sent as JPEG and the server can refuse it.
String photoContentType(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  return 'image/jpeg';
}
