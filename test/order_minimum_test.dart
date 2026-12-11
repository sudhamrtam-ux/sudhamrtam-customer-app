import 'package:flutter_test/flutter_test.dart';

import 'package:sudhamrtam_customer_app/models/customer_address.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';

/// No minimum order to a flat in one of Sudhamrtam's societies (owner
/// decision 2026-12-11); ₹200 to a typed society or a house, as the
/// server checks.
void main() {
  final now = DateTime(2026, 12, 11);
  CustomerAddress address({
    String? societyId,
    String? other,
    bool house = false,
  }) => CustomerAddress(
    id: 'a',
    customerId: 'c',
    areaId: 'praneeth_pranav_flora',
    label: 'Home',
    recipientName: 'Asha',
    phoneNumber: '9876543210',
    addressLine1: 'Bahadurpally Road',
    landmark: '',
    city: 'Hyderabad',
    state: 'Telangana',
    postalCode: '500043',
    societyId: societyId,
    societyOther: other,
    block: house ? null : 'Tower 1',
    flat: '101',
    isHouse: house,
    createdAt: now,
    updatedAt: now,
  );

  const rules = OrderRules(
    minimumOrderPaise: 20000,
    societyMinimumOrderPaise: 0,
    deliveryFeePaise: 0,
    cutoffHourIst: 21,
  );

  test('a flat in a listed society: no minimum', () {
    expect(rules.minimumOrderPaiseFor(address(societyId: 'flora')), 0);
    expect(rules.societiesOrderLess, isTrue);
  });

  test('a typed society, a house, or no address yet: ₹200', () {
    expect(rules.minimumOrderPaiseFor(address(other: 'Lakeview')), 20000);
    expect(rules.minimumOrderPaiseFor(address(house: true)), 20000);
    expect(rules.minimumOrderPaiseFor(null), 20000);
  });

  test('an older server without the society rule: ₹200 everywhere', () {
    const old = OrderRules(
      minimumOrderPaise: 20000,
      deliveryFeePaise: 0,
      cutoffHourIst: 21,
    );
    expect(old.minimumOrderPaiseFor(address(societyId: 'flora')), 20000);
    expect(old.societiesOrderLess, isFalse);
  });
}
