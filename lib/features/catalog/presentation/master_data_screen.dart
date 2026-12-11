import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/export_service.dart';
import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../data/master_data_repository.dart';
import '../domain/record_spec.dart';

final masterDataSpecs = {
  for (final spec in [productSpec, categorySpec, supplierSpec, customerSpec])
    spec.collection: spec,
};

final masterRecordsProvider =
    StreamProvider.family<
      List<QueryDocumentSnapshot<Map<String, dynamic>>>,
      String
    >((ref, collection) {
      return ref
          .watch(masterDataRepositoryProvider)
          .watch(masterDataSpecs[collection]!);
    });

const _collectionAccess = <String, Set<AppRole>>{
  'products': {
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
    AppRole.sales,
    AppRole.accountant,
  },
  'categories': {AppRole.administrator, AppRole.manager},
  'suppliers': {
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
    AppRole.accountant,
  },
  'customers': {
    AppRole.administrator,
    AppRole.manager,
    AppRole.sales,
    AppRole.accountant,
  },
};

class MasterDataScreen extends ConsumerStatefulWidget {
  const MasterDataScreen({
    super.key,
    required this.collection,
    required this.selectedRoute,
  });
  final String collection;
  final String selectedRoute;

  @override
  ConsumerState<MasterDataScreen> createState() => _MasterDataScreenState();
}

