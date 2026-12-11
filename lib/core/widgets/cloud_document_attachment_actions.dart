import 'package:cloud_functions/cloud_functions.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

class PendingCloudAttachment {
  const PendingCloudAttachment({required this.path, required this.name});
  final String path;
  final String name;
}

Future<PendingCloudAttachment?> pickCloudAttachmentForRecord({
  required String storageFolder,
  required String recordId,
}) async {
  final file = await FilePicker.pickFile(
    dialogTitle: 'Choose a document attachment',
    type: FileType.custom,
    allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
  );
  if (file == null) return null;
  if (file.name.length > 180) {
    throw const FormatException('File name must be 180 characters or fewer.');
  }
  final length = await file.length();
  if (length == null || length >= 15 * 1024 * 1024) {
    throw const FormatException('File must be smaller than 15 MB.');
  }
  final extension = file.extension?.toLowerCase() ?? '';
  final contentType = switch (extension) {
    'pdf' => 'application/pdf',
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => '',
  };
  if (contentType.isEmpty) {
    throw const FormatException('Choose a PDF, JPEG, PNG, or WebP file.');
  }
  final path =
      '$storageFolder/$recordId/${DateTime.now().microsecondsSinceEpoch}.$extension';
  await FirebaseStorage.instance
      .ref(path)
      .putData(
        await file.readAsBytes(),
        SettableMetadata(contentType: contentType),
      );
  return PendingCloudAttachment(path: path, name: file.name);
}

Future<void> deleteCloudAttachment(String path) async {
  if (path.isNotEmpty) await FirebaseStorage.instance.ref(path).delete();
}

class CloudDocumentAttachmentActions extends ConsumerStatefulWidget {
  const CloudDocumentAttachmentActions({
    required this.documentId,
    required this.documentIdField,
    required this.storageFolder,
    required this.saveCallable,
    required this.attachmentPath,
    required this.attachmentName,
    required this.canUpload,
    super.key,
  });

  final String documentId;
  final String documentIdField;
  final String storageFolder;
  final String saveCallable;
  final String attachmentPath;
  final String attachmentName;
  final bool canUpload;

  @override
  ConsumerState<CloudDocumentAttachmentActions> createState() =>
      _CloudDocumentAttachmentActionsState();
}

class _CloudDocumentAttachmentActionsState
    extends ConsumerState<CloudDocumentAttachmentActions> {
  bool _busy = false;

  Future<void> _upload() async {
    setState(() => _busy = true);
    String? newPath;
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: 'Choose a document attachment',
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      );
      if (file == null) return;
      if (file.name.length > 180) {
        throw const FormatException(
          'File name must be 180 characters or fewer.',
        );
      }
      final length = await file.length();
      if (length == null || length >= 15 * 1024 * 1024) {
        throw const FormatException('File must be smaller than 15 MB.');
      }
      final extension = file.extension?.toLowerCase() ?? '';
      final contentType = switch (extension) {
        'pdf' => 'application/pdf',
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => '',
      };
      if (contentType.isEmpty) {
        throw const FormatException('Choose a PDF, JPEG, PNG, or WebP file.');
      }
      final bytes = await file.readAsBytes();
      newPath =
          '${widget.storageFolder}/${widget.documentId}/${DateTime.now().microsecondsSinceEpoch}.$extension';
      await FirebaseStorage.instance
          .ref(newPath)
          .putData(bytes, SettableMetadata(contentType: contentType));
      try {
        await FirebaseFunctions.instance
            .httpsCallable(widget.saveCallable)
            .call({
              widget.documentIdField: widget.documentId,
              'attachmentPath': newPath,
              'attachmentName': file.name,
            });
      } catch (_) {
        await FirebaseStorage.instance.ref(newPath).delete();
        rethrow;
      }
      var cleanupWarning = false;
      if (widget.attachmentPath.isNotEmpty &&
          widget.attachmentPath != newPath) {
        try {
          await FirebaseStorage.instance.ref(widget.attachmentPath).delete();
        } catch (_) {
          cleanupWarning = true;
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              cleanupWarning
                  ? 'Attachment saved; the previous file could not be removed.'
                  : 'Attachment saved.',
            ),
          ),
        );
      }
    } catch (error) {
      if (newPath != null && widget.attachmentPath != newPath) {
        try {
          await FirebaseStorage.instance.ref(newPath).delete();
        } catch (_) {
          // The original operation error is more useful to the user.
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save attachment: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final bytes = await FirebaseStorage.instance
          .ref(widget.attachmentPath)
          .getData(15 * 1024 * 1024);
      if (bytes == null) throw StateError('The file is empty or unavailable.');
      final extension = widget.attachmentName.split('.').last.toLowerCase();
      final contentType = switch (extension) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      await SharePlus.instance.share(
        ShareParams(
          title: widget.attachmentName,
          files: [
            XFile.fromData(
              bytes,
              name: widget.attachmentName,
              mimeType: contentType,
            ),
          ],
          fileNameOverrides: [widget.attachmentName],
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open attachment: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (_busy)
        const SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      else ...[
        if (widget.attachmentPath.isNotEmpty)
          IconButton(
            tooltip: 'Open document attachment',
            onPressed: _share,
            icon: const Icon(Icons.attach_file_outlined),
          ),
        if (widget.canUpload)
          IconButton(
            tooltip: widget.attachmentPath.isEmpty
                ? 'Add document attachment'
                : 'Replace document attachment',
            onPressed: _upload,
            icon: const Icon(Icons.upload_file_outlined),
          ),
      ],
    ],
  );
}
