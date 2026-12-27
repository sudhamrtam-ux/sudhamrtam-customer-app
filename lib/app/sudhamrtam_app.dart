import 'dart:async';

import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../core/widgets/page_app_bar.dart';
import '../features/messages/message_inbox.dart';
import '../features/messages/messages_screen.dart';
import '../features/milk_bills/milk_bills_screen.dart';
import '../features/milk_bills/spoiled_milk.dart';
import '../features/orders/order_history_screen.dart';
import '../features/account/account_screen.dart';
import '../features/account/profile_photo.dart';
import '../features/shell/customer_shell.dart';
import '../models/cart_manager.dart';
import '../models/catalog_repository.dart';
import '../models/combo_offer.dart';
import '../models/milk_subscription_manager.dart';
import '../models/subscription_products.dart';
import '../services/account_sync_service.dart';
import '../services/api_phone_auth_gateway.dart';
import '../services/catalog_api_client.dart';
import '../services/feedback_api_client.dart';
import '../services/intro_offer_client.dart';
import '../services/milk_tomorrow_client.dart';
import '../services/reminder_api_client.dart';
import '../services/returns_api_client.dart';
import '../services/support_api_client.dart';
import '../services/milk_bill_api_client.dart';
import '../services/milk_plan_sync_service.dart';
import '../services/phone_auth_service.dart';
import '../features/support/support_conversation_screen.dart';
import '../services/push_notifications.dart';
import '../core/language_switch.dart';
import '../core/lang.dart';

/// Phone login, or null when this build has no server
/// (API_BASE_URL) or the saved login could not be read. The app
/// still works; sign-in shows as unavailable. Set by main().
PhoneAuthGateway? sudhamrtamAuth;

/// The phone's profile and saved addresses, synced with the
/// signed-in account when there is a server. Set by main().
AccountSyncService sudhamrtamAccount = AccountSyncService.localOnly();

/// Uses the server only when the build sets API_BASE_URL.
final CatalogRepository sudhamrtamCatalog = CatalogRepository(
  api: CatalogApiClient.fromEnvironment(),
);

/// Today's combo offers (empty without a server).
final ComboRepository sudhamrtamCombos = ComboRepository(
  load: apiBaseUrl.isEmpty
      ? null
      : ComboApiClient(baseUrl: apiBaseUrl).fetchCombos,
);

/// What customers can subscribe to (owner request 2026-11-25): the
/// two milks until the server's list arrives, and without a server.
final SubscriptionProducts sudhamrtamSubscriptionProducts =
    SubscriptionProducts(
      load: apiBaseUrl.isEmpty ? null : subscriptionProductsLoader(apiBaseUrl),
      productName: (id) => sudhamrtamCatalog.productById(id)?.name,
    );

/// Products from the catalog; combo lines from the combos.
final CartManager sudhamrtamCart = CartManager(
  productLookup: (id) => isComboProductId(id)
      ? sudhamrtamCombos.productById(id)
      : sudhamrtamCatalog.productById(id),
);

bool _catalogLinkedToCart = false;
bool _milkPlansRestored = false;

/// Loads local catalog data, then the cart and saved milk plans. Runs only after
/// checkout recovery has succeeded (see CheckoutStartupController).
///
/// Startup itself never uses the network. Afterwards, a fresh
/// catalog is fetched in the background (when a server is
/// configured) and cart prices follow it.
Future<void> initializeCatalogAndCart() async {
  await sudhamrtamCatalog.initialize();
  await sudhamrtamCart.initialize();

  if (!_catalogLinkedToCart) {
    _catalogLinkedToCart = true;
    sudhamrtamCatalog.addListener(sudhamrtamCart.refreshProducts);
    sudhamrtamCombos.addListener(sudhamrtamCart.refreshProducts);
  }

  // Milk plans saved on this phone. A failure here must not stop
  // the app; the plans stay in the database.
  if (!_milkPlansRestored) {
    _milkPlansRestored = true;
    try {
      final skipped = await sudhamrtamMilkSubscriptions
          .restoreSavedSubscriptions();
      if (skipped > 0) debugPrint('Skipped $skipped invalid milk plan(s).');
    } catch (error) {
      debugPrint('Milk plans could not be loaded: $error');
    }
  }

  unawaited(sudhamrtamCatalog.refresh());
  unawaited(sudhamrtamCombos.refresh());
  unawaited(sudhamrtamSubscriptionProducts.refresh());
}

/// Monthly milk bills, or null when this build has no server.
/// Set by main().
MilkBillApiClient? sudhamrtamMilkBills;

/// Customer feedback, or null when this build has no server.
/// Set by main().
FeedbackApiClient? sudhamrtamFeedback;

/// Track order, returns and replacements, or null when this build has
/// no server. Set by main().
ReturnsApiClient? sudhamrtamReturns;

/// The introductory milk offer for this customer, or null when this
/// build has no server. Set by main().
IntroOfferStore? sudhamrtamIntroOffer;

/// Tomorrow's milk (skip, one-day quantity), or null when this build
/// has no server. Set by main().
MilkTomorrowClient? sudhamrtamMilkTomorrow;

/// The evening reminder switch, or null when this build has no
/// server. Set by main().
ReminderApiClient? sudhamrtamReminders;

/// Help & Support queries, or null when this build has no server.
/// Set by main().
SupportApiClient? sudhamrtamSupport;

/// Messages from Sudhamrtam (the bell), or null when this build has
/// no server. Set by main().
MessageInbox? sudhamrtamMessages;

/// Phone notifications; null without a server or Firebase.
PushNotifications? sudhamrtamPush;

