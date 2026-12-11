import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_erp/core/utils/money_amount.dart';

void main() {
  test('money input converts decimal amounts to integer minor units', () {
    expect(parseMinorUnits('123.45'), 12345);
    expect(parseMinorUnits('7'), 700);
    expect(parseMinorUnits('0.05'), 5);
    expect(parseMinorUnits('0001.3'), 130);
  });

  test('money input rejects precision and values outside backend limits', () {
    expect(parseMinorUnits('1.234'), isNull);
    expect(parseMinorUnits('-1.00'), isNull);
    expect(parseMinorUnits(''), isNull);
    expect(parseMinorUnits('10000000.01'), isNull);
  });

  test('stored minor units format as exact two decimal places', () {
    expect(minorUnitsText(12345), '123.45');
    expect(minorUnitsText(5), '0.05');
    expect(minorUnitsText(null), '0.00');
  });

  test('exchange rates use six decimal precision for conversion to USD', () {
    expect(parseMicros('0.14'), 140000);
    expect(parseMicros('1'), 1000000);
    expect(parseMicros('0.000001'), 1);
    expect(parseMicros('0'), isNull);
    expect(parseMicros('-0.14'), isNull);
    expect(parseMicros('0.1234567'), isNull);
    expect(microsText(140000), '0.14');
  });
}
