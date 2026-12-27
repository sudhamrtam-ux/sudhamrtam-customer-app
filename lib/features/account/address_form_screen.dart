import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/widgets/site_layout.dart';

import '../../app/sudhamrtam_app.dart';
import '../../models/customer_address.dart';
import '../../services/account_api_client.dart';
import '../../services/account_sync_service.dart';
import '../../services/catalog_api_client.dart';
import '../../core/widgets/page_app_bar.dart';
import 'map_location_field.dart';
import 'web_maps.dart';
import '../../core/lang.dart';

/// Loads the delivery areas for the area choice; null when this
/// build has no server.
typedef DeliveryAreaLoader = Future<List<DeliveryArea>> Function();

DeliveryAreaLoader? _defaultAreaLoader() =>
    CatalogApiClient.fromEnvironment()?.fetchAreas;

/// Loads an area's societies (Sudhamrtam's list); null without a
/// server, when the society is typed.
typedef SocietyLoader = Future<List<SocietyChoice>> Function(String areaId);

SocietyLoader? _defaultSocietyLoader() =>
    CatalogApiClient.fromEnvironment()?.fetchSocieties;

/// The society choice that means "not in a listed society": the
/// customer types the whole address (owner decision 2026-11-24).
const _noSociety = '__no_society__';

class AddressFormScreen extends StatefulWidget {
  AddressFormScreen({
    super.key,
    this.existingAddress,
    AccountSyncService? account,
    DeliveryAreaLoader? loadAreas,
    SocietyLoader? loadSocieties,
    CurrentLocationFinder? findLocation,
    MapPinBuilder? mapBuilder,
  }) : account = account ?? sudhamrtamAccount,
       loadAreas = loadAreas ?? _defaultAreaLoader(),
       loadSocieties = loadSocieties ?? _defaultSocietyLoader(),
       findLocation = findLocation ?? findCurrentLocation,
       mapBuilder = mapBuilder ?? (googleMapsLoaded ? googleMapPin : null);

  final CustomerAddress? existingAddress;
  final AccountSyncService account;
  final DeliveryAreaLoader? loadAreas;
  final SocietyLoader? loadSocieties;

  /// The phone's GPS and the map; tests replace them.
  final CurrentLocationFinder findLocation;

  /// Null: no map can be drawn (the website without a Maps key).
  final MapPinBuilder? mapBuilder;

  @override
  State<AddressFormScreen> createState() => _AddressFormScreenState();
}

class _AddressFormScreenState extends State<AddressFormScreen> {
  static const Color _brandGreen = Color(0xFF82B440);
  static const String _customerId = AccountSyncService.localCustomerId;

  final _formKey = GlobalKey<FormState>();

  final _recipientController = TextEditingController();
  final _phoneController = TextEditingController();
  final _addressLine1Controller = TextEditingController();
  final _addressLine2Controller = TextEditingController();
  final _landmarkController = TextEditingController();
  final _cityController = TextEditingController(text: 'Hyderabad');
  final _stateController = TextEditingController(text: 'Telangana');
  final _postalCodeController = TextEditingController();
  final _blockController = TextEditingController();
  final _flatController = TextEditingController();

  /// A tower or flat saved before that is not a number, shown under
  /// its box (2026-12-08).
  String? _typedBlock;
  String? _typedFlat;
  final _noteController = TextEditingController();

  /// Two ways to give the address (owner decision 2026-11-24):
  /// - a society from the area's list: block and flat, and the society's
  ///   own address (set up by Sudhamrtam) fills in the rest;
  /// - not in a listed society: house or flat number and the whole
  ///   address. Saved as a house (no block, no society).
  /// Null: not chosen yet.
  String? _society;
  List<SocietyChoice> _societies = const [];

  bool get _inSociety => _society != null && _society != _noSociety;

  /// The chosen society, when it gives the address (owner decision
  /// 2026-11-14): then only flat, block and a note are typed.
  SocietyChoice? get _societyWithAddress {
    if (!_inSociety) return null;
    for (final s in _societies) {
      if (s.id == _society && s.hasAddress) return s;
    }
    return null;
  }

