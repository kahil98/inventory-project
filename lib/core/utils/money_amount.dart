import 'package:material_ui/material_ui.dart';

int? parseMinorUnits(String? input) {
  final match = RegExp(r'^\s*(\d+)(?:\.(\d{1,2}))?\s*$')
      .firstMatch(input ?? '');
  if (match == null) return null;
  final whole = BigInt.tryParse(match.group(1)!);
  if (whole == null) return null;
  final fraction = BigInt.parse((match.group(2) ?? '').padRight(2, '0'));
  final amount = whole * BigInt.from(100) + fraction;
  if (amount > BigInt.from(1_000_000_000)) return null;
  return amount.toInt();
}

String minorUnitsText(Object? value) {
  final minor = (value as num?)?.toInt() ?? 0;
  return '${minor ~/ 100}.${(minor % 100).abs().toString().padLeft(2, '0')}';
}

int? parseMicros(String? input) {
  final match = RegExp(r'^\s*(\d+)(?:\.(\d{1,6}))?\s*$')
      .firstMatch(input ?? '');
  if (match == null) return null;
  final whole = BigInt.tryParse(match.group(1)!);
  if (whole == null) return null;
  final fraction = BigInt.parse((match.group(2) ?? '').padRight(6, '0'));
  final amount = whole * BigInt.from(1_000_000) + fraction;
  if (amount < BigInt.one || amount > BigInt.from(1_000_000_000)) return null;
  return amount.toInt();
}

String microsText(Object? value) {
  final micros = (value as num?)?.toInt() ?? 0;
  final whole = micros ~/ 1_000_000;
  final fraction = (micros % 1_000_000).abs().toString().padLeft(6, '0');
  final trimmedFraction = fraction.replaceFirst(RegExp(r'0+$'), '');
  return trimmedFraction.isEmpty ? '$whole' : '$whole.$trimmedFraction';
}

class MoneyAmountField extends StatelessWidget {
  const MoneyAmountField({
    super.key,
    required this.controller,
    required this.label,
    this.minimumMinor = 0,
  });

  final TextEditingController controller;
  final String label;
  final int minimumMinor;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      final amount = parseMinorUnits(value);
      if (amount == null) return 'Use an amount with up to two decimals.';
      if (amount < minimumMinor) return 'Amount is below the minimum.';
      return null;
    },
  );
}
