enum RecordFieldKind { text, multiline, number, money, email, phone, choice }

class RecordField {
  const RecordField(
    this.key,
    this.label,
    this.kind, {
    this.required = false,
    this.choices = const [],
    this.hint,
  });
  final String key;
  final String label;
  final RecordFieldKind kind;
  final bool required;
  final List<String> choices;
  final String? hint;
}

class RecordSpec {
  const RecordSpec({
    required this.collection,
    required this.title,
    required this.singular,
    required this.fields,
    required this.canCreate,
    required this.canEdit,
    this.subtitleField = 'description',
  });
  final String collection;
  final String title;
  final String singular;
  final List<RecordField> fields;
  final bool canCreate;
  final bool canEdit;
  final String subtitleField;

  String get nameField => fields.first.key;
}

const productSpec = RecordSpec(
  collection: 'products',
  title: 'Products',
  singular: 'Product',
  canCreate: true,
  canEdit: true,
  fields: [
    RecordField('name', 'Product name', RecordFieldKind.text, required: true),
    RecordField(
      'sku',
      'SKU',
      RecordFieldKind.text,
      required: true,
      hint: 'Letters, numbers, dot, dash, underscore',
    ),
    RecordField('description', 'Description', RecordFieldKind.multiline),
    RecordField('category', 'Category', RecordFieldKind.text),
    RecordField('brand', 'Brand', RecordFieldKind.text),
    RecordField('model', 'Model', RecordFieldKind.text),
    RecordField('barcode', 'Barcode', RecordFieldKind.text),
    RecordField('supplier', 'Preferred supplier', RecordFieldKind.text),
    RecordField('supplierCode', 'Supplier product code', RecordFieldKind.text),
    RecordField('originCountry', 'Country of origin', RecordFieldKind.text),
    RecordField(
      'purchaseCostMinor',
      'Purchase cost (minor units)',
      RecordFieldKind.money,
    ),
    RecordField(
      'purchaseCurrency',
      'Purchase currency',
      RecordFieldKind.choice,
      choices: ['USD', 'CNY', 'EUR', 'LBP'],
    ),
    RecordField(
      'sellingPriceMinor',
      'Selling price (minor units)',
      RecordFieldKind.money,
    ),
    RecordField(
      'sellingCurrency',
      'Selling currency',
      RecordFieldKind.choice,
      choices: ['USD', 'CNY', 'EUR', 'LBP'],
    ),
    RecordField('minimumStock', 'Minimum stock', RecordFieldKind.number),
    RecordField('maximumStock', 'Maximum stock', RecordFieldKind.number),
    RecordField('unit', 'Unit of measure', RecordFieldKind.text),
    RecordField('location', 'Warehouse location', RecordFieldKind.text),
    RecordField('notes', 'Notes', RecordFieldKind.multiline),
  ],
);

const categorySpec = RecordSpec(
  collection: 'categories',
  title: 'Categories',
  singular: 'Category',
  canCreate: true,
  canEdit: true,
  fields: [
    RecordField('name', 'Category name', RecordFieldKind.text, required: true),
    RecordField('description', 'Description', RecordFieldKind.multiline),
    RecordField('parentCategory', 'Parent category', RecordFieldKind.text),
  ],
);

const supplierSpec = RecordSpec(
  collection: 'suppliers',
  title: 'Suppliers',
  singular: 'Supplier',
  canCreate: true,
  canEdit: true,
  fields: [
    RecordField('name', 'Company name', RecordFieldKind.text, required: true),
    RecordField('contactPerson', 'Contact person', RecordFieldKind.text),
    RecordField('phone', 'Phone number', RecordFieldKind.phone),
    RecordField('whatsapp', 'WhatsApp number', RecordFieldKind.phone),
    RecordField('email', 'Email', RecordFieldKind.email),
    RecordField('country', 'Country', RecordFieldKind.text),
    RecordField('city', 'City', RecordFieldKind.text),
    RecordField('address', 'Full address', RecordFieldKind.multiline),
    RecordField('website', 'Website', RecordFieldKind.text),
    RecordField('paymentTerms', 'Payment terms', RecordFieldKind.text),
    RecordField(
      'currency',
      'Preferred currency',
      RecordFieldKind.choice,
      choices: ['USD', 'CNY', 'EUR', 'LBP'],
    ),
    RecordField('bankDetails', 'Bank details', RecordFieldKind.multiline),
    RecordField('notes', 'Notes', RecordFieldKind.multiline),
  ],
);

const customerSpec = RecordSpec(
  collection: 'customers',
  title: 'Customers',
  singular: 'Customer',
  canCreate: true,
  canEdit: true,
  fields: [
    RecordField(
      'name',
      'Name or company',
      RecordFieldKind.text,
      required: true,
    ),
    RecordField(
      'customerType',
      'Customer type',
      RecordFieldKind.choice,
      choices: ['Retail', 'Wholesale', 'Business'],
    ),
    RecordField('phone', 'Phone number', RecordFieldKind.phone),
    RecordField('whatsapp', 'WhatsApp number', RecordFieldKind.phone),
    RecordField('email', 'Email', RecordFieldKind.email),
    RecordField('address', 'Address', RecordFieldKind.multiline),
    RecordField('city', 'City', RecordFieldKind.text),
    RecordField('country', 'Country', RecordFieldKind.text),
    RecordField('taxNumber', 'Tax registration number', RecordFieldKind.text),
    RecordField(
      'creditLimitMinor',
      'Credit limit (minor units)',
      RecordFieldKind.money,
    ),
    RecordField(
      'currency',
      'Account currency',
      RecordFieldKind.choice,
      choices: ['USD', 'CNY', 'EUR', 'LBP'],
    ),
    RecordField('paymentTerms', 'Payment terms', RecordFieldKind.text),
    RecordField('notes', 'Notes', RecordFieldKind.multiline),
  ],
);
