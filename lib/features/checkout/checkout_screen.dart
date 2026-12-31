import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../database/customer_address_database_service.dart';
import '../../database/pending_order_submission_service.dart';
import '../../models/cart_item.dart';
import '../../models/customer_address.dart';
import '../../models/combo_offer.dart';
import '../../models/customer_order.dart';
import '../../services/order_api_client.dart';
import '../../services/phone_auth_service.dart';
import '../account/address_form_screen.dart';
import '../account/phone_login_screen.dart';
import '../orders/order_details_screen.dart';
import '../payment/payment_screen.dart';
import 'checkout_fault_injector.dart';
import 'checkout_order_session.dart';
import 'checkout_validator.dart';
import 'durable_checkout_coordinator.dart';
import 'order_destination.dart';
import 'order_preparation_service.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../core/widgets/site_layout.dart';
import '../shop/product_image.dart';
import '../cart/cart_cutoff_notice.dart';
import '../../core/lang.dart';

const _brandGreen = Color(0xFF82B440);

class CheckoutScreen extends StatefulWidget {
  CheckoutScreen({
    super.key,
    this.enableTestOrders = kDebugMode,
    bool? sendsToServer,
    this.coordinator,
    this.orderSession,
    PhoneAuthGateway? auth,
    Future<OrderRules> Function()? loadRules,
    CouponCheck? checkCoupon,
    Future<List<String>> Function()? loadMyPaymentMethods,
  }) : sendsToServer = sendsToServer ?? OrderDestination.sendsToServer,
       auth = auth ?? sudhamrtamAuth,
       loadRules = loadRules ?? OrderDestination.server?.fetchRules,
       checkCoupon = checkCoupon ?? OrderDestination.server?.checkCoupon,
       loadMyPaymentMethods =
           loadMyPaymentMethods ??
           OrderDestination.server?.fetchMyPaymentMethods;

  /// Without a server, local test orders are allowed only in
  /// debug builds. They are saved on this phone only, are not
  /// sent to Sudhamrtam, and no payment is taken.
  final bool enableTestOrders;

  /// Orders go to the Sudhamrtam server (see OrderDestination).
  /// Then ordering is enabled in every build, for signed-in
  /// customers, with home delivery and Cash on Delivery only.
  final bool sendsToServer;

  final PhoneAuthGateway? auth;

  /// Loads the owner's order rules (minimum order, cut-off).
  final Future<OrderRules> Function()? loadRules;

  /// Checks a discount coupon with the server (2026-12-03); null: no
  /// coupons (no server).
  final CouponCheck? checkCoupon;

  /// The payment methods of the signed-in customer: also the monthly
  /// milk bill with a milk subscription (2026-12-31); null: no server.
  final Future<List<String>> Function()? loadMyPaymentMethods;

  /// Optional overrides for deterministic testing.
  final DurableCheckoutCoordinator? coordinator;
  final CheckoutOrderSession? orderSession;

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

/// [OrderApiClient.checkCoupon].
typedef CouponCheck = Future<CouponOffer?> Function({
  String? code,
  required int subtotalPaise,
  required bool hasCombos,
  String? addressId,
});

class _CheckoutScreenState extends State<CheckoutScreen> {
  static const String _customerId = 'local_customer';
  static const int _maxInstructionLength = 250;

  final _addressService = CustomerAddressDatabaseService.instance;

  final TextEditingController _deliveryInstructionsController =
      TextEditingController();

  FulfillmentMethod _fulfillmentMethod = FulfillmentMethod.delivery;

  OrderPaymentMethod _paymentMethod = OrderPaymentMethod.cashOnDelivery;

  /// The customer has a milk subscription, so the order can go on the
  /// monthly milk bill (owner decisions 2026-12-31).
  bool _milkBillOffered = false;

  List<CustomerAddress> _savedAddresses = [];
  String? _selectedAddressId;

  /// Billing address (owner request 2026-11-26): the delivery one,
  /// unless the customer unticks "same" and picks another.
  bool _billingSame = true;
  String? _billingAddressId;
  bool _addressesLoading = true;
  String? _addressError;

  /// Debug-only failure simulation for device recovery tests.
  final CheckoutFaultInjector _faultInjector = CheckoutFaultInjector();

  bool get _showFaultSimulation => kDebugMode && widget.enableTestOrders;

  late final DurableCheckoutCoordinator _coordinator =
      widget.coordinator ??
      (kDebugMode
          ? DurableCheckoutCoordinator(
              prepareCheckout: _faultInjector.prepareCheckout,
              refreshCart: _faultInjector.refreshCart,
            )
          : DurableCheckoutCoordinator());

  late final CheckoutOrderSession _orderSession =
      widget.orderSession ?? CheckoutOrderSession();

  bool _isSubmitting = false;
  String? _submissionError;

  /// Set when the server refused the order: retrying the same
  /// order cannot work, so the customer may cancel it instead.
  OrderRejectedException? _rejection;

  OrderRules? _rules;

  /// The delivery date the customer chose (owner decision
  /// 2026-11-15); null: the earliest.
  DateTime? _chosenDate;

  // ---- Discount coupon (owner request 2026-12-03) ------------------

  /// The coupon on this order, as the server checked it for the cart.
  CouponOffer? _coupon;

  /// Why a coupon was not taken, or could not be checked.
  String? _couponMessage;
  bool _couponBusy = false;

  /// The customer removed the automatic coupon: not offered again.
  bool _autoCouponDeclined = false;

  /// The cart (products in paise, with combos) and delivery address
  /// last checked: coupons can be for some routes or communities only.
  (int, bool, String?)? _couponCheckedFor;

  final TextEditingController _couponController = TextEditingController();

  bool get _couponsOffered =>
      _serverMode && widget.checkCoupon != null && _signedIn;

  /// The products as the server adds them up, in paise.
  int get _cartPaise => sudhamrtamCart.items.fold(
    0,
    (sum, i) => sum + OrderApiClient.toPaise(i.product.price) * i.quantity,
  );

  bool get _cartHasCombos =>
      sudhamrtamCart.items.any((i) => isComboProductId(i.product.id));

  /// The address coupons are checked for: the delivery address; null
  /// for pickup (the server then uses the default address).
  String? get _couponAddressId =>
      _fulfillmentMethod == FulfillmentMethod.delivery
      ? _selectedAddressId
      : null;

  /// The coupon shown in the totals: on a retry, the prepared order's.
  String? get _shownCouponCode => sudhamrtamCart.isCheckoutRecoveryLocked
      ? (_orderSession.currentOrder?.hasCoupon ?? false
            ? _orderSession.currentOrder!.couponCode
            : null)
      : _coupon?.code;

  /// Its discount in rupees (0 without one).
  double get _couponRupees => sudhamrtamCart.isCheckoutRecoveryLocked
      ? (_orderSession.currentOrder?.couponDiscount ?? 0)
      : (_coupon?.discountPaise ?? 0) / 100;

