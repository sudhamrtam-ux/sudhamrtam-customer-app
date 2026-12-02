# Durable checkout

Moved word for word from CLAUDE.md on 2 Dec 2026 to keep CLAUDE.md short. Keep this file up to date when the code changes.

Checkout is designed to be crash-safe. An order is identified by a stable preassigned ID, and the cart is only cleared once the saved order is proven to match the original snapshot.
1. `CartManager.beginCheckoutCartLock()` blocks cart mutations and drains queued SQLite saves. Cart persistence is an atomic full-snapshot replace (`CartDatabaseService`).
2. `AtomicCheckoutPreparationService` writes a `pending_order_submissions` row and a `checkout_reconciliations` snapshot in one transaction.
3. `OrderSubmissionService` saves the order (`OrderDatabaseService`). On retry it reuses the same ID, and an existing order must pass `OrderSnapshotEquivalence` (matching ID alone is not enough; status is excluded).
4. `CheckoutReconciliationService` clears the persisted cart and marks reconciliation complete in one transaction, then the in-memory `CartManager` is refreshed separately.
5. `PendingOrderSubmissionService.completeReconciledSubmission()` deletes the pending row only if the order exists and reconciliation is complete.

`DurableCheckoutCoordinator` (`lib/features/checkout/`) orchestrates these stages. Its doc comment lists the 10 steps. `CheckoutStartupRecoveryService` is the read-only inspector of this state. `CheckoutRecoveryExecutor` acts on it at startup. Any inconsistency yields a `blocked` status and leaves the cart untouched instead of auto-repairing it.

Invariants to preserve: never generate a new order ID on retry; never clear the cart without a matching reconciliation snapshot; unresolved checkouts keep the cart recovery lock held. These are signed off in `docs/CHECKOUT_SAFETY_SIGNOFF.md`.

- `CheckoutScreen` gets the order to submit from `CheckoutOrderSession` (durable pending order first, then the in-session order while recovery-locked, else a fresh one).
- An order prepared but never saved shows the **Unfinished Order** screen at startup. The customer picks Finish (`CheckoutRecoveryExecutor.finishAwaitingSubmission`) or Cancel (`cancelAwaitingSubmission`, which keeps the cart).
- **Where orders go:** `OrderDestination` (`lib/features/checkout/order_destination.dart`), set by main(). With a server, `OrderSubmissionService`'s default `saveOrder` sends `PUT /v1/orders/{id}` first (`OrderApiClient`, idempotent) and saves on the phone only after the server accepted it; retries reuse the same ID and request body (built only from the order snapshot). `CustomerOrder.addressId` (v11, omitted from `toMap()` when null) tells the server which saved address. `cancelAwaitingSubmission` asks the server first: an order the server has is finished, not cancelled; if the server can't be reached nothing is cancelled. `OrderRejectedException` (400/409/422, e.g. `PRICE_CHANGED`) means retrying can't help: checkout offers "Cancel Order and Review Cart". `OrderApiException` means retry later.
- **Place Order:** with a server (`CheckoutScreen.sendsToServer`), enabled in every build for signed-in customers: delivery only, Cash on Delivery, or online with Cashfree when the server's order rules offer it (`offersOnlinePayment`; `PaymentLauncher` / `PaymentScreen` in `lib/features/payment/`, and only the server's check marks it paid), address must have a delivery area and a map location, ₹200 minimum and 9 PM cut-off from `GET /v1/order-rules` (owner rules, kept in the backend). Without a server, local test orders only in debug builds (`enableTestOrders` defaults to `kDebugMode`); release builds without `API_BASE_URL` still cannot order. Debug builds also show a one-shot failure simulator (`CheckoutFaultInjector`) for device recovery tests.
