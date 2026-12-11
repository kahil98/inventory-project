import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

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

final productImageDataProvider = StreamProvider.family<String?, String>((
  ref,
  id,
) {
  return FirebaseFirestore.instance
      .collection('product_images')
      .doc(id)
      .snapshots()
      .map((snapshot) {
        final value = snapshot.data()?['imageData'];
        return value is String && value.isNotEmpty ? value : null;
      });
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
    return Card(
      child: ListTile(
        leading: _recordLeading(doc.id, data),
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
            if (widget.collection == 'products' &&
                (data['barcode'] as String? ?? '').trim().isNotEmpty)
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

  Widget _recordLeading(String id, Map<String, dynamic> data) {
    final fallback = CircleAvatar(child: Icon(_icon(widget.collection)));
    if (widget.collection != 'products' || data['hasProductImage'] != true) {
      return fallback;
    }
    return ref
        .watch(productImageDataProvider(id))
        .when(
          loading: () => fallback,
          error: (_, _) => fallback,
          data: (encoded) {
            if (encoded == null) return fallback;
            try {
              return CircleAvatar(
                backgroundImage: MemoryImage(base64Decode(encoded)),
              );
            } catch (_) {
              return fallback;
            }
          },
        );
  }

  Future<void> _shareBarcodeLabel(
    Map<String, dynamic> data,
    String productId,
  ) async {
    try {
      await ExportService.shareBarcodeLabel(
        productName: data['name'] as String? ?? productId,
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
      'products' => ['category', 'brand', 'model', 'barcode'],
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
    final recordId =
        existing?.id ??
        (_spec.collection == 'products'
            ? FirebaseFirestore.instance.collection('products').doc().id
            : null);
    try {
      if (_spec.collection == 'suppliers' || _spec.collection == 'customers') {
        values['attachmentPath'] = '';
        values['attachmentName'] = '';
      }
      await repository.save(
        _spec,
        values,
        id: recordId,
        productImageChanged:
            _spec.collection == 'products' && result.productImageChanged,
        productImageData: _spec.collection == 'products'
            ? result.productImageData
            : null,
      );
      if (mounted) {
        _toast('${_spec.singular} saved.');
      }
    } catch (error) {
      if (mounted) {
        _toast(
          'Could not save ${_spec.singular.toLowerCase()}: $error',
          error: true,
        );
      }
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

class _RecordForm extends ConsumerStatefulWidget {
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
  ConsumerState<_RecordForm> createState() => _RecordFormState();
}

class _RecordFormState extends ConsumerState<_RecordForm> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, String> _choices = {};
  final Set<String> _createdCategoryNames = {};
  Uint8List? _selectedProductImageBytes;
  String? _selectedProductImageData;
  bool _removeProductImage = false;
  bool _imageBusy = false;

  @override
  void initState() {
    super.initState();
    for (final field in widget.spec.fields) {
      final initial = widget.initial?[field.key];
      if (field.kind == RecordFieldKind.choice ||
          field.kind == RecordFieldKind.category) {
        _choices[field.key] =
            initial as String? ??
            (field.kind == RecordFieldKind.category ? '' : field.choices.first);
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
              if (widget.spec.collection == 'products') ...[
                _productImageField(),
                const SizedBox(height: 14),
              ],
              for (final field in widget.spec.fields) ...[
                _field(field),
                const SizedBox(height: 14),
              ],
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
    if (field.kind == RecordFieldKind.category) {
      return _categoryField(field);
    }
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
    return TextFormField(
      controller: _controllers[field.key],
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
        return null;
      },
    );
  }

  Widget _categoryField(RecordField field) {
    final categories = ref.watch(masterRecordsProvider('categories'));
    return categories.when(
      loading: () => InputDecorator(
        decoration: InputDecoration(labelText: field.label),
        child: const LinearProgressIndicator(),
      ),
      error: (error, _) => InputDecorator(
        decoration: InputDecoration(
          labelText: field.label,
          errorText: 'Could not load categories.',
        ),
        child: const SizedBox.shrink(),
      ),
      data: (documents) {
        final names = <String>{
          ...documents
              .where((document) => document.data()['active'] != false)
              .map((document) => document.data()['name'])
              .whereType<String>()
              .map((name) => name.trim())
              .where((name) => name.isNotEmpty),
          ..._createdCategoryNames,
        }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        final selected = _choices[field.key] ?? '';
        if (selected.isNotEmpty && !names.contains(selected)) {
          names.add(selected);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: selected,
              decoration: InputDecoration(labelText: field.label),
              items: [
                const DropdownMenuItem(value: '', child: Text('No category')),
                ...names.map(
                  (name) => DropdownMenuItem(value: name, child: Text(name)),
                ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _choices[field.key] = value);
              },
            ),
            if (_canCreateCategory)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _createCategory(field, names),
                  icon: const Icon(Icons.add),
                  label: const Text('Create category'),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _productImageField() {
    final storedImage = widget.existingId == null
        ? null
        : ref.watch(productImageDataProvider(widget.existingId!));
    if (storedImage == null) return _productImageEditor(null);
    return storedImage.when(
      loading: () => _productImageEditor(null, loading: true),
      error: (_, _) => _productImageEditor(null, error: true),
      data: _productImageEditor,
    );
  }

  Widget _productImageEditor(
    String? existingImageData, {
    bool loading = false,
    bool error = false,
  }) {
    Uint8List? preview = _selectedProductImageBytes;
    if (preview == null && !_removeProductImage && existingImageData != null) {
      try {
        preview = base64Decode(existingImageData);
      } catch (_) {
        error = true;
      }
    }
    final hasImage =
        preview != null || (!_removeProductImage && existingImageData != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 96,
                height: 96,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                alignment: Alignment.center,
                child: preview == null
                    ? const Icon(Icons.image_outlined, size: 32)
                    : Image.memory(
                        preview,
                        width: 96,
                        height: 96,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined, size: 32),
                      ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Product image',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  const Text('Optional · saved with this product'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _imageBusy ? null : _pickProductImage,
                        icon: _imageBusy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.photo_library_outlined),
                        label: Text(
                          preview == null ? 'Choose image' : 'Replace',
                        ),
                      ),
                      if (hasImage)
                        TextButton.icon(
                          onPressed: _imageBusy ? null : _clearProductImage,
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Remove'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (loading) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        if (error) ...[
          const SizedBox(height: 4),
          Text(
            'Could not load the saved image. You can choose a replacement.',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }

  Future<void> _pickProductImage() async {
    if (_imageBusy) return;
    setState(() => _imageBusy = true);
    try {
      final selected = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 85,
      );
      if (selected == null) return;
      final decoded = image.decodeImage(await selected.readAsBytes());
      if (decoded == null) {
        throw const FormatException('Choose a JPEG, PNG, or WebP image.');
      }
      Uint8List? prepared;
      for (final maxDimension in [640, 480, 360]) {
        final scale = math.min(
          1.0,
          maxDimension / math.max(decoded.width, decoded.height),
        );
        final resized = image.copyResize(
          decoded,
          width: (decoded.width * scale).round().clamp(1, maxDimension).toInt(),
          height: (decoded.height * scale)
              .round()
              .clamp(1, maxDimension)
              .toInt(),
          interpolation: image.Interpolation.average,
        );
        final quality = switch (maxDimension) {
          640 => 80,
          480 => 70,
          _ => 60,
        };
        final jpeg = image.encodeJpg(resized, quality: quality);
        if (jpeg.length <= 250 * 1024) {
          prepared = Uint8List.fromList(jpeg);
          break;
        }
      }
      if (prepared == null) {
        throw StateError('This image is too large. Choose a smaller image.');
      }
      if (!mounted) return;
      setState(() {
        _selectedProductImageBytes = prepared;
        _selectedProductImageData = base64Encode(prepared!);
        _removeProductImage = false;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add product image: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _imageBusy = false);
    }
  }

  void _clearProductImage() {
    setState(() {
      _selectedProductImageBytes = null;
      _selectedProductImageData = null;
      _removeProductImage = true;
    });
  }

  bool get _canCreateCategory =>
      widget.role == AppRole.administrator || widget.role == AppRole.manager;

  Future<void> _createCategory(RecordField field, List<String> names) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create category'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Category name'),
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) Navigator.pop(context, value.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    String? existing;
    for (final candidate in names) {
      if (candidate.toLowerCase() == name.toLowerCase()) {
        existing = candidate;
        break;
      }
    }
    final existingName = existing;
    if (existingName != null) {
      setState(() => _choices[field.key] = existingName);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('“$existingName” already exists; selected it.')),
      );
      return;
    }
    try {
      await ref.read(masterDataRepositoryProvider).save(categorySpec, {
        'name': name,
        'description': '',
        'parentCategory': '',
      });
      if (!mounted) return;
      setState(() {
        _createdCategoryNames.add(name);
        _choices[field.key] = name;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create category: $error')),
        );
      }
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final values = <String, dynamic>{};
    for (final field in widget.spec.fields) {
      if (field.kind == RecordFieldKind.choice ||
          field.kind == RecordFieldKind.category) {
        values[field.key] = _choices[field.key];
      } else if (field.kind == RecordFieldKind.number ||
          field.kind == RecordFieldKind.money) {
        values[field.key] =
            int.tryParse(_controllers[field.key]!.text.trim()) ?? 0;
      } else {
        values[field.key] = _controllers[field.key]!.text.trim();
      }
    }
    Navigator.pop(
      context,
      _MasterDataFormResult(
        values: values,
        productImageChanged:
            _selectedProductImageData != null || _removeProductImage,
        productImageData: _selectedProductImageData,
      ),
    );
  }
}

class _MasterDataFormResult {
  const _MasterDataFormResult({
    required this.values,
    this.productImageChanged = false,
    this.productImageData,
  });
  final Map<String, dynamic> values;
  final bool productImageChanged;
  final String? productImageData;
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
