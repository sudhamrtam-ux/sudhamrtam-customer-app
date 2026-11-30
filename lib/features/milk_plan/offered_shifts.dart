import 'dart:async';

import '../../database/customer_address_database_service.dart';
import '../../models/customer_address.dart';
import '../../models/milk_subscription.dart';
import '../../services/account_sync_service.dart';
import '../../services/catalog_api_client.dart';
import '../account/address_location_gate.dart';

/// The delivery shifts on at the customer's milk address; null: all.
typedef OfferedShiftsLookup = Future<Set<MilkDeliveryShift>?> Function();

/// Shift switches per society (owner decisions 2026-11-30,
/// docs/SHIFT_SWITCHES.md): an address in one of Sudhamrtam's societies
/// follows that society's switches; an independent house or a typed-in
/// society follows its delivery area's. Null (all shifts) when unknown.
Set<MilkDeliveryShift>? shiftsOfferedAt(
  CustomerAddress address, {
  required List<DeliveryArea> areas,
  required List<SocietyChoice> societies,
}) {
  final societyId = address.societyId;
  if (societyId != null && !address.isHouse) {
    for (final society in societies) {
      if (society.id == societyId) return society.shifts;
    }
  }
  for (final area in areas) {
    if (area.id == address.areaId) return area.shifts;
  }
  return null;
}

/// The shifts on at the milk address ([milkAddress]: the default one,
/// else the first), read from the server's area and society lists.
///
/// Null, so every shift shows, without a server or an address with a
/// delivery area, offline, or after [timeout]: the server still refuses
/// a plan for a shift that is off.
Future<Set<MilkDeliveryShift>?> offeredMilkShifts({
  Future<List<CustomerAddress>> Function()? loadAddresses,
  Future<List<DeliveryArea>> Function()? fetchAreas,
  Future<List<SocietyChoice>> Function(String areaId)? fetchSocieties,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final client = fetchAreas == null || fetchSocieties == null
      ? CatalogApiClient.fromEnvironment()
      : null;
  final areasOf = fetchAreas ?? client?.fetchAreas;
  final societiesOf = fetchSocieties ?? client?.fetchSocieties;
  if (areasOf == null || societiesOf == null) return null;

  try {
    return await () async {
      final addresses = await (loadAddresses ?? _savedAddresses)();
      final address = milkAddress(addresses);
      final areaId = address?.areaId;
      if (address == null || areaId == null) return null;
      final inSociety = address.societyId != null && !address.isHouse;
      final results = await Future.wait<Object>([
        areasOf(),
        if (inSociety) societiesOf(areaId),
      ]);
      return shiftsOfferedAt(
        address,
        areas: results[0] as List<DeliveryArea>,
        societies: inSociety
            ? results[1] as List<SocietyChoice>
            : const <SocietyChoice>[],
      );
    }().timeout(timeout);
  } catch (_) {
    return null;
  }
}

Future<List<CustomerAddress>> _savedAddresses() =>
    CustomerAddressDatabaseService.instance.getAddressesByCustomerId(
      AccountSyncService.localCustomerId,
    );
