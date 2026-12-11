import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_erp/features/authentication/domain/app_role.dart';

void main() {
  test('only known custom claims map to an access role', () {
    expect(AppRole.fromKey('administrator'), AppRole.administrator);
    expect(AppRole.fromKey('warehouse'), AppRole.warehouse);
    expect(AppRole.fromKey('unknown'), isNull);
    expect(AppRole.fromKey(null), isNull);
  });
}
