import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../database/milk_database_service.dart';
import '../../models/milk_subscription.dart';
import '../../models/milk_subscription_manager.dart';
import '../../models/subscription_products.dart';
import '../milk_plan/milk_plan_screen.dart' show openMilkPlanSetup;
import '../../core/lang.dart';

/// Helping a new customer set up their first subscription (owner
/// request and decisions 2026-12-11):
///
/// - [StartSubscriptionCard] on Home, only for customers without a
///   subscription: "Get fresh milk every day", one button per milk.
/// - The subscription form then lights up each part in turn (delivery
///   time, litres, how often, start date, Save), once per phone, or
///   whenever the card started it; the form's "How it works" button
///   plays it again.

/// The app setting that remembers the form's guide was seen.
const subscriptionGuideSeenKey = 'subscription_guide_seen';

/// The app setting that hides the Home card ("Not now").
const startSubscriptionHiddenKey = 'start_subscription_card_hidden';

Future<bool> _setting(String key) async {
  final db = await MilkDatabaseService.instance.database;
  final rows = await db.query(
    MilkDatabaseService.appSettingsTable,
    where: 'key = ?',
    whereArgs: [key],
    limit: 1,
  );
  return rows.isNotEmpty;
}

Future<void> _setSetting(String key) async {
  final db = await MilkDatabaseService.instance.database;
  await db.rawInsert(
    'INSERT OR REPLACE INTO ${MilkDatabaseService.appSettingsTable} '
    '(key, value) VALUES (?, ?)',
    [key, DateTime.now().toIso8601String()],
  );
}

Future<bool> subscriptionGuideSeen() => _setting(subscriptionGuideSeenKey);

Future<void> markSubscriptionGuideSeen() =>
    _setSetting(subscriptionGuideSeenKey);

/// Whether [plans] has a subscription that is not stopped.
bool hasSubscription(MilkSubscriptionManager plans) => plans.subscriptions.any(
  (p) => p.status != MilkSubscriptionStatus.cancelled,
);

/// "Get fresh milk every day": on Home for a customer without a
/// subscription, with a button per milk that opens the form with its
/// guide. Gone once they have one, or after "Not now".
class StartSubscriptionCard extends StatefulWidget {
  const StartSubscriptionCard({
    super.key,
    this.plans,
    this.products,
    this.openSetup = openMilkPlanSetup,
  });

  /// Default: the app's plans and subscription products.
  final MilkSubscriptionManager? plans;
  final SubscriptionProducts? products;

  final Future<void> Function(
    BuildContext context,
    String productId, {
    bool guide,
  })
  openSetup;

  @override
  State<StartSubscriptionCard> createState() => _StartSubscriptionCardState();
}

class _StartSubscriptionCardState extends State<StartSubscriptionCard> {
  static const _brandGreen = Color(0xFF82B440);

  /// Null until read: nothing shows before.
  bool? _hidden;

  @override
  void initState() {
    super.initState();
    _setting(startSubscriptionHiddenKey)
        .then((hidden) {
          if (mounted) setState(() => _hidden = hidden);
        })
        .catchError((Object _) {
          if (mounted) setState(() => _hidden = false);
        });
  }

  Future<void> _notNow() async {
    setState(() => _hidden = true);
    try {
      await _setSetting(startSubscriptionHiddenKey);
    } catch (_) {
      // Hidden for this run only.
    }
  }

  @override
  Widget build(BuildContext context) {
    final plans = widget.plans ?? sudhamrtamMilkSubscriptions;
    final products = widget.products ?? sudhamrtamSubscriptionProducts;
    return ListenableBuilder(
      listenable: Listenable.merge([plans, products]),
      builder: (context, _) {
        final offers = products.offered;
        if (_hidden != false || offers.isEmpty || hasSubscription(plans)) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        return Card(
          key: const Key('start-subscription-card'),
          margin: const EdgeInsets.only(bottom: 12),
          color: const Color(0xFFF5F8F0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFD7E6C3)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.water_drop, color: _brandGreen),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr('Get fresh milk every day'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    tr(
                      'Set it up once and it comes to your door every day. It takes a minute, and we show you how. Choose your milk:',
                    ),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final o in offers)
                      FilledButton(
                        key: Key('start-subscription-${o.productId}'),
                        style: FilledButton.styleFrom(
                          backgroundColor: _brandGreen,
                        ),
                        onPressed: () =>
                            widget.openSetup(context, o.productId, guide: true),
                        child: Text(o.name),
                      ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const Key('start-subscription-not-now'),
                    onPressed: _notNow,
                    child: Text(tr('Not now')),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
