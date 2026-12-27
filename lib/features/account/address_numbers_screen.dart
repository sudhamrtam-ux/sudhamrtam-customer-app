import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/sudhamrtam_app.dart';
import '../../core/widgets/site_layout.dart';
import '../../database/customer_address_database_service.dart';
import '../../models/customer_address.dart';
import '../../services/account_api_client.dart';
import '../../services/account_sync_service.dart';
import '../../core/lang.dart';

const _green = Color(0xFF82B440);

/// In a listed society, tower and flat are numbers (owner decisions
/// 2026-12-08): deliveries sort and count by them. A customer whose
/// saved society address breaks this ("A", "309, TOWER NO 4") is asked
/// at app start, after the name, before anything else: one screen per
/// such address.
///
/// Only once the account is fetched from the server (the addresses are
/// the server's then). Returns false when the customer signed out.
Future<bool> ensureAddressNumbers(
  BuildContext context, {
  AccountSyncService? account,
  Future<List<CustomerAddress>> Function()? loadAddresses,
}) async {
  final sync = account ?? sudhamrtamAccount;
  if (!sync.isSynced) return sync.isSignedIn;
  final addresses =
      await (loadAddresses ??
          () => CustomerAddressDatabaseService.instance
              .getAddressesByCustomerId(AccountSyncService.localCustomerId))();
  final needing = [
    ...addresses.where((a) => a.isDefault && a.needsNumbers),
    ...addresses.where((a) => !a.isDefault && a.needsNumbers),
  ];
  for (final address in needing) {
    if (!context.mounted) return false;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AddressNumbersScreen(address: address, account: sync),
      ),
    );
    if (saved != true) return false;
  }
  return true;
}

/// "Your flat": the society, then tower number and flat number. No
/// Back or Skip; the only other way out is Sign out.
class AddressNumbersScreen extends StatefulWidget {
  AddressNumbersScreen({
    super.key,
    required this.address,
    AccountSyncService? account,
  }) : account = account ?? sudhamrtamAccount;

  final CustomerAddress address;
  final AccountSyncService account;

  @override
  State<AddressNumbersScreen> createState() => _AddressNumbersScreenState();
}

class _AddressNumbersScreenState extends State<AddressNumbersScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _tower = TextEditingController(
    text: CustomerAddress.towerNumber(widget.address.block) ?? '',
  );
  late final _flat = TextEditingController(
    text: CustomerAddress.societyFlat(widget.address.flat) ?? '',
  );

  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _tower.dispose();
    _flat.dispose();
    super.dispose();
  }

  static String? validateTower(String? v) =>
      CustomerAddress.societyTower(v) == null
      ? tr('Enter your tower number only, like 4')
      : null;

  static String? validateFlat(String? v) =>
      CustomerAddress.societyFlat(v) == null
      ? tr('Enter your flat number only, like 101 (G04 on the ground floor)')
      : null;

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.account.saveAddress(
        widget.address.withNumbers(
          block: CustomerAddress.societyTower(_tower.text)!,
          flat: CustomerAddress.societyFlat(_flat.text)!,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on AccountApiException catch (error) {
      if (!mounted) return;
      if (!widget.account.isSignedIn) {
        Navigator.of(context).pop(false);
        return;
      }
      setState(
        () => _error = tr('Not saved: {why}', {'why': tr(error.message)}),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = tr(
            'Could not save. Check your internet connection and try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _signOut() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Sign out?')),
        content: Text(
          tr(
            'Your tower and flat number are needed so we can deliver to you. You can sign in again any time.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Stay')),
          ),
          TextButton(
            key: const Key('numbersConfirmSignOut'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Sign out')),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await widget.account.auth?.signOut();
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.address;
    final typed = [
      if ((a.block?.trim() ?? '').isNotEmpty)
        tr('Tower: {n}', {'n': a.block!.trim()}),
      if ((a.flat?.trim() ?? '').isNotEmpty)
        tr('Flat: {n}', {'n': a.flat!.trim()}),
    ].join(' · ');
    InputDecoration decoration(String label, String hint, IconData icon) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: Icon(icon),
          border: const OutlineInputBorder(),
          focusedBorder: const OutlineInputBorder(
            borderSide: BorderSide(color: _green, width: 2),
          ),
        );
    return PopScope(
      canPop: false,
      child: SiteScaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(tr('Your flat')),
        ),
        body: SafeArea(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const Icon(Icons.apartment, size: 56, color: _green),
                const SizedBox(height: 16),
                Text(
                  tr('Please check your tower and flat'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  a.society == null
                      ? tr(
                          'Our delivery partners go tower by tower, flat by flat. Enter them as numbers for your {label} address.',
                          {'label': tr(a.label)},
                        )
                      : tr(
                          'Our delivery partners go tower by tower, flat by flat. Enter them as numbers for your {label} address in {society}.',
                          {'label': tr(a.label), 'society': a.society},
                        ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.black54),
                ),
                if (typed.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    tr('You had typed: {typed}', {'typed': typed}),
                    key: const Key('numbersTyped'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.black54),
                  ),
                ],
                const SizedBox(height: 24),
                TextFormField(
                  key: const Key('numbersTowerField'),
                  controller: _tower,
                  enabled: !_saving,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(3),
                  ],
                  decoration: decoration(
                    tr('Tower Number *'),
                    'e.g. 4',
                    Icons.domain,
                  ),
                  validator: validateTower,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('numbersFlatField'),
                  controller: _flat,
                  enabled: !_saving,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [LengthLimitingTextInputFormatter(8)],
                  decoration: decoration(
                    tr('Flat Number *'),
                    'e.g. 101, or G04 on the ground floor',
                    Icons.door_front_door_outlined,
                  ),
                  validator: validateFlat,
                  onFieldSubmitted: (_) => _save(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    key: const Key('numbersError'),
                    style: const TextStyle(color: Color(0xFFB3261E)),
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  key: const Key('numbersSave'),
                  onPressed: _saving ? null : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(tr('Save and continue')),
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    key: const Key('numbersSignOut'),
                    onPressed: _saving ? null : _signOut,
                    child: Text(tr('Sign out')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