  /// The spot on the map (owner decision 2026-11-16: required).
  MapPoint? _pin;

  String _addressLabel = 'Home';
  bool _isDefault = false;
  bool _isSaving = false;

  // Delivery area. Required once the list of areas is known.
  String? _areaId;
  List<DeliveryArea>? _areas;
  bool _areasLoading = false;
  String? _areasError;

  bool get _isEditing => widget.existingAddress != null;

  @override
  void initState() {
    super.initState();
    _loadAreas();

    final address = widget.existingAddress;
    if (address == null) return;

    _areaId = address.areaId;
    if (address.latitude != null && address.longitude != null) {
      _pin = MapPoint(address.latitude!, address.longitude!);
    }

    _addressLabel = ['Home', 'Office', 'Other'].contains(address.label)
        ? address.label
        : tr('Other');

    _recipientController.text = address.recipientName;
    _phoneController.text = address.phoneNumber;
    _addressLine1Controller.text = address.addressLine1;
    _addressLine2Controller.text = address.addressLine2 ?? '';
    _landmarkController.text = address.landmark;
    _cityController.text = address.city;
    _stateController.text = address.state;
    _postalCodeController.text = address.postalCode;
    _isDefault = address.isDefault;
    _blockController.text = address.block ?? '';
    _flatController.text = address.flat ?? '';
    // In a society, tower and flat are numbers (2026-12-08): a number
    // saved before is shown as one; anything else is shown under the
    // empty box, to type again.
    if (address.societyId != null && !address.isHouse) {
      final tower = CustomerAddress.towerNumber(address.block);
      final flat = CustomerAddress.societyFlat(address.flat);
      _blockController.text = tower ?? '';
      _flatController.text = flat ?? '';
      if (tower == null && (address.block?.trim() ?? '').isNotEmpty) {
        _typedBlock = address.block!.trim();
      }
      if (flat == null && (address.flat?.trim() ?? '').isNotEmpty) {
        _typedFlat = address.flat!.trim();
      }
    }
    _noteController.text = address.deliveryNote ?? '';
    _society =
        address.societyId ??
        (address.isHouse || address.societyOther != null ? _noSociety : null);
    // A society name typed before (2026-11-24) is kept in the address.
    final typed = address.societyOther?.trim() ?? '';
    if (address.societyId == null &&
        typed.isNotEmpty &&
        !'${address.addressLine1} ${address.addressLine2 ?? ''} ${address.landmark}'
            .contains(typed)) {
      _addressLine2Controller.text = [
        typed,
        if ((address.addressLine2 ?? '').trim().isNotEmpty)
          address.addressLine2!.trim(),
      ].join(', ');
    }
    // Shown until the list arrives.
    if (address.societyId != null && address.societyName != null) {
      _societies = [
        SocietyChoice(id: address.societyId!, name: address.societyName!),
      ];
    }
  }

  Future<void> _loadSocieties(String areaId) async {
    final load = widget.loadSocieties;
    if (load == null) return;
    try {
      final list = await load(areaId);
      if (!mounted || areaId != _areaId) return;
      setState(() {
        _societies = list;
        if (_inSociety && !list.any((s) => s.id == _society)) {
          _society = null;
        }
        // An area with just one society (such as Praneeth Pranav
        // Flora, its own area): chosen for the customer, so its address
        // fills in at once (owner, 2026-12-07). "Not in a listed
        // society" stays a choice.
        if (_society == null && list.length == 1) {
          _society = list.single.id;
        }
      });
    } catch (_) {
      // Without the list the customer types the whole address.
      if (mounted && areaId == _areaId) {
        setState(() {
          _societies = const [];
          _society ??= _noSociety;
        });
      }
    }
  }