class _MasterDataScreenState extends ConsumerState<MasterDataScreen> {
  final _search = TextEditingController();
  bool _showArchived = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  RecordSpec get _spec => masterDataSpecs[widget.collection]!;

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) =>
          Scaffold(body: Center(child: Text('Could not load access: $error'))),
      data: (value) {
        if (value == null ||
            !_collectionAccess[widget.collection]!.contains(value)) {
          return const Scaffold(
            body: Center(child: Text('You do not have access to this module.')),
          );
        }
        return AppShell(
          title: _spec.title,
          role: value,
          selectedRoute: widget.selectedRoute,
          child: _body(context, value),
        );
      },
    );
  }

  Widget _body(BuildContext context, AppRole role) {
    final canWrite = _canWrite(role, widget.collection);
    final records = ref.watch(masterRecordsProvider(widget.collection));
    return records.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Could not load ${_spec.title.toLowerCase()}: $error'),
        ),
      ),
      data: (all) {
        final query = _search.text.trim().toLowerCase();
        final items = all.where((doc) {
          final data = doc.data();
          if (!_showArchived && data['active'] == false) return false;
          return query.isEmpty ||
              [doc.id, ...data.values].whereType<String>().any(
                (text) => text.toLowerCase().contains(query),
              );
        }).toList();
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: 380,
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Search ${_spec.title.toLowerCase()}',
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                _search.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.clear),
                            ),
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(
                      selected: _showArchived,
                      label: const Text('Show archived'),
                      onSelected: (value) =>
                          setState(() => _showArchived = value),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _exportRecords(items, pdf: true),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('PDF'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _exportRecords(items, pdf: false),
                      icon: const Icon(Icons.table_view_outlined),
                      label: const Text('Excel'),
                    ),
                    if (canWrite)
                      FilledButton.icon(
                        onPressed: () => _editRecord(context, role),
                        icon: const Icon(Icons.add),
                        label: Text('Add ${_spec.singular.toLowerCase()}'),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              '${items.length} ${items.length == 1 ? _spec.singular.toLowerCase() : _spec.title.toLowerCase()}',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            if (items.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    children: [
                      const Icon(Icons.inventory_2_outlined, size: 36),
                      const SizedBox(height: 12),
                      Text(
                        query.isEmpty
                            ? 'No ${_spec.title.toLowerCase()} yet'
                            : 'No matches found',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (query.isEmpty && canWrite) ...[
                        const SizedBox(height: 8),
                        const Text('Add a record to get started.'),
                      ],
                    ],
                  ),
                ),
              )
            else
              ...items.map((doc) => _recordCard(context, doc, canWrite, role)),
          ],
        );
      },
    );
  }

  Widget _recordCard(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    bool canWrite,
    AppRole role,
  ) {
    final data = doc.data();
    final title = data['name'] as String? ?? doc.id;
    final subtitle = _subtitle(data);
    final archived = data['active'] == false;
    final imagePath = data['imagePath'] as String? ?? '';
    return Card(
      child: ListTile(
        leading: imagePath.isEmpty
            ? CircleAvatar(child: Icon(_icon(widget.collection)))
            : _SecureStorageImage(
                path: imagePath,
                width: 44,
                height: 44,
                fallback: CircleAvatar(child: Icon(_icon(widget.collection))),
              ),
        title: Text(title),
        subtitle: Text(
          subtitle.isEmpty ? doc.id : subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (archived) const Chip(label: Text('Archived')),
            if ((data['attachmentPath'] as String? ?? '').isNotEmpty)
              IconButton(
                tooltip: 'Open attachment',
                onPressed: () => _shareAttachment(doc),
                icon: const Icon(Icons.attach_file_outlined),
              ),
            if (widget.collection == 'products')
              IconButton(
                tooltip: 'Print barcode label',
                onPressed: () => _shareBarcodeLabel(data, doc.id),
                icon: const Icon(Icons.qr_code_2_outlined),
              ),
            if (canWrite)
              IconButton(
                tooltip: 'Edit ${_spec.singular.toLowerCase()}',
                onPressed: () => _editRecord(context, role, existing: doc),
                icon: const Icon(Icons.edit_outlined),
              ),
            if (canWrite && !archived)
              IconButton(
                tooltip: 'Archive ${_spec.singular.toLowerCase()}',
                onPressed: () => _confirmArchive(context, doc),
                icon: const Icon(Icons.archive_outlined),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _shareBarcodeLabel(
    Map<String, dynamic> data,
    String productId,
  ) async {
    try {
      await ExportService.shareBarcodeLabel(
        productName: data['name'] as String? ?? productId,
        sku: data['sku'] as String? ?? productId,
        barcode: data['barcode'] as String? ?? '',
      );
    } catch (error) {
      if (mounted) {
        _toast('Could not create barcode label: $error', error: true);
      }
    }
  }

  String _subtitle(Map<String, dynamic> data) {
    final keys = switch (widget.collection) {
      'products' => ['sku', 'category', 'brand', 'model', 'barcode'],
      'categories' => ['parentCategory', 'description'],
      'suppliers' => ['contactPerson', 'country', 'phone', 'email'],
      'customers' => ['customerType', 'phone', 'email', 'city'],
      _ => <String>[],
    };
    return keys
        .map((key) => data[key])
        .whereType<String>()
        .where((value) => value.trim().isNotEmpty)
        .take(3)
        .join(' · ');
  }

  Future<void> _confirmArchive(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Archive ${_spec.singular.toLowerCase()}?'),
        content: Text(
          '“${doc.data()['name']}” will be hidden from active lists. Its record will be preserved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (approved != true) return;
    try {
      await ref.read(masterDataRepositoryProvider).archive(_spec, doc.id);
      if (mounted) _toast('Record archived.');
    } catch (error) {
      if (mounted) _toast('Could not archive record: $error', error: true);
    }
  }

  Future<void> _editRecord(
    BuildContext context,
    AppRole role, {
    QueryDocumentSnapshot<Map<String, dynamic>>? existing,
  }) async {
    final result = await showDialog<_MasterDataFormResult>(
      context: context,
      builder: (_) => _RecordForm(
        spec: _spec,
        initial: existing?.data(),
        role: role,
        existingId: existing?.id,
      ),
    );
    if (result == null) return;
    final values = Map<String, dynamic>.from(result.values);
    final repository = ref.read(masterDataRepositoryProvider);
    final uploadedImagePaths = <String>[];
    try {
      if (_spec.collection == 'products' && result.pendingImages.isNotEmpty) {
        final sku = (values['sku'] as String).trim().toUpperCase();
        for (var index = 0; index < result.pendingImages.length; index++) {
          final image = result.pendingImages[index];
          final imagePath =
              'products/$sku/${DateTime.now().microsecondsSinceEpoch + index}.${image.extension}';
          uploadedImagePaths.add(imagePath);
          await FirebaseStorage.instance
              .ref(imagePath)
              .putData(
                image.bytes,
                SettableMetadata(contentType: image.contentType),
              );
        }
        final imagePaths = [...result.imagePaths, ...uploadedImagePaths];
        values['imagePaths'] = imagePaths;
        values['imagePath'] = imagePaths.firstOrNull ?? '';
      }
      final savedId = await repository.save(_spec, values, id: existing?.id);
      String? uploadedDocumentPath;
      if (result.pendingDocument != null) {
        final folder = _spec.collection == 'suppliers'
            ? 'supplier_documents'
            : 'customer_documents';
        uploadedDocumentPath =
            '$folder/$savedId/${DateTime.now().microsecondsSinceEpoch}.${result.pendingDocument!.extension}';
        try {
          await FirebaseStorage.instance
              .ref(uploadedDocumentPath)
              .putData(
                result.pendingDocument!.bytes,
                SettableMetadata(
                  contentType: result.pendingDocument!.contentType,
                ),
              );
          values['attachmentPath'] = uploadedDocumentPath;
          values['attachmentName'] = result.pendingDocument!.fileName;
          await repository.save(_spec, values, id: savedId);
        } catch (error) {
          try {
            await FirebaseStorage.instance.ref(uploadedDocumentPath).delete();
          } catch (_) {
            // The attachment is not linked; a partially committed upload can
            // be removed from Storage after inspecting its path.
          }
          if (mounted) {
            _toast(
              'Record saved, but its attachment could not be saved: $error',
              error: true,
            );
          }
          return;
        }
      }
      var cleanupWarning = false;
      if (_spec.collection == 'products') {
        final keptPaths = (values['imagePaths'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .toSet();
        for (final oldImagePath in result.originalImagePaths) {
          if (!keptPaths.contains(oldImagePath)) {
            try {
              await FirebaseStorage.instance.ref(oldImagePath).delete();
            } catch (_) {
              cleanupWarning = true;
            }
          }
        }
      }
      final oldDocumentPath = result.attachmentPath;
      if (oldDocumentPath.isNotEmpty &&
          oldDocumentPath != values['attachmentPath']) {
        try {
          await FirebaseStorage.instance.ref(oldDocumentPath).delete();
        } catch (_) {
          cleanupWarning = true;
        }
      }
      if (mounted) {
        _toast(
          cleanupWarning
              ? '${_spec.singular} saved; an old file could not be removed.'
              : '${_spec.singular} saved.',
        );
      }
    } catch (error) {
      for (final uploadedImagePath in uploadedImagePaths) {
        try {
          await FirebaseStorage.instance.ref(uploadedImagePath).delete();
        } catch (_) {
          // The record save error is the useful error; a partially committed
          // upload can be cleaned from Storage if needed.
        }
      }
      if (mounted) {
        _toast(
          'Could not save ${_spec.singular.toLowerCase()}: $error',
          error: true,
        );
      }
    }
  }

  Future<void> _shareAttachment(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final data = doc.data();
    final path = data['attachmentPath'] as String? ?? '';
    if (path.isEmpty) return;
    try {
      final bytes = await FirebaseStorage.instance
          .ref(path)
          .getData(15 * 1024 * 1024);
      if (bytes == null) throw StateError('The file is empty or unavailable.');
      final fileName = data['attachmentName'] as String? ?? 'attachment';
      final extension = fileName.split('.').last.toLowerCase();
      final mimeType = switch (extension) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      await SharePlus.instance.share(
        ShareParams(
          title: fileName,
          files: [XFile.fromData(bytes, name: fileName, mimeType: mimeType)],
          fileNameOverrides: [fileName],
        ),
      );
    } catch (error) {
      if (mounted) _toast('Could not open attachment: $error', error: true);
    }
  }

  Future<void> _exportRecords(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> records, {
    required bool pdf,
  }) async {
    final headers = [
      'Record ID',
      ..._spec.fields.map(
        (field) => field.label.replaceAll(' (minor units)', ''),
      ),
      'Status',
    ];
    final rows = records.map((doc) {
      final data = doc.data();
      return <Object?>[
        doc.id,
        ..._spec.fields.map((field) {
          final value = data[field.key];
          if (field.kind == RecordFieldKind.money && value is num) {
            return value / 100;
          }
          if (value is Timestamp) return value.toDate();
          return value ?? '';
        }),
        data['active'] == false ? 'Archived' : 'Active',
      ];
    }).toList();
    try {
      if (pdf) {
        await ExportService.sharePdf(
          title: _spec.title,
          subtitle: '${rows.length} records · ${DateTime.now().toLocal()}',
          headers: headers,
          rows: rows,
        );
      } else {
        await ExportService.shareExcel(
          title: _spec.title,
          subtitle: '${rows.length} records · ${DateTime.now().toLocal()}',
          headers: headers,
          rows: rows,
        );
      }
    } catch (error) {
      if (mounted) {
        _toast(
          'Could not export ${_spec.title.toLowerCase()}: $error',
          error: true,
        );
      }
    }
  }

  void _toast(String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }
}

class _RecordForm extends StatefulWidget {
  const _RecordForm({
    required this.spec,
    required this.role,
    required this.existingId,
    this.initial,
  });
  final RecordSpec spec;
  final AppRole role;
  final String? existingId;
  final Map<String, dynamic>? initial;

  @override
  State<_RecordForm> createState() => _RecordFormState();
}

class _RecordFormState extends State<_RecordForm> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, String> _choices = {};
  final List<String> _imagePaths = [];
  final List<String> _originalImagePaths = [];
  final List<_ProductImageDraft> _pendingImages = [];
  String _attachmentPath = '';
  String _originalAttachmentPath = '';
  String _attachmentName = '';
  _StoredDocumentDraft? _pendingDocument;

  @override
  void initState() {
    super.initState();
    if (widget.spec.collection == 'products') {
      final storedPaths = widget.initial?['imagePaths'];
      if (storedPaths is List) {
        _imagePaths.addAll(
          storedPaths.whereType<String>().where((p) => p.isNotEmpty),
        );
      } else {
        final legacyPath = widget.initial?['imagePath'] as String? ?? '';
        if (legacyPath.isNotEmpty) _imagePaths.add(legacyPath);
      }
      _originalImagePaths.addAll(_imagePaths);
    }
    if (widget.spec.collection == 'suppliers' ||
        widget.spec.collection == 'customers') {
      _attachmentPath = widget.initial?['attachmentPath'] as String? ?? '';
      _originalAttachmentPath = _attachmentPath;
      _attachmentName = widget.initial?['attachmentName'] as String? ?? '';
    }
    for (final field in widget.spec.fields) {
      final initial = widget.initial?[field.key];
      if (field.kind == RecordFieldKind.choice) {
        _choices[field.key] = initial as String? ?? field.choices.first;
      } else {
        final defaultValue = switch (field.kind) {
          RecordFieldKind.number || RecordFieldKind.money => '0',
          _ => '',
        };
        _controllers[field.key] = TextEditingController(
          text: initial?.toString() ?? defaultValue,
        );
      }
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      '${widget.existingId == null ? 'Add' : 'Edit'} ${widget.spec.singular}',
    ),
    content: SizedBox(
      width: 520,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final field in widget.spec.fields) ...[
                _field(field),
                const SizedBox(height: 14),
              ],
              if (widget.spec.collection == 'products') ...[
                _productImageField(),
                const SizedBox(height: 14),
              ],
              if (widget.spec.collection == 'suppliers' ||
                  widget.spec.collection == 'customers') ...[
                _attachmentField(),
                const SizedBox(height: 14),
              ],
              if (widget.spec.collection == 'products' &&
                  widget.existingId != null)
                const Text('SKU is fixed after a product is created.'),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );

  Widget _field(RecordField field) {
    if (field.kind == RecordFieldKind.choice) {
      return DropdownButtonFormField<String>(
        initialValue: _choices[field.key],
        decoration: InputDecoration(labelText: field.label),
        items: field.choices
            .map(
              (choice) => DropdownMenuItem(value: choice, child: Text(choice)),
            )
            .toList(),
        onChanged: (value) {
          if (value != null) _choices[field.key] = value;
        },
      );
    }
    final isLong = field.kind == RecordFieldKind.multiline;
    final isNumber =
        field.kind == RecordFieldKind.money ||
        field.kind == RecordFieldKind.number;
    final isSkuLocked =
        widget.spec.collection == 'products' &&
        field.key == 'sku' &&
        widget.existingId != null;
    return TextFormField(
      controller: _controllers[field.key],
      readOnly: isSkuLocked,
      minLines: isLong ? 2 : 1,
      maxLines: isLong ? 4 : 1,
      keyboardType: isNumber
          ? const TextInputType.numberWithOptions(decimal: false)
          : field.kind == RecordFieldKind.email
          ? TextInputType.emailAddress
          : field.kind == RecordFieldKind.phone
          ? TextInputType.phone
          : TextInputType.text,
      decoration: InputDecoration(labelText: field.label, hintText: field.hint),
      validator: (value) {
        final text = value?.trim() ?? '';
        if (field.required && text.isEmpty) {
          return '${field.label} is required.';
        }
        if (text.isEmpty) {
          return null;
        }
        if (field.kind == RecordFieldKind.email &&
            !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)) {
          return 'Enter a valid email address.';
        }
        if (field.kind == RecordFieldKind.money ||
            field.kind == RecordFieldKind.number) {
          final number = int.tryParse(text);
          if (number == null || number < 0) {
            return 'Enter a non-negative whole number.';
          }
        }
        if (field.key == 'sku' &&
            !RegExp(r'^[A-Za-z0-9._-]{1,64}$').hasMatch(text)) {
          return 'Use 1–64 letters, numbers, dots, dashes, or underscores.';
        }
        return null;
      },
    );
  }

  Widget _productImageField() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Product images', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final imagePath in _imagePaths)
            _imageTile(
              _SecureStorageImage(
                path: imagePath,
                width: 92,
                height: 92,
                fallback: const Icon(Icons.broken_image_outlined, size: 32),
              ),
              () => setState(() => _imagePaths.remove(imagePath)),
            ),
          for (final image in _pendingImages)
            _imageTile(
              Image.memory(
                image.bytes,
                width: 92,
                height: 92,
                fit: BoxFit.cover,
              ),
              () => setState(() => _pendingImages.remove(image)),
            ),
          if (_imagePaths.length + _pendingImages.length < 5)
            SizedBox(
              width: 100,
              height: 100,
              child: OutlinedButton.icon(
                onPressed: _pickProductImages,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Add images'),
              ),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        'Up to 5 JPEG, PNG, or WebP images; maximum 8 MB each.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );

  Widget _imageTile(Widget image, VoidCallback onRemove) => SizedBox(
    width: 100,
    height: 100,
    child: Stack(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(width: 92, height: 92, child: image),
        ),
        Positioned(
          top: 0,
          right: 0,
          child: IconButton.filledTonal(
            tooltip: 'Remove image',
            onPressed: onRemove,
            icon: const Icon(Icons.close, size: 16),
            visualDensity: VisualDensity.compact,
          ),
        ),
      ],
    ),
  );

  Widget _attachmentField() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Attachment', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      Row(
        children: [
          Icon(
            _pendingDocument?.contentType == 'application/pdf' ||
                    _attachmentName.toLowerCase().endsWith('.pdf')
                ? Icons.picture_as_pdf_outlined
                : Icons.attach_file_outlined,
            size: 32,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _pendingDocument?.fileName ??
                  (_attachmentName.isEmpty
                      ? 'No document attached'
                      : _attachmentName),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          OutlinedButton.icon(
            onPressed: _pickAttachment,
            icon: const Icon(Icons.upload_file_outlined),
            label: Text(
              _attachmentPath.isEmpty && _pendingDocument == null
                  ? 'Choose file'
                  : 'Replace',
            ),
          ),
          if (_attachmentPath.isNotEmpty || _pendingDocument != null)
            IconButton(
              tooltip: 'Remove attachment',
              onPressed: () => setState(() {
                _attachmentPath = '';
                _attachmentName = '';
                _pendingDocument = null;
              }),
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        'PDF, JPEG, PNG, or WebP; maximum 15 MB.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );

  Future<void> _pickAttachment() async {
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: 'Choose supplier or customer document',
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      );
      if (file == null) return;
      final extension = file.extension?.toLowerCase() ?? '';
      final contentType = switch (extension) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        'webp' => 'image/webp',
        'jpg' || 'jpeg' => 'image/jpeg',
        _ => '',
      };
      if (contentType.isEmpty) {
        throw const FormatException('Choose a supported document type.');
      }
      final length = await file.length();
      if (length == null || length >= 15 * 1024 * 1024) {
        throw const FormatException('The document must be smaller than 15 MB.');
      }
      final bytes = await file.readAsBytes();
      if (file.name.length > 180) {
        throw const FormatException(
          'The file name must be 180 characters or fewer.',
        );
      }
      if (!mounted) return;
      setState(() {
        _pendingDocument = _StoredDocumentDraft(
          bytes: bytes,
          fileName: file.name,
          extension: extension,
          contentType: contentType,
        );
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not choose attachment: $error')),
        );
      }
    }
  }

  Future<void> _pickProductImages() async {
    try {
      final availableSlots = 5 - _imagePaths.length - _pendingImages.length;
      if (availableSlots <= 0) return;
      final files = await ImagePicker().pickMultiImage(
        limit: availableSlots,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (files.isEmpty) return;
      final drafts = <_ProductImageDraft>[];
      for (final file in files.take(availableSlots)) {
        final extension = file.name.split('.').last.toLowerCase();
        final contentType = switch ((file.mimeType ?? '').toLowerCase()) {
          'image/jpeg' => 'image/jpeg',
          'image/png' => 'image/png',
          'image/webp' => 'image/webp',
          _ => switch (extension) {
            'jpg' || 'jpeg' => 'image/jpeg',
            'png' => 'image/png',
            'webp' => 'image/webp',
            _ => '',
          },
        };
        if (contentType.isEmpty) {
          throw const FormatException('Choose JPEG, PNG, or WebP images.');
        }
        final bytes = await file.readAsBytes();
        if (bytes.length >= 8 * 1024 * 1024) {
          throw const FormatException('Each image must be smaller than 8 MB.');
        }
        drafts.add(
          _ProductImageDraft(
            bytes: bytes,
            extension: contentType == 'image/jpeg' ? 'jpg' : extension,
            contentType: contentType,
          ),
        );
      }
      if (!mounted) return;
      setState(() => _pendingImages.addAll(drafts));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not choose image: $error')),
        );
      }
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final values = <String, dynamic>{};
    for (final field in widget.spec.fields) {
      if (field.kind == RecordFieldKind.choice) {
        values[field.key] = _choices[field.key];
      } else if (field.kind == RecordFieldKind.number ||
          field.kind == RecordFieldKind.money) {
        values[field.key] =
            int.tryParse(_controllers[field.key]!.text.trim()) ?? 0;
      } else {
        var value = _controllers[field.key]!.text.trim();
        if (field.key == 'sku') value = value.toUpperCase();
        values[field.key] = value;
      }
    }
    if (widget.spec.collection == 'products') {
      values['imagePaths'] = List<String>.unmodifiable(_imagePaths);
      values['imagePath'] = _imagePaths.firstOrNull ?? '';
    }
    if (widget.spec.collection == 'suppliers' ||
        widget.spec.collection == 'customers') {
      values['attachmentPath'] = _attachmentPath;
      values['attachmentName'] = _attachmentName;
    }
    Navigator.pop(
      context,
      _MasterDataFormResult(
        values: values,
        imagePaths: List<String>.unmodifiable(_imagePaths),
        originalImagePaths: List<String>.unmodifiable(_originalImagePaths),
        pendingImages: List<_ProductImageDraft>.unmodifiable(_pendingImages),
        attachmentPath: _originalAttachmentPath,
        attachmentName: _attachmentName,
        pendingDocument: _pendingDocument,
      ),
    );
  }
}

class _StoredDocumentDraft {
  const _StoredDocumentDraft({
    required this.bytes,
    required this.fileName,
    required this.extension,
    required this.contentType,
  });

  final Uint8List bytes;
  final String fileName;
  final String extension;
  final String contentType;
}

class _ProductImageDraft {
  const _ProductImageDraft({
    required this.bytes,
    required this.extension,
    required this.contentType,
  });

  final Uint8List bytes;
  final String extension;
  final String contentType;
}

class _MasterDataFormResult {
  const _MasterDataFormResult({
    required this.values,
    required this.imagePaths,
    required this.originalImagePaths,
    required this.pendingImages,
    required this.attachmentPath,
    required this.attachmentName,
    required this.pendingDocument,
  });

  final Map<String, dynamic> values;
  final List<String> imagePaths;
  final List<String> originalImagePaths;
  final List<_ProductImageDraft> pendingImages;
  final String attachmentPath;
  final String attachmentName;
  final _StoredDocumentDraft? pendingDocument;
}

class _SecureStorageImage extends StatefulWidget {
  const _SecureStorageImage({
    required this.path,
    required this.width,
    required this.height,
    required this.fallback,
  });

  final String path;
  final double width;
  final double height;
  final Widget fallback;

  @override
  State<_SecureStorageImage> createState() => _SecureStorageImageState();
}

class _SecureStorageImageState extends State<_SecureStorageImage> {
  late Future<Uint8List?> _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _SecureStorageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) _load();
  }

  void _load() => _image = FirebaseStorage.instance
      .ref(widget.path)
      .getData(8 * 1024 * 1024);

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    height: widget.height,
    child: FutureBuilder<Uint8List?>(
      future: _image,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return widget.fallback;
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(bytes, fit: BoxFit.cover),
        );
      },
    ),
  );
}

bool _canWrite(AppRole role, String collection) => switch (collection) {
  'products' ||
  'categories' ||
  'suppliers' => role == AppRole.administrator || role == AppRole.manager,
  'customers' =>
    role == AppRole.administrator ||
        role == AppRole.manager ||
        role == AppRole.sales,
  _ => false,
};

IconData _icon(String collection) => switch (collection) {
  'products' => Icons.inventory_2_outlined,
  'categories' => Icons.category_outlined,
  'suppliers' => Icons.local_shipping_outlined,
  'customers' => Icons.people_outline,
  _ => Icons.folder_outlined,
};
