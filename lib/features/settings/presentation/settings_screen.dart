import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/money_amount.dart';
import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../data/settings_repository.dart';

String _taxRateText(Object? value) =>
    value is num ? (value.toDouble() / 100).toStringAsFixed(2) : '0.00';

int? _parseTaxRateBps(String? value) {
  final match = RegExp(r'^(\d{1,4})(?:\.(\d{1,2}))?$')
      .firstMatch(value?.trim() ?? '');
  if (match == null) return null;
  final whole = int.parse(match.group(1)!);
  final fraction = int.parse((match.group(2) ?? '').padRight(2, '0'));
  final basisPoints = whole * 100 + fraction;
  return basisPoints <= 100_000 ? basisPoints : null;
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(body: Center(child: Text('$error'))),
      data: (access) {
        if (access != AppRole.administrator) {
          return const Scaffold(
            body: Center(
              child: Text('Only administrators can change system settings.'),
            ),
          );
        }
        final settings = ref.watch(businessSettingsProvider);
        return AppShell(
          title: 'System settings',
          role: access!,
          selectedRoute: '/settings',
          child: settings.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) =>
                Center(child: Text('Could not load settings: $error')),
            data: (snapshot) => _SettingsForm(
              key: ValueKey(
                snapshot.data()?['updatedAt']?.toString() ?? 'new-settings',
              ),
              initial: snapshot.data() ?? const {},
            ),
          ),
        );
      },
    );
  }
}

