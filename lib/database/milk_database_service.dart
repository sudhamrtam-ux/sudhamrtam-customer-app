import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

/// Local SQLite database service for Sudhamrtam.
///
/// Version 1: Milk subscriptions and shift schedules.
/// Version 2: Shopping cart.
/// Version 3: Customer orders and order items.
/// Version 4: Customer profiles and saved addresses.
/// Version 5: Optional GPS coordinates for delivery addresses.
/// Version 6: Durable pending order submissions.
/// Version 7: Checkout reconciliation tracking.
/// Version 8: Delivery recipient name and phone on orders.
/// Version 9: Server catalog cache and app settings.
/// Version 10: Delivery area on saved addresses.
/// Version 11: Saved address ID on orders.
/// Version 12: Early morning delivery shift on milk plan schedules.
/// Version 13: When a milk plan was cancelled.
/// Version 14: A paused plan's return date (vacation).
/// Version 15: A plan's approval and reject reason (from the server).
/// Version 16: Society, block/tower, flat and independent house on
/// addresses.
/// Version 17: 750 ml milk quantities (schedules table rebuilt).
/// Version 18: Vacation days on milk plans.
/// Version 19: A delivery note on addresses.
/// Version 20: The delivery date a customer chose for an order.
/// Version 21: Short order numbers from the server (SUD0000001).
/// Version 22: Any subscription product, in ml or whole packs (owner
/// request 2026-11-25): the milk-only checks are gone; the server
/// checks each product's quantities.
/// Version 25: More milk asked for and waiting for approval, and why
/// a request was not approved (owner decision 2026-12-02).
/// Version 26: A discount coupon on orders (owner request 2026-12-03).
/// Version 27: Vacation days after which alternate days start again
/// (owner decision 2026-12-21).
/// Version 28: Orders paid with the monthly milk bill (owner decisions
/// 2026-12-31): payment method 'monthlyBill' (orders table rebuilt).
class MilkDatabaseService {
  MilkDatabaseService._();
  static const String checkoutReconciliationsTable = 'checkout_reconciliations';
  static final MilkDatabaseService instance = MilkDatabaseService._();
  static const String databaseName = 'sudhamrtam_milk.db';
  static const int databaseVersion = 28;
  static const String orderRefsTable = 'order_refs';
  static const String catalogCacheTable = 'catalog_cache';
  static const String appSettingsTable = 'app_settings';
  static const String subscriptionsTable = 'milk_subscriptions';
  static const String schedulesTable = 'milk_shift_schedules';
  static const String cartItemsTable = 'cart_items';
  static const String ordersTable = 'customer_orders';
  static const String orderItemsTable = 'customer_order_items';
  static const String customerProfilesTable = 'customer_profiles';
  static const String customerAddressesTable = 'customer_addresses';
  static const String pendingOrderSubmissionsTable =
      'pending_order_submissions';

  Database? _database;

  // IMPORTANT:
  // Do not initialize this with `databaseFactory` here.
  // On Windows, sqflite_common_ffi initializes its factory separately.
  DatabaseFactory? _databaseFactory;

  String? _databasePathOverride;

  /// Configure an isolated SQLite database for automated testing.
  ///
  /// The existing connection must be closed before calling this method.
  void configureForTesting({
    required DatabaseFactory factory,
    required String databasePath,
  }) {
    if (_database != null && _database!.isOpen) {
      throw StateError('Close the existing database before configuring tests.');
    }

    if (databasePath.trim().isEmpty) {
      throw ArgumentError('Test database path cannot be empty.');
    }

    _databaseFactory = factory;
    _databasePathOverride = databasePath;
  }

  /// Restore the default platform SQLite configuration.
  ///
  /// Call this after closing the test database.
  void resetTestingConfiguration() {
    if (_database != null && _database!.isOpen) {
      throw StateError('Close the database before resetting configuration.');
    }

    _databaseFactory = null;
    _databasePathOverride = null;
  }