  Future<void> _loadAreas() async {
    final load = widget.loadAreas;
    if (load == null) return;

    setState(() {
      _areasLoading = true;
      _areasError = null;
    });

    try {
      final areas = await load();
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _areasLoading = false;
        // Drop an area that is no longer served.
        if (_areaId != null && !areas.any((a) => a.id == _areaId)) {
          _areaId = null;
        }
      });
      if (_areaId != null) await _loadSocieties(_areaId!);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _areasLoading = false;
        _areasError = tr('Could not load delivery areas.');
      });
    }
  }

  /// "A", "A and B", "A, B and C".
  static String _joinNames(List<DeliveryArea> areas) {
    final names = [for (final area in areas) area.name];
    if (names.length == 1) return names.single;
    return '${names.sublist(0, names.length - 1).join(', ')} ${tr('and')} ${names.last}';
  }

  Widget _buildAreaField() {
    final areas = _areas;

    if (widget.loadAreas == null) return const SizedBox.shrink();

    if (_areasLoading) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 16),
        child: LinearProgressIndicator(color: _brandGreen),
      );
    }

    if (areas == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            Expanded(child: Text(_areasError ?? '')),
            TextButton(onPressed: _loadAreas, child: Text(tr('Retry'))),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DropdownButtonFormField<String>(
        key: const Key('areaField'),
        initialValue: _areaId,
        decoration: InputDecoration(
          labelText: tr('Your Area'),
          // The areas come from the server, so this stays current.
          helperText: areas.isEmpty
              ? null
              : tr('We currently deliver only to {areas}.', {
                  'areas': _joinNames(areas),
                }),
          helperMaxLines: 3,
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final area in areas)
            DropdownMenuItem(value: area.id, child: Text(area.name)),
        ],
        onChanged: _isSaving
            ? null
            : (value) {
                setState(() {
                  _areaId = value;
                  _societies = const [];
                  if (_inSociety) _society = null;
                });
                if (value != null) _loadSocieties(value);
              },
        validator: (value) => value == null
            ? tr(
                'Please choose your area. We deliver only to the areas listed.',
              )
            : null,
      ),
    );
  }

  @override
  void dispose() {
    _recipientController.dispose();
    _phoneController.dispose();
    _addressLine1Controller.dispose();
    _addressLine2Controller.dispose();
    _landmarkController.dispose();
    _cityController.dispose();
    _stateController.dispose();
    _postalCodeController.dispose();
    _blockController.dispose();
    _flatController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  /// The society (or none), then block/tower and flat, or the house
  /// number.
  Widget _buildSocietyFields() {
    String? required(String? value, String message) =>
        value == null || value.trim().isEmpty ? message : null;
    InputDecoration decoration(String label, {String? hint, String? help}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: help,
          helperMaxLines: 2,
          border: const OutlineInputBorder(),
          focusedBorder: const OutlineInputBorder(
            borderSide: BorderSide(color: _brandGreen, width: 2),
          ),
        );
    // With a server the society is chosen from the area's list;
    // without one the whole address is typed.
    final picks = widget.loadSocieties != null;
    final inSociety = picks && _inSociety;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (picks)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: DropdownButtonFormField<String>(
              key: ValueKey('societyField-$_areaId-${_societies.length}'),
              initialValue: _society,
              isExpanded: true,
              decoration: decoration(
                tr('Society / Apartment'),
                help: _areaId == null
                    ? tr('Choose your area first.')
                    : tr('Choose your society and we fill in its address.'),
              ),
              items: [
                for (final s in _societies)
                  DropdownMenuItem(value: s.id, child: Text(s.name)),
                DropdownMenuItem(
                  key: Key('noSocietyOption'),
                  value: _noSociety,
                  child: Text(
                    tr("Not in a listed society — I'll enter my address"),
                  ),
                ),
              ],
              onChanged: _isSaving || _areaId == null
                  ? null
                  : (v) => setState(() => _society = v),
              validator: (v) => v == null
                  ? tr(
                      'Please choose your society, or "Not in a listed society"',
                    )
                  : null,
            ),
          ),
        if (inSociety)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: TextFormField(
              key: const Key('blockField'),
              controller: _blockController,
              enabled: !_isSaving,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
              ],
              decoration: decoration(
                tr('Tower Number'),
                hint: 'e.g. 4',
                help: _typedBlock == null
                    ? tr('Numbers only')
                    : tr('Numbers only. You had typed "{typed}".', {
                        'typed': _typedBlock,
                      }),
              ),
              validator: (v) => CustomerAddress.societyTower(v) == null
                  ? tr('Enter your tower number only, like 4')
                  : null,
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TextFormField(
            key: const Key('flatField'),
            controller: _flatController,
            enabled: !_isSaving,
            textCapitalization: TextCapitalization.characters,
            decoration: decoration(
              inSociety ? tr('Flat Number') : tr('House / Flat Number'),
              hint: inSociety ? 'e.g. 101 or G04' : 'e.g. 7-1-45 or 101',
              help: !inSociety
                  ? null
                  : _typedFlat == null
                  ? tr('Numbers only; G and the number on the ground floor')
                  : tr(
                      'Numbers only (G04 on the ground floor). You had typed "{typed}".',
                      {'typed': _typedFlat},
                    ),
            ),
            validator: (v) => inSociety
                ? (CustomerAddress.societyFlat(v) == null
                      ? tr(
                          'Enter your flat number only, like 101 (G04 on the ground floor)',
                        )
                      : null)
                : required(v, tr('Please enter your house or flat number')),
          ),
        ),
      ],
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    String? hint,
    TextInputType keyboardType = TextInputType.text,
    bool requiredField = true,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        controller: controller,
        enabled: !_isSaving,
        keyboardType: keyboardType,
        maxLines: maxLines,
        textCapitalization: keyboardType == TextInputType.text
            ? TextCapitalization.words
            : TextCapitalization.none,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          focusedBorder: const OutlineInputBorder(
            borderSide: BorderSide(color: _brandGreen, width: 2),
          ),
        ),
        validator: (value) {
          final text = value?.trim() ?? '';

          if (requiredField && text.isEmpty) {
            return tr('Please enter {label}', {'label': label});
          }

          if (label == tr('Mobile Number') &&
              !RegExp(r'^[6-9]\d{9}$').hasMatch(text)) {
            return tr('Enter a valid 10-digit mobile number');
          }

          if (label == tr('PIN Code') && !RegExp(r'^\d{6}$').hasMatch(text)) {
            return tr('Enter a valid 6-digit PIN code');
          }

          return null;
        },
      ),
    );
  }

  Future<void> _saveAddress() async {
    if (_isSaving) return;

    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final now = DateTime.now();
      final existing = widget.existingAddress;
      // A society with its own address gives the street, city and PIN.
      final place = _societyWithAddress;
      final inSociety = widget.loadSocieties != null && _inSociety;
      final note = _noteController.text.trim();

      final address = CustomerAddress(
        id: existing?.id ?? 'address_${now.microsecondsSinceEpoch}',
        customerId: existing?.customerId ?? _customerId,
        areaId: _areaId,
        label: _addressLabel,
        recipientName: _recipientController.text.trim(),
        phoneNumber: _phoneController.text.trim(),
        addressLine1:
            place?.addressLine1 ?? _addressLine1Controller.text.trim(),
        addressLine2:
            place != null || _addressLine2Controller.text.trim().isEmpty
            ? null
            : _addressLine2Controller.text.trim(),
        landmark: place != null ? '' : _landmarkController.text.trim(),
        city: place?.city ?? _cityController.text.trim(),
        state: place?.state ?? _stateController.text.trim(),
        postalCode: place?.postalCode ?? _postalCodeController.text.trim(),

        // The spot the partner navigates to.
        latitude: _pin?.latitude,
        longitude: _pin?.longitude,

        isDefault: _isDefault,

        // Keep the original creation timestamp when editing.
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,

        // Not in a listed society: saved as a house, with the whole
        // address typed.
        isHouse: !inSociety,
        societyId: inSociety ? _society : null,
        societyName: inSociety
            ? [
                for (final s in _societies)
                  if (s.id == _society) s.name,
              ].firstOrNull
            : null,
        societyOther: null,
        block: inSociety
            ? CustomerAddress.societyTower(_blockController.text)
            : null,
        flat: inSociety
            ? CustomerAddress.societyFlat(_flatController.text)
            : _flatController.text.trim(),
        deliveryNote: note.isEmpty ? null : note,
      );

      await widget.account.saveAddress(address);

      if (!mounted) return;

      Navigator.of(context).pop(true);
    } on AccountApiException catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Address not saved: {why}', {'why': tr(error.message)}),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Unable to save address: {why}', {'why': error})),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SiteScaffold(
      appBar: PageAppBar(
        title: Text(
          _isEditing ? tr('Edit Delivery Address') : tr('Add Delivery Address'),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              tr('Address Type'),
              style: Theme.of(context).textTheme.titleMedium,
            ),

            const SizedBox(height: 12),

            SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: 'Home',
                  label: Text(tr('Home')),
                  icon: Icon(Icons.home_outlined),
                ),
                ButtonSegment(
                  value: 'Office',
                  label: Text(tr('Office')),
                  icon: Icon(Icons.business_outlined),
                ),
                ButtonSegment(
                  value: 'Other',
                  label: Text(tr('Other')),
                  icon: Icon(Icons.place_outlined),
                ),
              ],
              selected: {_addressLabel},
              onSelectionChanged: _isSaving
                  ? null
                  : (selection) {
                      setState(() {
                        _addressLabel = selection.first;
                      });
                    },
            ),

            const SizedBox(height: 24),

            _buildAreaField(),

            _buildTextField(
              controller: _recipientController,
              label: tr('Recipient Name'),
              hint: tr('Enter recipient full name'),
            ),

            _buildTextField(
              controller: _phoneController,
              label: tr('Mobile Number'),
              hint: tr('Enter 10-digit mobile number'),
              keyboardType: TextInputType.phone,
            ),

            _buildSocietyFields(),

            if (_societyWithAddress case final place?)
              // The society gives the rest of the address.
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: InputDecorator(
                  key: const Key('societyAddress'),
                  decoration: InputDecoration(
                    labelText: tr('Address'),
                    helperText: tr('Filled in from your society.'),
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.location_city_outlined),
                  ),
                  child: Text(place.addressText),
                ),
              )
            else ...[
              _buildTextField(
                controller: _addressLine1Controller,
                label: tr('Street / Road / Locality'),
                hint: tr('Street, road or colony'),
                maxLines: 2,
              ),

              _buildTextField(
                controller: _addressLine2Controller,
                label: tr('More Address (Optional)'),
                hint: tr('Anything else that helps us find you'),
                requiredField: false,
              ),

              _buildTextField(
                controller: _landmarkController,
                label: tr('Landmark (Optional)'),
                hint: tr('Nearby landmark'),
                requiredField: false,
              ),

              _buildTextField(controller: _cityController, label: tr('City')),

              _buildTextField(controller: _stateController, label: tr('State')),

              _buildTextField(
                controller: _postalCodeController,
                label: tr('PIN Code'),
                hint: tr('Enter 6-digit PIN code'),
                keyboardType: TextInputType.number,
              ),
            ],

            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: MapLocationField(
                initialValue: _pin,
                enabled: !_isSaving,
                findLocation: widget.findLocation,
                mapBuilder: widget.mapBuilder,
                onChanged: (pin) => setState(() => _pin = pin),
              ),
            ),

            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: TextFormField(
                key: const Key('deliveryNoteField'),
                controller: _noteController,
                enabled: !_isSaving,
                maxLength: 200,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: tr('Delivery Note (Optional)'),
                  hintText: 'e.g. Leave at the door, ring twice',
                  helperText: tr('Our delivery partner sees this.'),
                  border: OutlineInputBorder(),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: _brandGreen, width: 2),
                  ),
                ),
              ),
            ),

            SwitchListTile(
              title: Text(tr('Set as Default Address')),
              subtitle: Text(tr('Use this address for future deliveries')),
              value: _isDefault,
              activeThumbColor: _brandGreen,
              onChanged: _isSaving
                  ? null
                  : (value) {
                      setState(() {
                        _isDefault = value;
                      });
                    },
            ),

            const SizedBox(height: 16),

            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: _isSaving ? null : _saveAddress,
                icon: _isSaving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        _isEditing ? Icons.edit_outlined : Icons.save_outlined,
                      ),
                label: Text(
                  _isSaving
                      ? tr('Saving...')
                      : _isEditing
                      ? tr('Update Address')
                      : tr('Save Address'),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: _brandGreen,
                  foregroundColor: Colors.white,
                ),
              ),
            ),

            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