class _SettingsForm extends ConsumerStatefulWidget {
  const _SettingsForm({super.key, required this.initial});
  final Map<String, dynamic> initial;
  @override
  ConsumerState<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<_SettingsForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.initial['businessName'] as String? ?? '',
  );
  late final _address = TextEditingController(
    text: widget.initial['address'] as String? ?? '',
  );
  late final _phone = TextEditingController(
    text: widget.initial['phone'] as String? ?? '',
  );
  late final _email = TextEditingController(
    text: widget.initial['email'] as String? ?? '',
  );
  late final _tax = TextEditingController(
    text: widget.initial['taxRegistrationNumber'] as String? ?? '',
  );
  late final _invoicePrefix = TextEditingController(
    text: widget.initial['invoiceNumberPrefix'] as String? ?? 'INV',
  );
  late final _purchaseOrderPrefix = TextEditingController(
    text: widget.initial['purchaseOrderNumberPrefix'] as String? ?? 'PO',
  );
  late final _taxRate = TextEditingController(
    text: _taxRateText(widget.initial['defaultTaxRateBps']),
  );
  late final _terms = TextEditingController(
    text: widget.initial['defaultPaymentTerms'] as String? ?? '',
  );
  late final _threshold = TextEditingController(
    text: '${widget.initial['lowStockThreshold'] ?? 0}',
  );
  final Map<String, TextEditingController> _exchangeRates = {};
  String _logoPath = '';
  String _originalLogoPath = '';
  _BusinessLogoDraft? _pendingLogo;
  String _currency = 'USD';
  String _language = 'en';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _logoPath = widget.initial['logoPath'] as String? ?? '';
    _originalLogoPath = _logoPath;
    final initialCurrency = widget.initial['defaultCurrency'];
    if (initialCurrency is String &&
        ['USD', 'CNY', 'EUR', 'LBP'].contains(initialCurrency)) {
      _currency = initialCurrency;
    }
    if (widget.initial['language'] == 'ar') _language = 'ar';
    final configuredRates = widget.initial['exchangeRatesMicros'];
    for (final code in ['USD', 'CNY', 'EUR', 'LBP']) {
      final rate = configuredRates is Map ? configuredRates[code] : null;
      _exchangeRates[code] = TextEditingController(
        text: code == 'USD'
            ? '1.000000'
            : rate is num
            ? microsText(rate)
            : '',
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _phone.dispose();
    _email.dispose();
    _tax.dispose();
    _invoicePrefix.dispose();
    _purchaseOrderPrefix.dispose();
    _taxRate.dispose();
    _terms.dispose();
    _threshold.dispose();
    for (final controller in _exchangeRates.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final rates = <String, int>{'USD': 1_000_000};
    for (final code in ['CNY', 'EUR', 'LBP']) {
      final value = _exchangeRates[code]!.text.trim();
      if (value.isNotEmpty) rates[code] = parseMicros(value)!;
    }
    String? uploadedLogoPath;
    var targetLogoPath = _logoPath;
    var cleanupWarning = false;
    setState(() => _saving = true);
    try {
      if (_pendingLogo != null) {
        uploadedLogoPath =
            'business_assets/${DateTime.now().microsecondsSinceEpoch}.${_pendingLogo!.extension}';
        targetLogoPath = uploadedLogoPath;
        await FirebaseStorage.instance
            .ref(uploadedLogoPath)
            .putData(
              _pendingLogo!.bytes,
              SettableMetadata(contentType: _pendingLogo!.contentType),
            );
      }
      await ref.read(settingsRepositoryProvider).save({
        'businessName': _name.text.trim(),
        'address': _address.text.trim(),
        'phone': _phone.text.trim(),
        'email': _email.text.trim(),
        'taxRegistrationNumber': _tax.text.trim(),
        'invoiceNumberPrefix': _invoicePrefix.text.trim().toUpperCase(),
        'purchaseOrderNumberPrefix': _purchaseOrderPrefix.text
            .trim()
            .toUpperCase(),
        'defaultTaxRateBps': _parseTaxRateBps(_taxRate.text)!,
        'logoPath': targetLogoPath,
        'defaultPaymentTerms': _terms.text.trim(),
        'defaultCurrency': _currency,
        'language': _language,
        'lowStockThreshold': int.parse(_threshold.text),
        'exchangeRatesMicros': rates,
      });
      if (_originalLogoPath.isNotEmpty && _originalLogoPath != targetLogoPath) {
        try {
          await FirebaseStorage.instance.ref(_originalLogoPath).delete();
        } catch (_) {
          cleanupWarning = true;
        }
      }
      if (mounted) {
        setState(() {
          _logoPath = targetLogoPath;
          _originalLogoPath = targetLogoPath;
          _pendingLogo = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              cleanupWarning
                  ? 'Settings saved; the previous logo could not be removed.'
                  : 'Settings saved.',
            ),
          ),
        );
      }
    } catch (error) {
      if (uploadedLogoPath != null) {
        try {
          await FirebaseStorage.instance.ref(uploadedLogoPath).delete();
        } catch (_) {
          // The settings save error is the relevant message if cleanup fails.
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save settings: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _validatePrefix(String? value) {
    final prefix = value?.trim() ?? '';
    return RegExp(r'^[A-Za-z0-9_-]{1,12}$').hasMatch(prefix)
        ? null
        : 'Use 1–12 letters, numbers, dashes, or underscores.';
  }

  String? _validateTaxRate(String? value) => _parseTaxRateBps(value) == null
      ? 'Enter a rate from 0 to 1000 with up to 2 decimals.'
      : null;

  Widget _logoField() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Business logo', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Row(
        children: [
          if (_pendingLogo != null)
            Image.memory(
              _pendingLogo!.bytes,
              width: 100,
              height: 64,
              fit: BoxFit.contain,
            )
          else if (_logoPath.isNotEmpty)
            _BusinessLogoPreview(path: _logoPath)
          else
            const SizedBox(
              width: 100,
              height: 64,
              child: Icon(Icons.business_outlined, size: 36),
            ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: _pickLogo,
            icon: const Icon(Icons.upload_outlined),
            label: Text(
              _logoPath.isEmpty && _pendingLogo == null
                  ? 'Choose logo'
                  : 'Replace logo',
            ),
          ),
          if (_logoPath.isNotEmpty || _pendingLogo != null)
            TextButton.icon(
              onPressed: () => setState(() {
                _logoPath = '';
                _pendingLogo = null;
              }),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Remove'),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        'PNG or JPEG; maximum 8 MB. The logo appears on generated PDFs.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );

  Future<void> _pickLogo() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 90,
      );
      if (file == null) return;
      final extension = file.name.split('.').last.toLowerCase();
      final contentType = switch ((file.mimeType ?? '').toLowerCase()) {
        'image/jpeg' => 'image/jpeg',
        'image/png' => 'image/png',
        _ => switch (extension) {
          'jpg' || 'jpeg' => 'image/jpeg',
          'png' => 'image/png',
          _ => '',
        },
      };
      if (contentType.isEmpty) {
        throw const FormatException('Choose a PNG or JPEG image.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.length >= 8 * 1024 * 1024) {
        throw const FormatException('The logo must be smaller than 8 MB.');
      }
      if (!mounted) return;
      setState(() {
        _pendingLogo = _BusinessLogoDraft(
          bytes: bytes,
          extension: contentType == 'image/jpeg' ? 'jpg' : 'png',
          contentType: contentType,
        );
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not choose logo: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text(
        'Business profile',
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      const SizedBox(height: 4),
      const Text(
        'These values are stored in Firestore and can be used on business documents.',
      ),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _logoField(),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Business name'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Business name is required.'
                      : null,
                ),
                TextFormField(
                  controller: _address,
                  decoration: const InputDecoration(labelText: 'Address'),
                  maxLines: 2,
                ),
                Wrap(
                  spacing: 12,
                  children: [
                    SizedBox(
                      width: 280,
                      child: TextFormField(
                        controller: _phone,
                        decoration: const InputDecoration(labelText: 'Phone'),
                      ),
                    ),
                    SizedBox(
                      width: 280,
                      child: TextFormField(
                        controller: _email,
                        decoration: const InputDecoration(labelText: 'Email'),
                        keyboardType: TextInputType.emailAddress,
                        validator: (value) =>
                            value != null &&
                                value.isNotEmpty &&
                                !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                                    .hasMatch(value)
                            ? 'Enter a valid email address.'
                            : null,
                      ),
                    ),
                    SizedBox(
                      width: 280,
                      child: TextFormField(
                        controller: _tax,
                        decoration: const InputDecoration(
                          labelText: 'Tax registration number',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 280,
                      child: DropdownButtonFormField<String>(
                        initialValue: _currency,
                        decoration: const InputDecoration(
                          labelText: 'Default currency',
                        ),
                        items: ['USD', 'CNY', 'EUR', 'LBP']
                            .map(
                              (value) => DropdownMenuItem(
                                value: value,
                                child: Text(value),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) setState(() => _currency = value);
                        },
                      ),
                    ),
                    SizedBox(
                      width: 280,
                      child: DropdownButtonFormField<String>(
                        initialValue: _language,
                        decoration: const InputDecoration(
                          labelText: 'Language',
                        ),
                        items: const [
                          DropdownMenuItem(value: 'en', child: Text('English')),
                          DropdownMenuItem(value: 'ar', child: Text('العربية')),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _language = value);
                        },
                      ),
                    ),
                    SizedBox(
                      width: 280,
                      child: TextFormField(
                        controller: _threshold,
                        decoration: const InputDecoration(
                          labelText: 'Low-stock threshold',
                        ),
                        keyboardType: TextInputType.number,
                        validator: (value) {
                          final number = int.tryParse(value ?? '');
                          return number == null || number < 0
                              ? 'Enter zero or a positive whole number.'
                              : null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Document numbering',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Text(
                  'Prefixes apply to new documents. Existing numbers stay unchanged.',
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  children: [
                    SizedBox(
                      width: 220,
                      child: TextFormField(
                        controller: _invoicePrefix,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Invoice prefix',
                        ),
                        validator: _validatePrefix,
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: TextFormField(
                        controller: _purchaseOrderPrefix,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Purchase order prefix',
                        ),
                        validator: _validatePrefix,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: 220,
                  child: TextFormField(
                    controller: _taxRate,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Default tax rate (%)',
                    ),
                    validator: _validateTaxRate,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Reference exchange rates to USD',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Text(
                  'Enter how many USD one unit of each currency equals. Blank currencies keep the transaction form’s manual rate.',
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  children: [
                    for (final code in ['CNY', 'EUR', 'LBP'])
                      SizedBox(
                        width: 200,
                        child: TextFormField(
                          controller: _exchangeRates[code],
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: '1 $code = USD',
                          ),
                          validator: (value) {
                            if ((value ?? '').trim().isEmpty) return null;
                            return parseMicros(value) == null
                                ? 'Enter a positive rate with up to 6 decimals.'
                                : null;
                          },
                        ),
                      ),
                  ],
                ),
                TextFormField(
                  controller: _terms,
                  decoration: const InputDecoration(
                    labelText: 'Default payment terms',
                  ),
                ),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Saving…' : 'Save settings'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

class _BusinessLogoDraft {
  const _BusinessLogoDraft({
    required this.bytes,
    required this.extension,
    required this.contentType,
  });

  final Uint8List bytes;
  final String extension;
  final String contentType;
}

class _BusinessLogoPreview extends StatefulWidget {
  const _BusinessLogoPreview({required this.path});
  final String path;

  @override
  State<_BusinessLogoPreview> createState() => _BusinessLogoPreviewState();
}

class _BusinessLogoPreviewState extends State<_BusinessLogoPreview> {
  late Future<Uint8List?> _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() => _bytes = FirebaseStorage.instance
      .ref(widget.path)
      .getData(8 * 1024 * 1024);

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 100,
    height: 64,
    child: FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snapshot) => snapshot.data == null
          ? const Icon(Icons.broken_image_outlined, size: 32)
          : Image.memory(snapshot.data!, fit: BoxFit.contain),
    ),
  );
}