  /// Open the database or reuse an existing open connection.
  Future<Database> get database async {
    if (_database != null && _database!.isOpen) {
      return _database!;
    }

    // Resolve the factory only when opening the database.
    // Tests can provide databaseFactoryFfi before this point.
    final factory = _databaseFactory ?? databaseFactory;

    final databasePath =
        _databasePathOverride ??
        path.join(await factory.getDatabasesPath(), databaseName);

    _database = await factory.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: databaseVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _createTables,
        onUpgrade: _upgradeDatabase,
      ),
    );

    return _database!;
  }

  /// Create all tables for a new installation.
  Future<void> _createTables(Database db, int version) async {
    await db.execute('''
      CREATE TABLE $subscriptionsTable (
        id TEXT PRIMARY KEY,
        product_id TEXT NOT NULL
          CHECK (length(product_id) > 0),
        status TEXT NOT NULL DEFAULT 'active'
          CHECK (
            status IN (
              'active',
              'paused',
              'cancelled'
            )
          ),
        created_at TEXT NOT NULL
      )
    ''');

    await _createSchedulesTable(db);

    await _createCartTable(db);
    await _createOrderTables(db);
    await _addOrderRecipientColumns(db);
    await _createCustomerAccountTables(db);
    await _createPendingOrderSubmissionsTable(db);
    await _createCheckoutReconciliationsTable(db);
    await _createCatalogCacheTables(db);
    await _addAddressAreaColumn(db);
    await _addOrderAddressIdColumn(db);
    await _addPlanCancelledAtColumn(db);
    await _addPlanResumeOnColumn(db);
    await _addPlanApprovalColumns(db);
    await _addAddressSocietyColumns(db);
    await _addPlanVacationDatesColumn(db);
    await _addAddressDeliveryNoteColumn(db);
    await _addOrderDeliveryDateColumn(db);
    await _createOrderRefsTable(db);
    await _addBillingColumns(db);
    await _addPlanApprovalNoteColumn(db);
    await _addPlanIncreaseColumns(db);
    await _addOrderCouponColumns(db);
    await _addPlanRestartDatesColumn(db);
  }

  /// Upgrade older database versions without deleting
  /// existing customer records.
  Future<void> _upgradeDatabase(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    // Version 2: Shopping cart.
    if (oldVersion < 2) {
      await _createCartTable(db);
    }

    // Version 3: Customer orders.
    if (oldVersion < 3) {
      await _createOrderTables(db);
    }

    // Version 4: Customer profiles and addresses.
    if (oldVersion < 4) {
      await _createCustomerAccountTables(db);
    }

    // Version 5: Google Maps delivery coordinates.
    //
    // Existing addresses remain intact.
    // Both new columns are nullable.
    if (oldVersion < 5) {
      await db.execute('''
        ALTER TABLE $customerAddressesTable
        ADD COLUMN latitude REAL
      ''');
      await db.execute('''
        ALTER TABLE $customerAddressesTable
        ADD COLUMN longitude REAL
      ''');
    }

    // Version 6: Durable pending order submission recovery.
    if (oldVersion < 6) {
      await _createPendingOrderSubmissionsTable(db);
    }

    // Version 7: Checkout reconciliation tracking.
    if (oldVersion < 7) {
      await _createCheckoutReconciliationsTable(db);
    }

    // Version 8: Delivery recipient on orders.
    //
    // Existing orders remain intact with NULL recipients.
    if (oldVersion < 8) {
      await _addOrderRecipientColumns(db);
    }

    // Version 9: Server catalog cache and app settings.
    if (oldVersion < 9) {
      await _createCatalogCacheTables(db);
    }

    if (oldVersion < 10) {
      await _addAddressAreaColumn(db);
    }

    if (oldVersion < 11) {
      await _addOrderAddressIdColumn(db);
    }

    if (oldVersion < 12) {
      await _allowEarlyMorningShift(db);
    }

    if (oldVersion < 13) {
      await _addPlanCancelledAtColumn(db);
    }

    if (oldVersion < 14) {
      await _addPlanResumeOnColumn(db);
    }

    if (oldVersion < 15) {
      await _addPlanApprovalColumns(db);
    }

    if (oldVersion < 16) {
      await _addAddressSocietyColumns(db);
    }

    if (oldVersion < 17) {
      await _rebuildSchedulesTable(db, 'v17');
    }

    if (oldVersion < 18) {
      await _addPlanVacationDatesColumn(db);
    }

    if (oldVersion < 19) {
      await _addAddressDeliveryNoteColumn(db);
    }

    if (oldVersion < 20) {
      await _addOrderDeliveryDateColumn(db);
    }

    if (oldVersion < 21) {
      await _createOrderRefsTable(db);
    }

    if (oldVersion < 22) {
      await _allowAnySubscriptionProduct(db);
    }

    if (oldVersion < 23) {
      await _addBillingColumns(db);
    }

    if (oldVersion < 24) {
      await _addPlanApprovalNoteColumn(db);
    }

    if (oldVersion < 25) {
      await _addPlanIncreaseColumns(db);
    }

    if (oldVersion < 26) {
      await _addOrderCouponColumns(db);
    }

    if (oldVersion < 27) {
      await _addPlanRestartDatesColumn(db);
    }

    if (oldVersion < 28) {
      await _allowMilkBillOrders(db);
    }
  }

  /// Version 28 (owner decisions 2026-12-31): an order may be paid
  /// with the monthly milk bill. SQLite cannot change a CHECK, so the
  /// orders table is rebuilt with every column and row as it is. Its
  /// items are kept aside first, so dropping the old table cascades
  /// nothing, and put back as they were.
  Future<void> _allowMilkBillOrders(Database db) async {
    Future<String> tableSql(String table) async {
      final rows = await db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
        [table],
      );
      return rows.isEmpty ? '' : rows.single['sql'] as String? ?? '';
    }

    final ordersSql = await tableSql(ordersTable);
    if (ordersSql.isEmpty || ordersSql.contains("'monthlyBill'")) return;
    final itemsSql = await tableSql(orderItemsTable);

    const itemsBackup = '${orderItemsTable}_v28_rows';
    await db.execute('DROP TABLE IF EXISTS $itemsBackup');
    if (itemsSql.isNotEmpty) {
      await db.execute(
        'CREATE TABLE $itemsBackup AS SELECT * FROM $orderItemsTable',
      );
      await db.execute('DROP TABLE $orderItemsTable');
    }

    const rebuilt = '${ordersTable}_v28';
    await db.execute('DROP TABLE IF EXISTS $rebuilt');
    await db.execute(
      ordersSql
          .replaceFirst(
            RegExp(
              r'CREATE TABLE\s+(IF NOT EXISTS\s+)?"?' + ordersTable + r'"?',
            ),
            'CREATE TABLE $rebuilt',
          )
          .replaceFirstMapped(
            RegExp(r"'cashOnDelivery'(\s*)\)"),
            (m) => "'cashOnDelivery', 'monthlyBill'${m[1]})",
          ),
    );
    await db.execute('INSERT INTO $rebuilt SELECT * FROM $ordersTable');
    await db.execute('DROP TABLE $ordersTable');
    await db.execute('ALTER TABLE $rebuilt RENAME TO $ordersTable');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_customer_orders_created '
      'ON $ordersTable(created_at)',
    );

    if (itemsSql.isNotEmpty) {
      await db.execute(itemsSql);
      await db.execute(
        'INSERT INTO $orderItemsTable SELECT * FROM $itemsBackup',
      );
      await db.execute('DROP TABLE $itemsBackup');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_customer_order_items_order '
        'ON $orderItemsTable(order_id)',
      );
    }
  }

  /// Version 27 (owner decision 2026-12-21): vacation days after which
  /// a plan's alternate days start again (JSON list of YYYY-MM-DD);
  /// existing plans get none, so their days stay as they are.
  Future<void> _addPlanRestartDatesColumn(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($subscriptionsTable)');
    if (columns.isEmpty || columns.any((c) => c['name'] == 'restart_dates')) {
      return;
    }
    await db.execute(
      "ALTER TABLE $subscriptionsTable "
      "ADD COLUMN restart_dates TEXT NOT NULL DEFAULT '[]'",
    );
  }

  /// Version 26 (owner request 2026-12-03): the coupon on an order, its
  /// title and its discount in paise; all nullable.
  Future<void> _addOrderCouponColumns(Database db) async {
    final columns = {
      for (final c in await db.rawQuery('PRAGMA table_info($ordersTable)'))
        c['name'],
    };
    if (columns.isEmpty) return;
    for (final (name, type) in [
      ('coupon_code', 'TEXT'),
      ('coupon_title', 'TEXT'),
      ('coupon_discount_paise', 'INTEGER'),
    ]) {
      if (columns.contains(name)) continue;
      await db.execute('ALTER TABLE $ordersTable ADD COLUMN $name $type');
    }
  }

  /// Version 25 (owner decision 2026-12-02): more milk asked for and
  /// waiting for approval (daily ml), and why a request was not
  /// approved; both nullable.
  Future<void> _addPlanIncreaseColumns(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($subscriptionsTable)');
    if (columns.isEmpty) return;
    for (final (name, type) in [
      ('increase_ml', 'INTEGER'),
      ('increase_reject_reason', 'TEXT'),
    ]) {
      if (columns.any((c) => c['name'] == name)) continue;
      await db.execute(
        'ALTER TABLE $subscriptionsTable ADD COLUMN $name $type',
      );
    }
  }

  /// Version 24 (owner request 2026-11-26): Sudhamrtam's note when it
  /// approved a plan; nullable.
  Future<void> _addPlanApprovalNoteColumn(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($subscriptionsTable)');
    if (columns.isEmpty || columns.any((c) => c['name'] == 'approval_note')) {
      return;
    }
    await db.execute(
      'ALTER TABLE $subscriptionsTable ADD COLUMN approval_note TEXT',
    );
  }

  /// Version 23 (owner request 2026-11-26): who an order is billed to
  /// (null: the delivery address), and the address used on milk bills.
  Future<void> _addBillingColumns(Database db) async {
    final orderColumns = {
      for (final c in await db.rawQuery('PRAGMA table_info($ordersTable)'))
        c['name'],
    };
    for (final name in [
      'billing_address_id',
      'billing_name',
      'billing_phone',
      'billing_address',
    ]) {
      if (orderColumns.isNotEmpty && !orderColumns.contains(name)) {
        await db.execute('ALTER TABLE $ordersTable ADD COLUMN $name TEXT');
      }
    }
    final addressColumns = {
      for (final c in await db.rawQuery(
        'PRAGMA table_info($customerAddressesTable)',
      ))
        c['name'],
    };
    if (addressColumns.isNotEmpty && !addressColumns.contains('is_billing')) {
      await db.execute(
        'ALTER TABLE $customerAddressesTable '
        'ADD COLUMN is_billing INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  /// Version 22: subscriptions of any product (no milk-only product
  /// CHECK) and quantities in packs (schedules 1 to 100000). SQLite
  /// cannot change a CHECK, so both tables are rebuilt and every row
  /// copied as it is. The schedules are kept aside first, so dropping
  /// the old plans table cascades nothing.
  Future<void> _allowAnySubscriptionProduct(Database db) async {
    final plans = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
      [subscriptionsTable],
    );
    final plansSql = plans.isEmpty ? '' : plans.single['sql'] as String? ?? '';
    if (!plansSql.contains("'buffalo_milk'")) {
      // Already without the product list: only the schedules.
      await _rebuildSchedulesTable(db, 'v22');
      return;
    }

    const backup = '${schedulesTable}_v22_rows';
    await db.execute('DROP TABLE IF EXISTS $backup');
    await db.execute('CREATE TABLE $backup AS SELECT * FROM $schedulesTable');
    await db.execute('DROP TABLE $schedulesTable');

    const rebuilt = '${subscriptionsTable}_v22';
    await db.execute('DROP TABLE IF EXISTS $rebuilt');
    final createSql = plansSql
        .replaceFirst(
          RegExp(r'CREATE TABLE\s+"?' + subscriptionsTable + r'"?'),
          'CREATE TABLE $rebuilt',
        )
        .replaceFirst(
          RegExp(r"CHECK\s*\(\s*product_id\s+IN\s*\([^)]*\)\s*\)"),
          'CHECK (length(product_id) > 0)',
        );
    await db.execute(createSql);
    await db.execute('INSERT INTO $rebuilt SELECT * FROM $subscriptionsTable');
    await db.execute('DROP TABLE $subscriptionsTable');
    await db.execute('ALTER TABLE $rebuilt RENAME TO $subscriptionsTable');

    await _createSchedulesTable(db);
    await db.execute('''
      INSERT INTO $schedulesTable (id, subscription_id, shift, quantity_ml,
        frequency, selected_weekdays, selected_random_dates,
        start_date, end_date)
      SELECT id, subscription_id, shift, quantity_ml, frequency,
        selected_weekdays, selected_random_dates, start_date, end_date
      FROM $backup
    ''');
    await db.execute('DROP TABLE $backup');
  }

  /// Version 21: the server's short number per order ("SUD0000001"),
  /// kept apart from the order rows so the saved order still matches
  /// its checkout snapshot exactly.
  Future<void> _createOrderRefsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $orderRefsTable (
        order_id TEXT PRIMARY KEY,
        order_ref TEXT NOT NULL
      )
    ''');
  }

  /// Version 20: the delivery date the customer chose (YYYY-MM-DD).
  /// Nullable: older orders have none, and CustomerOrder.toMap()
  /// omits it when null.
  Future<void> _addOrderDeliveryDateColumn(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($ordersTable)');
    if (columns.isEmpty || columns.any((c) => c['name'] == 'delivery_date')) {
      return;
    }

    await db.execute('''
      ALTER TABLE $ordersTable
      ADD COLUMN delivery_date TEXT
    ''');
  }

  /// Version 19: an address's delivery note for the partner ("Leave
  /// at the door"); nullable, existing addresses get none.
  Future<void> _addAddressDeliveryNoteColumn(Database db) async {
    final columns = await db.rawQuery(
      'PRAGMA table_info($customerAddressesTable)',
    );
    if (columns.isEmpty || columns.any((c) => c['name'] == 'delivery_note')) {
      return;
    }
    await db.execute(
      'ALTER TABLE $customerAddressesTable ADD COLUMN delivery_note TEXT',
    );
  }

  /// Version 18: a plan's vacation days (JSON list of YYYY-MM-DD);
  /// existing plans get none.
  Future<void> _addPlanVacationDatesColumn(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($subscriptionsTable)');
    if (columns.isEmpty || columns.any((c) => c['name'] == 'vacation_dates')) {
      return;
    }
    await db.execute(
      "ALTER TABLE $subscriptionsTable "
      "ADD COLUMN vacation_dates TEXT NOT NULL DEFAULT '[]'",
    );
  }

  /// Version 16: society, block/tower and flat on addresses (owner
  /// decisions 2026-11-11), so deliveries sort by them. All nullable;
  /// is_house defaults to 0. Existing addresses keep their data.
  Future<void> _addAddressSocietyColumns(Database db) async {
    final columns = await db.rawQuery(
      'PRAGMA table_info($customerAddressesTable)',
    );
    if (columns.isEmpty) return;
    for (final (name, type) in const [
      ('society_id', 'TEXT'),
      ('society_name', 'TEXT'),
      ('society_other', 'TEXT'),
      ('block', 'TEXT'),
      ('flat', 'TEXT'),
      ('is_house', 'INTEGER NOT NULL DEFAULT 0'),
    ]) {
      if (columns.any((c) => c['name'] == name)) continue;
      await db.execute(
        'ALTER TABLE $customerAddressesTable ADD COLUMN $name $type',
      );
    }
  }

  /// Version 15: the server's approval of a plan and why it was
  /// rejected; both nullable (null: kept only on the phone).
  Future<void> _addPlanApprovalColumns(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($subscriptionsTable)');
    if (columns.isEmpty) return;
    for (final name in ['approval', 'reject_reason']) {
      if (columns.any((c) => c['name'] == name)) continue;
      await db.execute('ALTER TABLE $subscriptionsTable ADD COLUMN $name TEXT');
    }
  }

  /// Version 14: a paused plan's return date (vacation); nullable.
  Future<void> _addPlanResumeOnColumn(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($subscriptionsTable)');
    if (columns.isEmpty || columns.any((c) => c['name'] == 'resume_on')) {
      return;
    }
    await db.execute(
      'ALTER TABLE $subscriptionsTable ADD COLUMN resume_on TEXT',
    );
  }

  /// Version 13: when a milk plan was cancelled (nullable; older
  /// cancelled plans have none until the server's copy arrives).
  Future<void> _addPlanCancelledAtColumn(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($subscriptionsTable)');
    if (columns.isEmpty || columns.any((c) => c['name'] == 'cancelled_at')) {
      return;
    }
    await db.execute(
      'ALTER TABLE $subscriptionsTable ADD COLUMN cancelled_at TEXT',
    );
  }

  /// Milk plan shift schedules, with the shift index. [name] lets
  /// the v12 upgrade build the new table beside the old one.
  Future<void> _createSchedulesTable(
    DatabaseExecutor db, {
    String name = schedulesTable,
  }) async {
    await db.execute('''
      CREATE TABLE $name (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        subscription_id TEXT NOT NULL,
        shift TEXT NOT NULL
          CHECK (
            shift IN (
              'earlyMorning',
              'morning',
              'evening'
            )
          ),
        quantity_ml INTEGER NOT NULL
          CHECK (
            quantity_ml >= 1
            AND quantity_ml <= 100000
          ),
        frequency TEXT NOT NULL
          CHECK (
            frequency IN (
              'daily',
              'alternateDays',
              'selectedDays',
              'randomDays'
            )
          ),
        selected_weekdays TEXT NOT NULL DEFAULT '[]',
        selected_random_dates TEXT NOT NULL DEFAULT '[]',
        start_date TEXT NOT NULL,
        end_date TEXT,
        FOREIGN KEY (subscription_id)
          REFERENCES $subscriptionsTable(id)
          ON DELETE CASCADE,
        UNIQUE (
          subscription_id,
          shift
        )
      )
    ''');

    if (name != schedulesTable) return;
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_milk_shift_subscription
      ON $schedulesTable(subscription_id)
    ''');
  }

  /// Version 12: allow the early morning shift.
  Future<void> _allowEarlyMorningShift(Database db) =>
      _rebuildSchedulesTable(db, 'v12');

  /// SQLite cannot change a CHECK, so the schedules table is
  /// rebuilt with today's checks (v12: early morning shift; v17:
  /// 750 ml quantities) and every row copied as it is; no plan
  /// changes.
  Future<void> _rebuildSchedulesTable(Database db, String suffix) async {
    final existing = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
      [schedulesTable],
    );
    if (existing.isEmpty) {
      await _createSchedulesTable(db);
      return;
    }
    // Already has today's checks (made earlier in this upgrade).
    final sql = existing.single['sql'] as String? ?? '';
    if (sql.contains('quantity_ml <= 100000')) return;
    final rebuilt = '${schedulesTable}_$suffix';
    await db.execute('DROP TABLE IF EXISTS $rebuilt');
    await _createSchedulesTable(db, name: rebuilt);
    await db.execute('''
      INSERT INTO $rebuilt (id, subscription_id, shift, quantity_ml,
        frequency, selected_weekdays, selected_random_dates,
        start_date, end_date)
      SELECT id, subscription_id, shift, quantity_ml, frequency,
        selected_weekdays, selected_random_dates, start_date, end_date
      FROM $schedulesTable
    ''');
    await db.execute('DROP TABLE $schedulesTable');
    await db.execute('ALTER TABLE $rebuilt RENAME TO $schedulesTable');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_milk_shift_subscription
      ON $schedulesTable(subscription_id)
    ''');
  }

  /// Version 11: the saved address an order goes to.
  ///
  /// Nullable, like the v8 recipient columns: older orders have
  /// none, and CustomerOrder.toMap() omits it when null.
  Future<void> _addOrderAddressIdColumn(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info($ordersTable)');
    if (columns.isEmpty || columns.any((c) => c['name'] == 'address_id')) {
      return;
    }

    await db.execute('''
      ALTER TABLE $ordersTable
      ADD COLUMN address_id TEXT
    ''');
  }

  /// Version 10: delivery area on saved addresses.
  ///
  /// Nullable: addresses saved before areas existed have none.
  /// Holds a server area ID such as `nizampet`.
  Future<void> _addAddressAreaColumn(Database db) async {
    final columns = await db.rawQuery(
      'PRAGMA table_info($customerAddressesTable)',
    );
    // Missing table (only in partial test databases) or column
    // already added: nothing to do.
    if (columns.isEmpty || columns.any((c) => c['name'] == 'area_id')) {
      return;
    }

    await db.execute('''
      ALTER TABLE $customerAddressesTable
      ADD COLUMN area_id TEXT
    ''');
  }

  /// Version 9: Server catalog cache and app settings.
  ///
  /// `catalog_cache` keeps the last catalog received so the app
  /// works offline. `app_settings` is a small key/value store
  /// for app preferences.
  Future<void> _createCatalogCacheTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $catalogCacheTable (
        area_id TEXT PRIMARY KEY,
        area_name TEXT NOT NULL,
        payload TEXT NOT NULL,
        fetched_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $appSettingsTable (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }

  /// Version 8: Delivery recipient name and phone.
  ///
  /// Shared by fresh installs and upgrades, and always
  /// applied after the v3 order table exists.
  Future<void> _addOrderRecipientColumns(Database db) async {
    await db.execute('''
      ALTER TABLE $ordersTable
      ADD COLUMN recipient_name TEXT
    ''');
    await db.execute('''
      ALTER TABLE $ordersTable
      ADD COLUMN recipient_phone TEXT
    ''');
  }

  /// Version 2: Shopping cart.
  Future<void> _createCartTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $cartItemsTable (
        product_id TEXT PRIMARY KEY,
        quantity INTEGER NOT NULL
          CHECK (
            quantity >= 1
            AND quantity <= 100
          )
      )
    ''');
  }

  /// Version 3: Customer orders and order items.
  Future<void> _createOrderTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $ordersTable (
        id TEXT PRIMARY KEY,
        created_at TEXT NOT NULL,
        fulfillment_method TEXT NOT NULL
          CHECK (
            fulfillment_method IN (
              'delivery',
              'pickup'
            )
          ),
        payment_method TEXT NOT NULL
          CHECK (
            payment_method IN (
              'online',
              'cashOnDelivery',
              'monthlyBill'
            )
          ),
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (
            status IN (
              'pending',
              'confirmed',
              'preparing',
              'outForDelivery',
              'readyForPickup',
              'delivered',
              'pickedUp',
              'cancelled'
            )
          ),
        delivery_address TEXT,
        notes TEXT,
        subtotal REAL NOT NULL
          CHECK (
            subtotal >= 0
          ),
        CHECK (
          fulfillment_method != 'delivery'
          OR (
            delivery_address IS NOT NULL
            AND length(
              trim(delivery_address)
            ) > 0
          )
        )
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $orderItemsTable (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        product_name TEXT NOT NULL,
        unit TEXT NOT NULL,
        quantity INTEGER NOT NULL
          CHECK (
            quantity >= 1
            AND quantity <= 100
          ),
        unit_price REAL NOT NULL
          CHECK (
            unit_price >= 0
          ),
        FOREIGN KEY (order_id)
          REFERENCES $ordersTable(id)
          ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_customer_orders_created
      ON $ordersTable(created_at)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_customer_order_items_order
      ON $orderItemsTable(order_id)
    ''');
  }

  /// Version 4: Customer profiles and delivery addresses.
  ///
  /// Version 5: New installations include optional
  /// latitude and longitude columns.
  Future<void> _createCustomerAccountTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $customerProfilesTable (
        id TEXT PRIMARY KEY,
        full_name TEXT NOT NULL,
        phone_number TEXT,
        email TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $customerAddressesTable (
        id TEXT PRIMARY KEY,
        customer_id TEXT NOT NULL,
        label TEXT NOT NULL,
        recipient_name TEXT NOT NULL,
        phone_number TEXT NOT NULL,
        address_line_1 TEXT NOT NULL,
        address_line_2 TEXT,
        landmark TEXT NOT NULL DEFAULT '',
        city TEXT NOT NULL,
        state TEXT NOT NULL,
        postal_code TEXT NOT NULL,

        latitude REAL,
        longitude REAL,

        is_default INTEGER NOT NULL DEFAULT 0
          CHECK (
            is_default IN (0, 1)
          ),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (customer_id)
          REFERENCES $customerProfilesTable(id)
          ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_customer_addresses_customer
      ON $customerAddressesTable(customer_id)
    ''');

    // Only one address per customer may be marked
    // as the default delivery address.
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_customer_default_address
      ON $customerAddressesTable(customer_id)
      WHERE is_default = 1
    ''');
  }

  /// Version 6: Durable pending order submissions.
  ///
  /// Stores a prepared order's original ID and serialized payload
  /// so interrupted submissions can be recovered after app restart.
  Future<void> _createPendingOrderSubmissionsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $pendingOrderSubmissionsTable (
        order_id TEXT PRIMARY KEY,
        created_at TEXT NOT NULL,
        order_payload TEXT NOT NULL,
        submission_state TEXT NOT NULL
          CHECK (
            submission_state IN (
              'prepared',
              'uncertain'
            )
          ),
        updated_at TEXT NOT NULL
      )
    ''');
  }

  /// Version 7: Checkout reconciliation tracking.
  ///
  /// Records the original cart snapshot associated with an order.
  /// Reconciliation must be coordinated with CartManager to prevent
  /// concurrent cart saves from overwriting committed changes.
  Future<void> _createCheckoutReconciliationsTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS $checkoutReconciliationsTable (
      order_id TEXT PRIMARY KEY,
      cart_snapshot TEXT NOT NULL,
      reconciliation_state TEXT NOT NULL
        CHECK (
          reconciliation_state IN (
            'pending',
            'completed'
          )
        ),
      created_at TEXT NOT NULL,
      completed_at TEXT,
      CHECK (
        (
          reconciliation_state = 'pending'
          AND completed_at IS NULL
        )
        OR
        (
          reconciliation_state = 'completed'
          AND completed_at IS NOT NULL
        )
      )
    )
  ''');
  }

  /// Close the current SQLite connection.
  Future<void> close() async {
    final db = _database;
    _database = null;

    if (db != null && db.isOpen) {
      await db.close();
    }
  }
}