/// For opening pages and showing notes from outside a page (a tapped
/// notification).
final sudhamrtamNavigatorKey = GlobalKey<NavigatorState>();
final sudhamrtamMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// The signed-in customer's profile photo; null without a server.
ProfilePhoto? sudhamrtamProfilePhoto;

final MilkSubscriptionManager sudhamrtamMilkSubscriptions =
    MilkSubscriptionManager(products: sudhamrtamSubscriptionProducts);

/// Keeps milk plans in step with the signed-in account. Local-only
/// until main() sets it up for a build with a server.
MilkPlanSyncService sudhamrtamMilkSync = MilkPlanSyncService(
  manager: sudhamrtamMilkSubscriptions,
);

class SudhamrtamApp extends StatefulWidget {
  const SudhamrtamApp({super.key});

  @override
  State<SudhamrtamApp> createState() => _SudhamrtamAppState();
}

class _SudhamrtamAppState extends State<SudhamrtamApp> {
  final List<StreamSubscription<Object?>> _subscriptions = [];

  @override
  void initState() {
    super.initState();
    final push = sudhamrtamPush;
    if (push == null) return;
    _subscriptions
      ..add(push.taps.listen(_open))
      ..add(push.arrivals.listen(_arrived));
    // The notification that opened the app from closed.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final tap = await push.initialTap();
      if (tap != null) _open(tap);
    });
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }

  /// A tapped notification: the message opens in Messages.
  void _open(PushTap tap) {
    final inbox = sudhamrtamMessages;
    final navigator = sudhamrtamNavigatorKey.currentState;
    // Sudhamrtam replied to a help request: open that conversation.
    final queryId = tap.id;
    if (tap.type == 'support_reply' && queryId != null && navigator != null) {
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => SupportConversationScreen(queryId: queryId),
        ),
      );
      return;
    }
    // The 8 PM reminder: Home, where Tomorrow can be changed.
    if (tap.type == 'tomorrow' && navigator != null) {
      homeRequests.value++;
      navigator.popUntil((route) => route.isFirst);
      return;
    }
    // A new subscription approved or not (owner decision 2026-11-28):
    // the latest plans, on Subscriptions.
    if (tap.type == 'plan' && navigator != null) {
      unawaited(sudhamrtamMilkSync.refresh(force: true));
      navigator.popUntil((route) => route.isFirst);
      tabRequests.value = 2;
      return;
    }
    // Part of an order comes later, or items were cancelled
    // (2026-12-09): My Orders, read again from the server.
    if (tap.type == 'order' && navigator != null) {
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => OrderHistoryScreen()),
      );
      return;
    }
    // Spoiled milk checked (2026-12-18): the reports and their answers.
    if (tap.type == 'milk_claim' && navigator != null) {
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const SpoiledMilkScreen()),
      );
      return;
    }
    // A number was added to the account (2026-12-19): the list of them.
    if (tap.type == 'login_number' && navigator != null) {
      if (sudhamrtamAuth case final ApiPhoneAuthGateway gateway
          when gateway.currentUser != null) {
        openLoginNumbers(navigator, gateway);
      }
      return;
    }
    // A bill is ready or due: open the milk bills.
    if (tap.type == 'bill' && navigator != null) {
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const MilkBillsScreen()),
      );
      return;
    }
    if (tap.type != 'message' || inbox == null || navigator == null) return;
    unawaited(inbox.refresh());
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => MessagesScreen(inbox: inbox)),
    );
  }

  /// Arrived while the app is open: the bell updates and a note shows.
  void _arrived(PushArrival arrival) {
    // "Milk delivered" (or why not), or a bill: a note while the app
    // is open; a bill can be opened from it.
    // An answer to a new subscription: the plans update at once.
    if (arrival.tap.type == 'plan') {
      unawaited(sudhamrtamMilkSync.refresh(force: true));
    }
    if (arrival.tap.type == 'delivery' ||
        arrival.tap.type == 'plan' ||
        arrival.tap.type == 'bill' ||
        arrival.tap.type == 'milk_claim' ||
        arrival.tap.type == 'login_number' ||
        arrival.tap.type == 'order' ||
        arrival.tap.type == 'tomorrow' ||
        arrival.tap.type == 'support_reply') {
      sudhamrtamMessengerKey.currentState?.showSnackBar(
        SnackBar(
          // Flutter keeps a bar with a button until it is tapped;
          // these close by themselves (2026-12-02).
          persist: false,
          content: Text(
            [arrival.title, arrival.body].whereType<String>().join('\n'),
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          action: arrival.tap.type != 'delivery'
              ? SnackBarAction(
                  label: tr('Open'),
                  onPressed: () => _open(arrival.tap),
                )
              : null,
        ),
      );
      return;
    }
    if (arrival.tap.type != 'message') return;
    unawaited(sudhamrtamMessages?.refresh());
    sudhamrtamMessengerKey.currentState?.showSnackBar(
      SnackBar(
        // Flutter keeps a bar with a button until it is tapped;
        // these close by themselves (2026-12-02).
        persist: false,
        content: Text(
          arrival.title == null
              ? tr('New message from Sudhamrtam')
              : tr('New message: {title}', {'title': arrival.title}),
        ),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: tr('Open'),
          onPressed: () => _open(arrival.tap),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LanguageRebuild(
      child: MaterialApp(
        title: tr('Sudhamrtam'),
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        navigatorKey: sudhamrtamNavigatorKey,
        scaffoldMessengerKey: sudhamrtamMessengerKey,
        home: const CustomerShell(),
      ),
    );
  }
}