  /// After the cart changes, checks the coupon again (or looks for an
  /// automatic one), once per cart.
  void _keepCouponCurrent(bool isRetry) {
    if (!_couponsOffered || isRetry || _couponBusy) return;
    // Wait for the delivery address: asking first would ask twice.
    if (_fulfillmentMethod == FulfillmentMethod.delivery && _addressesLoading) {
      return;
    }
    final cart = (_cartPaise, _cartHasCombos, _couponAddressId);
    if (_couponCheckedFor == cart) return;
    _couponCheckedFor = cart;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final typed = _coupon != null && !_coupon!.automatic
          ? _coupon!.code
          : null;
      if (typed == null && _autoCouponDeclined) return;
      _checkCoupon(typed, quietly: typed == null);
    });
  }

  Future<void> _applyTypedCoupon() async {
    final code = _couponController.text.trim().toUpperCase();
    if (code.isEmpty || _couponBusy) return;
    FocusScope.of(context).unfocus();
    await _checkCoupon(code, quietly: false);
  }

  void _removeCoupon() {
    setState(() {
      if (_coupon?.automatic ?? false) _autoCouponDeclined = true;
      _coupon = null;
      _couponMessage = null;
    });
  }

  /// Asks the server about [code] (null: the best automatic coupon).
  /// [quietly]: a failure shows nothing (the automatic look-up).
  Future<void> _checkCoupon(String? code, {required bool quietly}) async {
    final check = widget.checkCoupon;
    if (check == null) return;
    final cart = (_cartPaise, _cartHasCombos, _couponAddressId);
    setState(() {
      _couponBusy = true;
      if (!quietly) _couponMessage = null;
    });
    try {
      final offer = await check(
        code: code,
        subtotalPaise: cart.$1,
        hasCombos: cart.$2,
        addressId: cart.$3,
      );
      if (!mounted) return;
      setState(() {
        if (code == null) {
          _coupon = offer;
        } else if (offer != null) {
          // A typed code replaces an automatic one.
          _coupon = offer;
          _couponController.clear();
          _couponMessage = null;
        }
      });
    } on CouponRefusedException catch (error) {
      if (!mounted) return;
      setState(() {
        // The coupon on the order no longer fits this cart.
        if (_coupon?.code == code) _coupon = null;
        if (!quietly) _couponMessage = tr(error.message);
      });
    } on OrderApiException catch (error) {
      if (!mounted) return;
      setState(() {
        if (_coupon?.code == code) _coupon = null;
        if (!quietly) _couponMessage = tr(error.message);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (_coupon?.code == code) _coupon = null;
        if (!quietly) {
          _couponMessage = tr('Could not check the coupon. Please try again.');
        }
      });
    } finally {
      if (mounted) {
        setState(() {
          _couponBusy = false;
          _couponCheckedFor = cart;
        });
      }
    }
  }

  /// The coupon box: the one applied, or a code to type.
  Widget _buildCouponBox({required bool isRetry}) {
    final order = _orderSession.currentOrder;
    // A retry sends the order as it was prepared, coupon included.
    if (isRetry) {
      if (order == null || !order.hasCoupon) return const SizedBox.shrink();
      return _appliedCoupon(
        order.couponCode!,
        order.couponTitle ?? '',
        order.couponDiscountPaise!,
        canRemove: false,
      );
    }
    final coupon = _coupon;
    final combos = _cartHasCombos;
    return Column(
      key: const Key('checkout-coupon'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (coupon != null)
          _appliedCoupon(
            coupon.code,
            coupon.title,
            coupon.discountPaise,
            canRemove: !_isSubmitting,
          )
        else if (combos)
          Text(
            tr(
              'Coupons cannot be used with combo offers: a combo already has its saving.',
            ),
            key: Key('coupon-combo-note'),
            style: TextStyle(color: Colors.black54, fontSize: 13),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('coupon-code-field'),
                  controller: _couponController,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 20,
                  enabled: !_couponBusy && !_isSubmitting,
                  onSubmitted: (_) => _applyTypedCoupon(),
                  onChanged: (_) {
                    if (_couponMessage != null) {
                      setState(() => _couponMessage = null);
                    }
                  },
                  decoration: InputDecoration(
                    hintText: tr('Have a coupon code?'),
                    prefixIcon: Icon(Icons.confirmation_number_outlined),
                    counterText: '',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 48,
                child: OutlinedButton(
                  key: const Key('coupon-apply'),
                  onPressed: _couponBusy || _isSubmitting
                      ? null
                      : _applyTypedCoupon,
                  child: _couponBusy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(tr('Apply')),
                ),
              ),
            ],
          ),
        if (_couponMessage != null) ...[
          const SizedBox(height: 6),
          Text(
            _couponMessage!,
            key: const Key('coupon-message'),
            style: const TextStyle(color: Color(0xFFB3261E), fontSize: 13),
          ),
        ],
      ],
    );
  }

  Widget _appliedCoupon(
    String code,
    String title,
    int discountPaise, {
    required bool canRemove,
  }) => Container(
    key: const Key('coupon-applied'),
    padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
    decoration: BoxDecoration(
      color: const Color(0xFFF1F8E6),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _brandGreen),
    ),
    child: Row(
      children: [
        const Icon(Icons.local_offer, color: _brandGreen),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('{code} applied · you save ₹{amount}', {
                  'code': code,
                  'amount': (discountPaise / 100).toStringAsFixed(2),
                }),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (title.isNotEmpty)
                Text(
                  title,
                  style: const TextStyle(color: Colors.black54, fontSize: 13),
                ),
            ],
          ),
        ),
        if (canRemove)
          TextButton(
            key: const Key('coupon-remove'),
            onPressed: _removeCoupon,
            child: Text(tr('Remove')),
          ),
      ],
    ),
  );

  bool get _serverMode => widget.sendsToServer;

  bool get _ordersEnabled => _serverMode || widget.enableTestOrders;

  bool get _signedIn => widget.auth?.currentUser != null;

  /// The server takes online payments (Cashfree).
  bool get _onlineOffered =>
      _serverMode && (_rules?.offersOnlinePayment ?? false);

  /// The order goes on the monthly milk bill (2026-12-31).
  bool get _paysOnMilkBill =>
      _paymentMethod == OrderPaymentMethod.monthlyBill && _milkBillOffered;

  /// An online order would be placed and paid on the next screen.
  bool get _paysOnline =>
      _paymentMethod == OrderPaymentMethod.online && _onlineOffered;

  CustomerAddress? get _selectedAddress {
    for (final address in _savedAddresses) {
      if (address.id == _selectedAddressId) {
        return address;
      }
    }
    return null;
  }

  /// The address the order is billed to; null: the delivery one.
  CustomerAddress? get _billingAddress {
    if (_billingSame) return null;
    for (final address in _savedAddresses) {
      if (address.id == _billingAddressId) return address;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _loadSavedAddresses();
    _loadRules();
    _loadMyPaymentMethods();
  }

  Future<void> _loadMyPaymentMethods() async {
    final load = widget.loadMyPaymentMethods;
    if (load == null || !_signedIn) return;
    try {
      final methods = await load();
      if (!mounted) return;
      setState(() {
        _milkBillOffered = methods.contains('monthly_bill');
        if (!_milkBillOffered &&
            _paymentMethod == OrderPaymentMethod.monthlyBill) {
          _paymentMethod = OrderPaymentMethod.cashOnDelivery;
        }
      });
    } catch (_) {
      // Offline or signed out: Cash on Delivery and online stay.
    }
  }

  Future<void> _loadRules() async {
    final load = widget.loadRules;
    if (load == null) return;
    try {
      final rules = await load();
      if (mounted) setState(() => _rules = rules);
    } catch (_) {
      // Offline: the server still checks the rules.
    }
  }

  Future<void> _signIn() async {
    final auth = widget.auth;
    if (auth == null) return;

    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => PhoneLoginScreen(auth: auth)),
    );

    if (!mounted) return;
    setState(() {});
    // Signing in replaces the phone's addresses with the account's.
    await sudhamrtamAccount.syncNow();
    if (mounted) await _loadSavedAddresses();
    if (mounted) await _loadMyPaymentMethods();
  }

  Future<void> _editAddress(CustomerAddress address) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (context) => AddressFormScreen(existingAddress: address),
      ),
    );
    if (mounted) await _loadSavedAddresses();
  }

  /// Things the customer must fix before a server order can be
  /// placed, each with an optional action.
  List<({String message, String? action, VoidCallback? onAction})>
  _serverRequirements(CustomerAddress? address) {
    if (!_serverMode) return const [];

    final rules = _rules;
    final subtotal = sudhamrtamCart.subtotal;

    return [
      if (!_signedIn)
        (
          message: tr('Sign in with your mobile number to place your order.'),
          action: tr('Sign in'),
          onAction: _signIn,
        ),
      if (address != null && address.areaId == null)
        (
          message: tr(
            'Choose the delivery area for this address so we know which route delivers to you.',
          ),
          action: tr('Edit address'),
          onAction: () => _editAddress(address),
        ),
      // Every address needs its spot on the map (owner decision
      // 2026-11-16), so the delivery partner can navigate there.
      if (address != null && !address.hasMapLocation)
        (
          message: tr(
            'Mark this address on the map so our delivery partner can reach you.',
          ),
          action: tr('Add location'),
          onAction: () => _editAddress(address),
        ),
      // None to a flat in one of our societies (owner decision
      // 2026-12-11), as the server checks.
      if (rules != null && subtotal < rules.minimumOrderPaiseFor(address) / 100)
        (
          message: tr(
            'The minimum order for delivery is ₹{min}. '
            'Add ₹{more} more to place your order.',
            {
              'min': (rules.minimumOrderPaiseFor(address) / 100)
                  .toStringAsFixed(0),
              'more': (rules.minimumOrderPaiseFor(address) / 100 - subtotal)
                  .toStringAsFixed(2),
            },
          ),
          action: null,
          onAction: null,
        ),
    ];
  }

  Widget _serverRequirementsCard(
    List<({String message, String? action, VoidCallback? onAction})> items,
  ) {
    return Container(
      key: const Key('serverRequirements'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFFD8A8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in items) ...[
            Text(
              item.message,
              style: const TextStyle(fontSize: 13, color: Color(0xFF8A5200)),
            ),
            if (item.action != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _isSubmitting ? null : item.onAction,
                  child: Text(item.action!),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  /// Cancels an order the server refused, keeping the cart, so
  /// the customer can review it and check out again.
  Future<void> _cancelRejectedOrder() async {
    final order = _orderSession.currentOrder;
    final rejection = _rejection;
    if (order == null || rejection == null || _isSubmitting) return;

    setState(() => _isSubmitting = true);

    try {
      if (!await OrderDestination.canDiscard(order.id)) {
        if (!mounted) return;
        setState(() {
          _rejection = null;
          _submissionError = tr(
            'Sudhamrtam already has this order. Tap Retry Order to finish it.',
          );
        });
        return;
      }

      final cancelled = await PendingOrderSubmissionService.instance
          .cancelUnsavedSubmission(order.id);

      if (!cancelled) {
        if (!mounted) return;
        setState(() {
          _submissionError = tr(
            'The order could not be cancelled because its state changed. Please tap Retry Order.',
          );
          _rejection = null;
        });
        return;
      }

      _orderSession.markCompleted(order.id);
      sudhamrtamCart.endCheckoutRecoveryLock();

      // New prices and the stock left reach the cart through the catalog.
      if (rejection.isCatalogChange) await sudhamrtamCatalog.refresh();

      // The coupon ended or changed: check again for the cart as it is.
      if (rejection.isCouponChange) {
        _coupon = null;
        _couponCheckedFor = null;
      }

      // A combo that ended comes out of the cart; one whose price
      // changed stays, at its new price.
      if (rejection.isComboChange) {
        await sudhamrtamCombos.refresh();
        sudhamrtamCart.refreshProducts();
        for (final item in sudhamrtamCart.items.toList()) {
          if (isComboProductId(item.product.id) && !item.product.isAvailable) {
            sudhamrtamCart.removeProduct(item.product.id);
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _rejection = null;
        _submissionError = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Order cancelled. Please review your cart.')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submissionError = tr('The order could not be cancelled: {why}', {
          'why': error is OrderApiException ? tr(error.message) : '$error',
        });
      });
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _dateLabel(DateTime date) =>
      '${_weekdays[date.weekday - 1]}, ${date.day} ${_months[date.month - 1]}';

  /// The dates the customer may choose now (the earliest first).
  /// Vegetables in the cart close it earlier (2026-12-20).
  List<DateTime> _deliveryDates(OrderRules rules) => rules.deliveryDatesFor(
    DateTime.now(),
    cutoffHour: currentCartCutoff()?.hour,
  );

  /// The chosen date if it can still be chosen, else the earliest.
  DateTime _shownDate(OrderRules rules) {
    final dates = _deliveryDates(rules);
    final chosen = _chosenDate;
    return chosen != null && dates.contains(chosen) ? chosen : dates.first;
  }

  /// YYYY-MM-DD for the order; null for the earliest date, so the
  /// server picks it (as before dates could be chosen).
  String? _chosenDateIso() {
    final rules = _rules;
    if (rules == null || _chosenDate == null) return null;
    final dates = _deliveryDates(rules);
    final date = _shownDate(rules);
    if (date == dates.first) return null;
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  String _deliveryDateText(OrderRules rules) =>
      tr('{date} (morning)', {'date': _dateLabel(_shownDate(rules))});

  /// Delivery date choice: the earliest, or any later day the server
  /// allows (a calendar), on the morning run with the milk.
  Widget _buildDeliveryDate(OrderRules rules) {
    final dates = _deliveryDates(rules);
    final shown = _shownDate(rules);
    final isEarliest = shown == dates.first;
    final locked = sudhamrtamCart.isCheckoutRecoveryLocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(tr('Delivery Date')),
        Text(
          tr('Delivered in the morning, with the milk.'),
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 8),
        CartCutoffNotice(shopHour: rules.cutoffHourIst),
        Material(
          color: const Color(0xFFF5F8F0),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: const Key('delivery-date-pick'),
            borderRadius: BorderRadius.circular(12),
            onTap: locked || dates.length < 2
                ? null
                : () => _pickDeliveryDate(dates, shown),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.calendar_month_outlined, color: _brandGreen),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _dateLabel(shown),
                          key: const Key('delivery-date-shown'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          isEarliest
                              ? tr('Earliest delivery')
                              : tr('Your chosen date'),
                          style: const TextStyle(
                            color: Colors.black54,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (dates.length > 1)
                    Text(
                      tr('Change'),
                      style: TextStyle(
                        color: _brandGreen,
                        fontWeight: FontWeight.w600,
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

  Future<void> _pickDeliveryDate(List<DateTime> dates, DateTime shown) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: shown,
      firstDate: dates.first,
      lastDate: dates.last,
      helpText: tr('Delivery date (morning)'),
      confirmText: tr('Choose'),
    );
    if (picked == null || !mounted) return;
    setState(
      () => _chosenDate = DateTime(picked.year, picked.month, picked.day),
    );
  }

  @override
  void dispose() {
    _deliveryInstructionsController.dispose();
    _couponController.dispose();
    // Back to the default address's route prices in the Shop.
    unawaited(sudhamrtamCatalog.useRouteAddress(null));
    super.dispose();
  }

  Future<void> _loadSavedAddresses() async {
    if (!mounted) return;

    setState(() {
      _addressesLoading = true;
      _addressError = null;
    });

    try {
      final addresses = await _addressService.getAddressesByCustomerId(
        _customerId,
      );

      if (!mounted) return;

      String? selectedId;

      for (final address in addresses) {
        if (address.id == _selectedAddressId) {
          selectedId = address.id;
          break;
        }
      }

      if (selectedId == null) {
        for (final address in addresses) {
          if (address.isDefault) {
            selectedId = address.id;
            break;
          }
        }
      }

      if (selectedId == null && addresses.isNotEmpty) {
        selectedId = addresses.first.id;
      }

      setState(() {
        _savedAddresses = addresses;
        _selectedAddressId = selectedId;
        _addressesLoading = false;
      });
      _useRoutePrices();
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _addressError = error.toString();
        _addressesLoading = false;
      });
    }
  }

  Future<void> _addNewAddress() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (context) => AddressFormScreen()),
    );

    if (!mounted) return;

    await _loadSavedAddresses();

    if (!mounted) return;

    if (saved == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Delivery address saved successfully!')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _selectAddress(CustomerAddress address) {
    setState(() {
      _selectedAddressId = address.id;
    });
    _useRoutePrices();
  }

  /// Vegetables cost what they cost on the delivery address's route
  /// (owner decision 2026-12-21): the cart and the order follow it.
  void _useRoutePrices() =>
      unawaited(sudhamrtamCatalog.useRouteAddress(_selectedAddressId));

  /// Places (or safely retries) a local test order.
  ///
  /// The order and its ID come from [CheckoutOrderSession],
  /// so a retry never generates a new order ID.
  Future<void> _placeOrder() async {
    if (_isSubmitting) return;

    setState(() {
      _isSubmitting = true;
      _submissionError = null;
      _rejection = null;
    });

    try {
      final isDelivery = _fulfillmentMethod == FulfillmentMethod.delivery;

      final order = await _orderSession.resolveOrder(
        isRecoveryLocked: sudhamrtamCart.isCheckoutRecoveryLocked,
        prepare: () => OrderPreparationService.prepare(
          cart: sudhamrtamCart,
          fulfillmentMethod: _fulfillmentMethod,
          paymentMethod: _paymentMethod,
          deliveryAddress: isDelivery
              ? _selectedAddress?.formattedAddress
              : null,
          recipientName: isDelivery ? _selectedAddress?.recipientName : null,
          recipientPhone: isDelivery ? _selectedAddress?.phoneNumber : null,
          addressId: isDelivery ? _selectedAddress?.id : null,
          deliveryInstructions: isDelivery
              ? _deliveryInstructionsController.text
              : null,
          deliveryDate: isDelivery ? _chosenDateIso() : null,
          billing: isDelivery ? _billingAddress : null,
          couponCode: _couponsOffered ? _coupon?.code : null,
          couponTitle: _couponsOffered ? _coupon?.title : null,
          couponDiscountPaise: _couponsOffered ? _coupon?.discountPaise : null,
        ),
      );

      final saved = await _coordinator.submitPreparedOrder(
        order: order,
        cart: sudhamrtamCart,
      );

      _orderSession.markCompleted(saved.id);

      // This order took from the stock left: show what is left now.
      unawaited(sudhamrtamCatalog.refresh());

      if (!mounted) return;

      // Online orders are placed first, then paid.
      final paysOnline =
          _serverMode && saved.paymentMethod == OrderPaymentMethod.online;

      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (context) => paysOnline
              ? PaymentScreen(order: saved)
              : OrderDetailsScreen(order: saved),
        ),
      );
    } on OrderRejectedException catch (error) {
      if (!mounted) return;

      setState(() {
        _rejection = error;
        _submissionError = tr(error.message);
      });
    } on OrderApiException catch (error) {
      if (!mounted) return;

      setState(() {
        _submissionError = tr(error.message);
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _submissionError = error.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Widget _faultSimulationCard() {
    final labels = {
      CheckoutFault.none: tr('No failure'),
      CheckoutFault.afterPreparation: tr('Fail after preparing order'),
      CheckoutFault.afterOrderSaved: tr('Fail after saving order'),
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F0FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD0C7F5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.bug_report_outlined, color: Color(0xFF5B4B9A)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Debug: Simulate Failure'),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF5B4B9A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            tr(
              'Debug builds only. Fires once on the next order. Then force-close and reopen the app to test recovery.',
            ),
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final fault in CheckoutFault.values)
                ChoiceChip(
                  label: Text(labels[fault]!),
                  selected: _faultInjector.armed == fault,
                  onSelected: _isSubmitting
                      ? null
                      : (_) => setState(() => _faultInjector.armed = fault),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _submissionErrorCard(String error) {
    final isProtected = sudhamrtamCart.isCheckoutRecoveryLocked;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFFCCC7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, color: Color(0xFFB3261E)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Order could not be completed'),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFB3261E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(error, style: const TextStyle(fontSize: 13)),
          if (_rejection != null) ...[
            const SizedBox(height: 8),
            Text(
              tr(
                'This order cannot be placed as it is. Cancel it to review your cart; your products stay in the cart.',
              ),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('cancelRejectedOrder'),
              onPressed: _isSubmitting ? null : _cancelRejectedOrder,
              icon: const Icon(Icons.undo),
              label: Text(
                _rejection!.isComboChange
                    ? tr('Remove Combo and Review Cart')
                    : tr('Cancel Order and Review Cart'),
              ),
            ),
          ] else if (isProtected) ...[
            const SizedBox(height: 8),
            Text(
              tr(
                'Your cart is locked to protect this order. Tap Retry to finish it. The same order will be used.',
              ),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _optionCard({
    Key? key,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Card(
      key: key,
      color: selected ? const Color(0xFFF5F8F0) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? _brandGreen : Colors.black12,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: ListTile(
        onTap: onTap,
        leading: Icon(icon, color: _brandGreen),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle),
        trailing: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          color: selected ? _brandGreen : Colors.grey,
        ),
      ),
    );
  }

  Widget _buildAddressSelection() {
    if (_addressesLoading) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator(color: _brandGreen)),
        ),
      );
    }

    if (_addressError != null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Unable to load saved addresses.'),
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(_addressError!, style: const TextStyle(color: Colors.red)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _loadSavedAddresses,
                icon: const Icon(Icons.refresh),
                label: Text(tr('Retry')),
              ),
            ],
          ),
        ),
      );
    }

    if (_savedAddresses.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              const Icon(
                Icons.location_off_outlined,
                size: 48,
                color: _brandGreen,
              ),
              const SizedBox(height: 12),
              Text(
                tr('No saved delivery addresses'),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                tr('Add a delivery address to continue with home delivery.'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _addNewAddress,
                icon: const Icon(Icons.add_location_alt_outlined),
                label: Text(tr('Add New Address')),
                style: FilledButton.styleFrom(
                  backgroundColor: _brandGreen,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ..._savedAddresses.map((address) {
          final selected = address.id == _selectedAddressId;

          return Card(
            color: selected ? const Color(0xFFF5F8F0) : null,
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: selected ? _brandGreen : Colors.black12,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _selectAddress(address),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: selected ? _brandGreen : Colors.grey,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  tr(address.label),
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              if (address.isDefault) ...[
                                const SizedBox(width: 8),
                                Chip(
                                  label: Text(tr('Default')),
                                  backgroundColor: Color(0xFFEAF4DB),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            address.recipientName,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          Text(address.phoneNumber),
                          const SizedBox(height: 6),
                          Text(address.formattedAddress),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),

        const SizedBox(height: 8),

        OutlinedButton.icon(
          onPressed: _addNewAddress,
          icon: const Icon(Icons.add_location_alt_outlined),
          label: Text(tr('Add New Address')),
          style: OutlinedButton.styleFrom(
            foregroundColor: _brandGreen,
            side: const BorderSide(color: _brandGreen),
          ),
        ),
        const SizedBox(height: 12),
        _buildBillingChoice(),
      ],
    );
  }

  /// "Billing address same as delivery address", or another saved one.
  Widget _buildBillingChoice() {
    final others = [
      for (final a in _savedAddresses)
        if (a.id != _selectedAddressId) a,
    ];
    return Material(
      key: const Key('billing-choice'),
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            key: const Key('billing-same'),
            value: _billingSame,
            activeColor: _brandGreen,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(tr('Billing address same as delivery address')),
            onChanged: (on) => setState(() {
              _billingSame = on ?? true;
              if (!_billingSame &&
                  !others.any((a) => a.id == _billingAddressId)) {
                _billingAddressId = others.isEmpty
                    ? null
                    : others
                          .firstWhere(
                            (a) => a.isBilling,
                            orElse: () => others.first,
                          )
                          .id;
              }
            }),
          ),
          if (!_billingSame)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: others.isEmpty
                  ? Text(
                      tr('Add another address to bill this order to it.'),
                      style: TextStyle(color: Colors.black54),
                    )
                  : DropdownButtonFormField<String>(
                      key: const Key('billing-address'),
                      initialValue: _billingAddressId,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tr('Bill to'),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        for (final a in others)
                          DropdownMenuItem(
                            value: a.id,
                            child: Text(
                              '${tr(a.label)}: ${a.recipientName}, '
                              '${a.formattedAddress}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) => setState(() => _billingAddressId = id),
                    ),
            ),
        ],
      ),
    );
  }

  Widget _buildDeliveryInstructions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(tr('Delivery Instructions (Optional)')),
        TextField(
          controller: _deliveryInstructionsController,
          minLines: 2,
          maxLines: 3,
          maxLength: _maxInstructionLength,
          onChanged: (_) => setState(() {}),
          textCapitalization: TextCapitalization.sentences,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            hintText: tr(
              'E.g. Leave the milk at the main gate or call when you arrive.',
            ),
            prefixIcon: const Icon(
              Icons.edit_note_outlined,
              color: _brandGreen,
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: _brandGreen, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          tr(
            'These instructions apply only to this checkout preview. They are not saved to your delivery address.',
          ),
          style: TextStyle(color: Colors.black54, fontSize: 12),
        ),
      ],
    );
  }

  Widget _reviewRow({
    required String label,
    required String value,
    IconData? icon,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, color: _brandGreen, size: 21),
            const SizedBox(width: 10),
          ],
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.black54,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFinalCheckoutReview({
    required CustomerAddress? selectedAddress,
    required bool hasUnpricedProducts,
  }) {
    final isDelivery = _fulfillmentMethod == FulfillmentMethod.delivery;

    final instructions = _deliveryInstructionsController.text.trim();

    final fulfillmentText = isDelivery
        ? tr('Home Delivery')
        : tr('Store Pickup');

    final paymentText = _paymentText;

    final rules = _rules;

    final addressText = _addressesLoading
        ? tr('Loading saved addresses...')
        : _addressError != null
        ? tr('Unable to load delivery address')
        : selectedAddress == null
        ? tr('No delivery address selected')
        : '${selectedAddress.recipientName}\n'
              '${selectedAddress.phoneNumber}\n'
              '${selectedAddress.formattedAddress}';

    final subtotalText = hasUnpricedProducts
        ? tr('Pending pricing')
        : '₹${sudhamrtamCart.subtotal.toStringAsFixed(2)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(tr('Final Checkout Review')),

        Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE1EBCF)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.fact_check_outlined, color: _brandGreen),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tr('Review Your Checkout Details'),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),
                const Divider(),

                _reviewRow(
                  label: tr('Fulfillment'),
                  value: fulfillmentText,
                  icon: isDelivery
                      ? Icons.local_shipping_outlined
                      : Icons.storefront_outlined,
                ),

                if (isDelivery) ...[
                  const Divider(),

                  _reviewRow(
                    label: tr('Deliver To'),
                    value: addressText,
                    icon: Icons.location_on_outlined,
                  ),

                  const Divider(),

                  if (_serverMode && rules != null) ...[
                    _reviewRow(
                      label: tr('Delivery'),
                      value: _deliveryDateText(rules),
                      icon: Icons.event_outlined,
                    ),
                    const Divider(),
                  ],

                  _reviewRow(
                    label: tr('Instructions'),
                    value: instructions.isEmpty
                        ? tr('No special instructions')
                        : instructions,
                    icon: Icons.notes_outlined,
                  ),
                ],

                const Divider(),

                _reviewRow(
                  label: tr('Payment'),
                  value: paymentText,
                  icon: Icons.payments_outlined,
                ),

                const Divider(),

                _reviewRow(
                  label: tr('Products'),
                  value: '${sudhamrtamCart.uniqueItemCount}',
                  icon: Icons.shopping_bag_outlined,
                ),

                _reviewRow(
                  label: tr('Total Units'),
                  value: '${sudhamrtamCart.totalQuantity}',
                  icon: Icons.inventory_2_outlined,
                ),

                const Divider(),

                _reviewRow(
                  label: tr('Subtotal'),
                  value: subtotalText,
                  icon: Icons.currency_rupee,
                ),

                if (_shownCouponCode != null && !hasUnpricedProducts) ...[
                  _reviewRow(
                    label: tr('Coupon {code}', {'code': _shownCouponCode}),
                    value: '−₹${_couponRupees.toStringAsFixed(2)}',
                    icon: Icons.local_offer_outlined,
                  ),
                  _reviewRow(
                    label: tr('Total to pay'),
                    value:
                        '₹${(sudhamrtamCart.subtotal - _couponRupees).toStringAsFixed(2)}',
                    icon: Icons.payments_outlined,
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 8),

        Text(
          _serverMode
              ? tr('Pay in cash when your order is delivered.')
              : widget.enableTestOrders
              ? tr(
                  'Test mode: orders are saved on this phone only. No payment is taken.',
                )
              : tr(
                  'This summary is for review only. No order or payment will be created.',
                ),
          style: const TextStyle(color: Colors.black54, fontSize: 12),
        ),
      ],
    );
  }

  Widget _validationCard(List<String> errors) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFFD8A8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_outlined, color: Color(0xFFB26A00)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Checkout Requirements'),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF8A5200),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...errors.map(
            (error) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline,
                    size: 17,
                    color: Color(0xFFB26A00),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      error,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF8A5200),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _checkoutStatusCard({required bool isValid}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F8F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE1EBCF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline, color: _brandGreen),
              SizedBox(width: 8),
              Text(
                tr('Checkout Status'),
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            !isValid
                ? tr(
                    'Please review the checkout requirements above. Order placement is currently unavailable.',
                  )
                : _serverMode && _paysOnline
                ? tr(
                    'Ready to place your order. You pay online on the next screen.',
                  )
                : _serverMode && _paysOnMilkBill
                ? tr(
                    'Ready to place your order. It is sent to Sudhamrtam and added to your monthly milk bill.',
                  )
                : _serverMode
                ? tr(
                    'Ready to place your order. It is sent to Sudhamrtam and paid in cash on delivery.',
                  )
                : !widget.enableTestOrders
                ? tr(
                    'Initial checkout checks passed. Order placement remains disabled until the remaining business and payment requirements are verified.',
                  )
                : _paymentMethod != OrderPaymentMethod.cashOnDelivery
                ? tr(
                    'Online payment is not available yet. Choose Cash on Delivery / Pickup to place a test order.',
                  )
                : tr(
                    'Checks passed. You can place a test order. It is saved on this phone only and is not sent to Sudhamrtam.',
                  ),
          ),
        ],
      ),
    );
  }

  /// The line under Place Order.
  String get _footnote => _serverMode
      ? (_paysOnline
            ? tr(
                'Your order is sent to Sudhamrtam. You pay online on the next screen.',
              )
            : _paysOnMilkBill
            ? tr(
                'Your order is sent to Sudhamrtam. It goes on your monthly milk bill.',
              )
            : tr('Your order is sent to Sudhamrtam. Cash on Delivery.'))
      : widget.enableTestOrders
      ? tr(
          'Test order — saved on this phone only. Not sent to Sudhamrtam. No payment is taken.',
        )
      : tr('No order or payment will be created from this preview screen.');

  String get _paymentText => _paymentMethod == OrderPaymentMethod.online
      ? (_serverMode
            ? tr('Pay Online (UPI / Card / Net Banking)')
            : tr('Online Payment'))
      : _paysOnMilkBill
      ? tr('On your monthly milk bill')
      : _serverMode
      ? tr('Cash on Delivery')
      : tr('Cash on Delivery / Pickup');

  /// A numbered step on the left of the website checkout.
  Widget _wideStep(int number, String title, Widget child, {Key? key}) {
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE3EAD6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 13,
                backgroundColor: _brandGreen,
                child: Text(
                  '$number',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _summaryLine(String label, String value, {bool bold = false}) {
    final style = TextStyle(
      fontSize: bold ? 17 : 14,
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      color: bold ? const Color(0xFF2F4A14) : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 12),
          Text(value, style: style),
        ],
      ),
    );
  }

  /// "Deliver on", "Pay by", "To": what was chosen, short.
  Widget _summaryChoice(IconData icon, String text, {Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: _brandGreen),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _wideCheckout({
    required List<CartItem> items,
    required bool hasUnpricedProducts,
    required CustomerAddress? selectedAddress,
    required List<String> validationErrors,
    required List<({String message, String? action, VoidCallback? onAction})>
    serverRequirements,
    required bool canPlaceOrder,
    required String placeOrderLabel,
    required bool isRetry,
  }) {
    final padding = sitePagePadding(context, top: 24, bottom: 24);
    final isDelivery = _fulfillmentMethod == FulfillmentMethod.delivery;
    final rules = _rules;
    final count = sudhamrtamCart.totalQuantity;
    final itemsLabel = count == 1
        ? tr('1 item')
        : tr('{n} items', {'n': count});
    final fee = (rules?.deliveryFeePaise ?? 0) / 100;
    final subtotal = sudhamrtamCart.subtotal;

    String rupees(double amount) => '₹${amount.toStringAsFixed(2)}';

    Widget option({
      required Key key,
      required String title,
      required String subtitle,
      required IconData icon,
      required bool selected,
      required VoidCallback onTap,
    }) => Expanded(
      child: KeyedSubtree(
        key: key,
        child: _optionCard(
          title: title,
          subtitle: subtitle,
          icon: icon,
          selected: selected,
          onTap: onTap,
        ),
      ),
    );

    final left = ListView(
      key: const Key('checkout-wide-steps'),
      padding: EdgeInsets.only(top: padding.top, bottom: 24),
      children: [
        // Wraps onto two lines when the column is narrow.
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.end,
          alignment: WrapAlignment.spaceBetween,
          runSpacing: 4,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                Text(
                  tr('Review your order'),
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    '($itemsLabel)',
                    style: const TextStyle(color: Colors.black54, fontSize: 16),
                  ),
                ),
              ],
            ),
            Wrap(
              children: [
                TextButton.icon(
                  key: const Key('checkoutEditCart'),
                  onPressed: () => openTab(context, cartTab),
                  icon: const Icon(Icons.shopping_cart_outlined, size: 18),
                  label: Text(tr('Edit cart')),
                ),
                TextButton.icon(
                  key: const Key('checkoutContinueShopping'),
                  onPressed: () => openTab(context, shopTab),
                  icon: const Icon(Icons.storefront_outlined, size: 18),
                  label: Text(tr('Continue shopping')),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),

        // 1. Where.
        _wideStep(
          1,
          _serverMode ? tr('Delivery address') : tr('Delivery or pickup'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_serverMode) ...[
                Row(
                  children: [
                    option(
                      key: const Key('checkout-option-delivery'),
                      title: tr('Home Delivery'),
                      subtitle: tr('Deliver to your selected address'),
                      icon: Icons.local_shipping_outlined,
                      selected: isDelivery,
                      onTap: () {
                        setState(
                          () => _fulfillmentMethod = FulfillmentMethod.delivery,
                        );
                        _loadSavedAddresses();
                      },
                    ),
                    const SizedBox(width: 12),
                    option(
                      key: const Key('checkout-option-pickup'),
                      title: tr('Store Pickup'),
                      subtitle: tr('Collect your order from Sudhamrtam'),
                      icon: Icons.storefront_outlined,
                      selected: !isDelivery,
                      onTap: () => setState(
                        () => _fulfillmentMethod = FulfillmentMethod.pickup,
                      ),
                    ),
                  ],
                ),
                if (isDelivery) const SizedBox(height: 12),
              ],
              if (isDelivery) _buildAddressSelection(),
            ],
          ),
          key: const Key('checkout-step-address'),
        ),

        // 2. When, and anything for the delivery partner.
        if (isDelivery)
          _wideStep(
            2,
            tr('Delivery date and instructions'),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_serverMode && rules != null && rules.maxDaysAhead > 0) ...[
                  Expanded(child: _buildDeliveryDate(rules)),
                  const SizedBox(width: 20),
                ],
                Expanded(child: _buildDeliveryInstructions()),
              ],
            ),
            key: const Key('checkout-step-date'),
          ),

        // 3. How to pay.
        _wideStep(
          isDelivery ? 3 : 2,
          tr('Payment'),
          Row(
            children: [
              option(
                key: const Key('checkout-option-cod'),
                title: _serverMode
                    ? tr('Cash on Delivery')
                    : tr('Cash on Delivery / Pickup'),
                subtitle: tr('Pay when you receive your order'),
                icon: Icons.payments_outlined,
                selected: _paymentMethod == OrderPaymentMethod.cashOnDelivery,
                onTap: () => setState(
                  () => _paymentMethod = OrderPaymentMethod.cashOnDelivery,
                ),
              ),
              if (!_serverMode || _onlineOffered) ...[
                const SizedBox(width: 12),
                option(
                  key: const Key('checkout-option-online'),
                  title: _serverMode ? tr('Pay Online') : tr('Online Payment'),
                  subtitle: _serverMode
                      ? tr('UPI, cards and net banking (Cashfree)')
                      : tr('UPI, cards and other online options'),
                  icon: Icons.credit_card_outlined,
                  selected: _paymentMethod == OrderPaymentMethod.online,
                  onTap: () => setState(
                    () => _paymentMethod = OrderPaymentMethod.online,
                  ),
                ),
              ],
              if (_serverMode && _milkBillOffered) ...[
                const SizedBox(width: 12),
                option(
                  key: const Key('checkout-option-milk-bill'),
                  title: tr('Add to my milk bill'),
                  subtitle: tr('Nothing to pay at the door'),
                  icon: Icons.receipt_long_outlined,
                  selected: _paymentMethod == OrderPaymentMethod.monthlyBill,
                  onTap: () => setState(
                    () => _paymentMethod = OrderPaymentMethod.monthlyBill,
                  ),
                ),
              ],
            ],
          ),
          key: const Key('checkout-step-payment'),
        ),

        // 4. What.
        _wideStep(
          isDelivery ? 4 : 3,
          tr('Your items'),
          Column(
            children: [
              for (final item in items)
                Padding(
                  key: Key('checkout-item-${item.product.id}'),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 52,
                        child: ProductImage(
                          productId: item.product.id,
                          icon: item.product.icon,
                          iconSize: 30,
                          borderRadius: 8,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.product.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${item.quantity} × ${item.product.unit}',
                              style: const TextStyle(color: Colors.black54),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        item.product.price.isFinite && item.product.price > 0
                            ? rupees(item.totalPrice)
                            : tr('Pending'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          key: const Key('checkout-step-items'),
        ),
      ],
    );

    final addressText = !isDelivery
        ? tr('Store pickup')
        : _addressesLoading
        ? tr('Loading saved addresses...')
        : selectedAddress == null
        ? tr('No delivery address selected')
        : '${selectedAddress.recipientName}, '
              '${selectedAddress.formattedAddress}';

    final summary = Container(
      key: const Key('checkout-wide-summary'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE3EAD6)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Order summary'),
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          _summaryLine(
            tr('Items ({items})', {'items': itemsLabel}),
            hasUnpricedProducts ? tr('Pending') : rupees(subtotal),
          ),
          if (_shownCouponCode != null && !hasUnpricedProducts)
            _summaryLine(
              tr('Coupon {code}', {'code': _shownCouponCode}),
              '−${rupees(_couponRupees)}',
            ),
          if (_serverMode && rules != null)
            _summaryLine(tr('Delivery'), fee == 0 ? tr('Free') : rupees(fee)),
          const Divider(height: 18),
          _summaryLine(
            tr('Order total'),
            hasUnpricedProducts
                ? tr('Pending')
                : rupees(subtotal - _couponRupees + fee),
            bold: true,
          ),
          if (_couponsOffered || _shownCouponCode != null) ...[
            const SizedBox(height: 12),
            _buildCouponBox(isRetry: isRetry),
          ],
          const SizedBox(height: 10),
          if (isDelivery && _serverMode && rules != null)
            _summaryChoice(
              Icons.event_outlined,
              tr('Delivery: {date}', {'date': _deliveryDateText(rules)}),
            ),
          _summaryChoice(
            isDelivery ? Icons.location_on_outlined : Icons.storefront_outlined,
            addressText,
            key: const Key('checkout-summary-address'),
          ),
          _summaryChoice(Icons.payments_outlined, _paymentText),
          if (validationErrors.isNotEmpty) ...[
            const SizedBox(height: 12),
            _validationCard(validationErrors),
          ],
          if (serverRequirements.isNotEmpty) ...[
            const SizedBox(height: 12),
            _serverRequirementsCard(serverRequirements),
          ],
          if (_showFaultSimulation) ...[
            const SizedBox(height: 12),
            _faultSimulationCard(),
          ],
          if (_submissionError != null) ...[
            const SizedBox(height: 12),
            _submissionErrorCard(_submissionError!),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('checkout-place-order'),
            onPressed: canPlaceOrder ? _placeOrder : null,
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    !_ordersEnabled
                        ? Icons.lock_outline
                        : isRetry
                        ? Icons.refresh
                        : Icons.check_circle_outline,
                  ),
            label: Text(placeOrderLabel),
            style: FilledButton.styleFrom(
              backgroundColor: _brandGreen,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(50),
              shape: const StadiumBorder(),
              textStyle: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _footnote,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.black54, fontSize: 12),
          ),
        ],
      ),
    );

    return ColoredBox(
      color: const Color(0xFFF7F9F3),
      child: Padding(
        padding: EdgeInsets.only(left: padding.left, right: padding.right),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 24),
            SizedBox(
              width: 360,
              child: SingleChildScrollView(
                padding: EdgeInsets.only(top: padding.top + 52, bottom: 24),
                child: summary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PageAppBar(title: Text(tr('Checkout'))),
      body: AnimatedBuilder(
        animation: sudhamrtamCart,
        builder: (context, child) {
          final items = sudhamrtamCart.items;

          if (!sudhamrtamCart.isInitialized || sudhamrtamCart.isLoading) {
            return const Center(
              child: CircularProgressIndicator(color: _brandGreen),
            );
          }

          if (items.isEmpty) {
            return Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.shopping_cart_outlined,
                      size: 64,
                      color: _brandGreen,
                    ),
                    SizedBox(height: 16),
                    Text(
                      tr('Your cart is empty'),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      tr('Please add products before checkout.'),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            );
          }

          final hasUnpricedProducts = items.any(
            (item) => !item.product.price.isFinite || item.product.price <= 0,
          );

          final selectedAddress = _selectedAddress;

          final deliveryAddressForValidation =
              _addressesLoading || _addressError != null
              ? null
              : selectedAddress?.formattedAddress;

          final validation = CheckoutValidator.validate(
            cart: sudhamrtamCart,
            fulfillmentMethod: _fulfillmentMethod,
            paymentMethod: _paymentMethod,
            deliveryAddress: deliveryAddressForValidation,
          );

          final serverRequirements = _serverRequirements(selectedAddress);

          final checkoutReady =
              validation.isValid &&
              serverRequirements.isEmpty &&
              (_fulfillmentMethod == FulfillmentMethod.pickup ||
                  (!_addressesLoading &&
                      _addressError == null &&
                      selectedAddress != null));

          // A retry resubmits the original durable order,
          // so the current on-screen selections do not apply.
          final isRetry = sudhamrtamCart.isCheckoutRecoveryLocked;
          _keepCouponCurrent(isRetry);

          final canPlaceOrder =
              _ordersEnabled &&
              !_isSubmitting &&
              _rejection == null &&
              !_couponBusy &&
              (!_serverMode || _signedIn) &&
              (isRetry ||
                  (checkoutReady &&
                      !sudhamrtamCart.isCheckoutLocked &&
                      (_paymentMethod == OrderPaymentMethod.cashOnDelivery ||
                          _paysOnline ||
                          _paysOnMilkBill)));

          final placeOrderLabel = !_ordersEnabled
              ? tr('Ordering unavailable in this version')
              : _serverMode
              ? (_isSubmitting
                    ? tr('Placing Order...')
                    : isRetry
                    ? tr('Retry Order')
                    : _paysOnline
                    ? tr('Place Order & Pay')
                    : tr('Place Order'))
              : _isSubmitting
              ? tr('Placing Test Order...')
              : isRetry
              ? tr('Retry Test Order')
              : tr('Place Test Order');

          // A website (owner, 2026-11-24): two columns, the order
          // box with Place Order always in view.
          if (isWideSite(context)) {
            return _wideCheckout(
              items: items,
              hasUnpricedProducts: hasUnpricedProducts,
              selectedAddress: selectedAddress,
              validationErrors: validation.isValid
                  ? const []
                  : validation.errors,
              serverRequirements: isRetry ? const [] : serverRequirements,
              canPlaceOrder: canPlaceOrder,
              placeOrderLabel: placeOrderLabel,
              isRetry: isRetry,
            );
          }

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                tr('Review Your Order'),
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                tr('Please review your products and preferences.'),
                style: TextStyle(color: Colors.black54),
              ),
              const SizedBox(height: 12),
              // Shortcuts (owner request 2026-11-15): change the cart,
              // or add more products first.
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('checkoutEditCart'),
                    onPressed: () => openTab(context, cartTab),
                    icon: const Icon(Icons.shopping_cart_outlined),
                    label: Text(tr('Edit cart')),
                  ),
                  OutlinedButton.icon(
                    key: const Key('checkoutContinueShopping'),
                    onPressed: () => openTab(context, shopTab),
                    icon: const Icon(Icons.storefront_outlined),
                    label: Text(tr('Continue shopping')),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              _sectionTitle(tr('Order Summary')),

              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      ...items.map(
                        (item) => Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Row(
                            children: [
                              Icon(
                                item.product.icon,
                                color: _brandGreen,
                                size: 32,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.product.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${item.quantity} × '
                                      '${item.product.unit}',
                                      style: const TextStyle(
                                        color: Colors.black54,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                item.product.price.isFinite &&
                                        item.product.price > 0
                                    ? '₹${item.totalPrice.toStringAsFixed(2)}'
                                    : tr('Pending'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            tr('Total Products'),
                            style: TextStyle(color: Colors.black54),
                          ),
                          Text('${sudhamrtamCart.uniqueItemCount}'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            tr('Total Units'),
                            style: TextStyle(color: Colors.black54),
                          ),
                          Text('${sudhamrtamCart.totalQuantity}'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            tr('Product Subtotal'),
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            hasUnpricedProducts
                                ? tr('Pending pricing')
                                : '₹${sudhamrtamCart.subtotal.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: _brandGreen,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 24),
              _sectionTitle(
                _serverMode ? tr('Delivery') : tr('Delivery or Pickup'),
              ),

              _optionCard(
                title: tr('Home Delivery'),
                subtitle: tr('Deliver to your selected address'),
                icon: Icons.local_shipping_outlined,
                selected: _fulfillmentMethod == FulfillmentMethod.delivery,
                onTap: () {
                  setState(() {
                    _fulfillmentMethod = FulfillmentMethod.delivery;
                  });
                  _loadSavedAddresses();
                },
              ),

              // Delivery only at launch (owner decision).
              if (!_serverMode)
                _optionCard(
                  title: tr('Store Pickup'),
                  subtitle: tr('Collect your order from Sudhamrtam'),
                  icon: Icons.storefront_outlined,
                  selected: _fulfillmentMethod == FulfillmentMethod.pickup,
                  onTap: () {
                    setState(() {
                      _fulfillmentMethod = FulfillmentMethod.pickup;
                    });
                  },
                ),

              if (_fulfillmentMethod == FulfillmentMethod.delivery) ...[
                const SizedBox(height: 20),
                _sectionTitle(tr('Select Delivery Address')),
                _buildAddressSelection(),

                if (_serverMode &&
                    _rules != null &&
                    _rules!.maxDaysAhead > 0) ...[
                  const SizedBox(height: 24),
                  _buildDeliveryDate(_rules!),
                ],

                const SizedBox(height: 24),
                _buildDeliveryInstructions(),
              ],

              const SizedBox(height: 24),
              _sectionTitle(tr('Payment Method')),

              _optionCard(
                title: _serverMode
                    ? tr('Cash on Delivery')
                    : tr('Cash on Delivery / Pickup'),
                subtitle: tr('Pay when you receive your order'),
                icon: Icons.payments_outlined,
                selected: _paymentMethod == OrderPaymentMethod.cashOnDelivery,
                onTap: () {
                  setState(() {
                    _paymentMethod = OrderPaymentMethod.cashOnDelivery;
                  });
                },
              ),

              // Online payment: offered when the server takes it
              // (Cashfree); local test orders keep the old option.
              if (!_serverMode || _onlineOffered)
                _optionCard(
                  title: _serverMode ? tr('Pay Online') : tr('Online Payment'),
                  subtitle: _serverMode
                      ? tr('UPI, cards and net banking (Cashfree)')
                      : tr('UPI, cards and other online options'),
                  icon: Icons.credit_card_outlined,
                  selected: _paymentMethod == OrderPaymentMethod.online,
                  onTap: () {
                    setState(() {
                      _paymentMethod = OrderPaymentMethod.online;
                    });
                  },
                ),

              // Subscribers: on the monthly milk bill (2026-12-31).
              if (_serverMode && _milkBillOffered)
                _optionCard(
                  key: const Key('checkout-option-milk-bill'),
                  title: tr('Add to my milk bill'),
                  subtitle: tr(
                    'Nothing to pay at the door. It comes on your monthly milk bill.',
                  ),
                  icon: Icons.receipt_long_outlined,
                  selected: _paymentMethod == OrderPaymentMethod.monthlyBill,
                  onTap: () {
                    setState(() {
                      _paymentMethod = OrderPaymentMethod.monthlyBill;
                    });
                  },
                ),

              const SizedBox(height: 24),

              // Discount coupon (owner request 2026-12-03).
              if (_couponsOffered || _shownCouponCode != null) ...[
                _sectionTitle(tr('Coupon')),
                _buildCouponBox(isRetry: isRetry),
                const SizedBox(height: 24),
              ],

              // New read-only checkout summary.
              _buildFinalCheckoutReview(
                selectedAddress: selectedAddress,
                hasUnpricedProducts: hasUnpricedProducts,
              ),

              const SizedBox(height: 24),

              if (!validation.isValid) ...[
                _validationCard(validation.errors),
                const SizedBox(height: 24),
              ],

              if (serverRequirements.isNotEmpty && !isRetry) ...[
                _serverRequirementsCard(serverRequirements),
                const SizedBox(height: 24),
              ],

              _checkoutStatusCard(isValid: checkoutReady),

              const SizedBox(height: 24),

              if (_showFaultSimulation) ...[
                _faultSimulationCard(),
                const SizedBox(height: 24),
              ],

              if (_submissionError != null) ...[
                _submissionErrorCard(_submissionError!),
                const SizedBox(height: 24),
              ],

              FilledButton.icon(
                onPressed: canPlaceOrder ? _placeOrder : null,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        !_ordersEnabled
                            ? Icons.lock_outline
                            : isRetry
                            ? Icons.refresh
                            : Icons.check_circle_outline,
                      ),
                label: Text(placeOrderLabel),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),

              const SizedBox(height: 12),

              Text(
                _footnote,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),

              const SizedBox(height: 24),
            ],
          );
        },
      ),
    );
  }
}
