# Architecture notes

Moved word for word from CLAUDE.md on 2 Dec 2026 to keep CLAUDE.md short. Keep this file up to date when the code changes.

## Startup gating (`lib/main.dart`, `lib/app/`)

`main()` runs `CheckoutStartupController.start()` **before** `runApp`. It first runs `CheckoutRecoveryExecutor.recoverAtStartup` and only initializes the global cart (`sudhamrtamCart.initialize`) if recovery returns `canContinueNormalStartup`. If recovery is blocked, a restricted `SudhamrtamRecoveryApp` shows `CheckoutRecoveryGateScreen` (retry only) and the normal `CustomerShell` stays unreachable. Cart initialization must never happen before recovery succeeds.

Global singletons live in `lib/app/sudhamrtam_app.dart`: `sudhamrtamCart` (`CartManager`) and `sudhamrtamMilkSubscriptions`. Both are `ChangeNotifier`s that screens listen to directly. There is no state-management package.

## Single SQLite database (`lib/database/milk_database_service.dart`)

Despite the name, `MilkDatabaseService.instance` owns the **one** app database (`sudhamrtam_milk.db`) for all tables: subscriptions, cart, orders, profiles/addresses, pending submissions, checkout reconciliations. Schema is versioned (currently **v26**: v22 any subscription product, v23 billing address, v24 plan approval note, v25 more milk waiting for approval, v26 a discount coupon on orders; the version history is in the class doc comment).
- New installs: `_createTables`. Upgrades: `_upgradeDatabase` with cumulative `if (oldVersion < N)` blocks that must never drop customer data.
- A schema change means bumping `databaseVersion`, adding to both create and upgrade paths, and adding tests (see `sqlite_v8_order_recipient_test.dart` for a self-contained example; older v5–v7 tests depend on fixture DBs under `D:\Sudhamrtam\backups\`).
- `CustomerOrder.toMap()` omits recipient keys when null, because durable pending payloads are compared byte-for-byte. Keep new optional order fields backward-compatible the same way.
- Other `*DatabaseService` / `*Service` classes are thin singletons that call `MilkDatabaseService.instance.database`.

## UI

Feature folders live under `lib/features/` (home, shop, milk_plan, cart, checkout, orders, account, shell, plus server-only messages, milk_bills, payment, feedback, support). Each server feature has a client in `lib/services/` that is null/unused without `API_BASE_URL`. `CustomerShell` switches tab bodies by `_selectedIndex`. Products come from `CatalogRepository` (`lib/models/catalog_repository.dart`): the cached `/v1/catalog` response, with the static `ProductCatalog` as offline fallback. Every customer gets the same price in every area (owner decision; there is no area picker), except vegetables, which can cost more or less on a delivery route (2026-12-21): `CatalogRepository.routePriceLoader` (`RoutePriceClient`, `/v1/me/route-prices`) lays those prices over the main ones, for the default address and, in checkout, for the chosen delivery address. Product IDs are persisted in cart and order rows, so they must stay stable. Theme: `lib/core/theme/app_theme.dart` (Material 3, seeded from `#82B440`).

## Stock left (owner request 2026-12-02)

The owner types how many are left in the staff app (backend migration 0076). `/v1/catalog` sends `stock_left` (`CatalogProductData.stockLeft` → `Product.stockLeft`, null = not counted) and `is_available` false at 0. The shop card shows "Only N left" (`stock-left-<id>`) and "Out of stock" (unavailable products stay visible, faded); the product page shows `details-stock-left` / `details-out-of-stock`. `maxQuantity` = stock left, so the cart takes no more (the server also refuses with `NOT_ENOUGH_STOCK`). Test: "With a server" in `test/shop_screen_test.dart`.
