import 'package:flutter/material.dart';

import 'customer_name.dart';

import '../../core/widgets/site_layout.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../app/sudhamrtam_app.dart';
import '../../services/account_deletion_client.dart';
import '../../services/api_phone_auth_gateway.dart';
import '../../services/catalog_api_client.dart' show apiBaseUrl;
import '../../services/login_numbers_client.dart';
import '../../services/phone_auth_service.dart';
import 'delete_account_screen.dart';
import 'evening_reminder_tile.dart';
import 'login_numbers_screen.dart';
import '../feedback/feedback_screen.dart';
import '../support/help_support_screen.dart';
import '../tour/app_tour.dart';
import '../milk_bills/milk_bills_screen.dart';
import '../milk_bills/spoiled_milk.dart';
import '../orders/order_history_screen.dart';
import 'customer_profile_screen.dart';
import 'phone_login_screen.dart';
import 'profile_photo.dart';
import 'saved_addresses_screen.dart';
import '../../core/company.dart';
import '../../core/lang.dart';
import '../../core/language_switch.dart';

/// Account → Login numbers; also opened by its notification.
void openLoginNumbers(NavigatorState navigator, ApiPhoneAuthGateway gateway) {
  navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => LoginNumbersScreen(
        client: LoginNumbersClient(
          baseUrl: apiBaseUrl,
          token: () => gateway.sessionToken,
        ),
      ),
    ),
  );
}

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, this.auth});

  /// Optional override for tests; defaults to the app's login.
  final PhoneAuthGateway? auth;

  static const Color _brandGreen = Color(0xFF82B440);

  /// Opens the existing customer order history screen.
  void _openOrderHistory(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (context) => OrderHistoryScreen()));
  }

  /// Opens the customer profile screen.
  void _openCustomerProfile(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => CustomerProfileScreen()),
    );
  }

  /// Opens the customer's monthly milk bills.
  void _openMilkBills(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => const MilkBillsScreen()),
    );
  }

  void _openFeedback(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => const FeedbackScreen()),
    );
  }

  /// Opens the customer's saved delivery addresses.
  void _openSavedAddresses(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => SavedAddressesScreen()),
    );
  }

  void _openHelpSupport(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => const HelpSupportScreen()),
    );
  }

  /// A policy page (privacy, terms, refunds, contact), in the browser.
  Future<void> _openPage(BuildContext context, String url) async {
    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Open {url} in your browser.', {'url': url})),
        ),
      );
    }
  }

  Future<void> _openDeleteAccount(
    BuildContext context,
    ApiPhoneAuthGateway gateway,
  ) async {
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => DeleteAccountScreen(
          client: AccountDeletionClient(
            baseUrl: apiBaseUrl,
            token: () => gateway.sessionToken,
          ),
          signOut: gateway.signOut,
        ),
      ),
    );
    if (deleted == true && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('Your account was deleted.'))));
    }
  }

  /// One group of the page (owner redesign 2026-12-25): a heading over
  /// one white card, its rows divided by thin lines.
  Widget _group(BuildContext context, String title, List<Widget> rows) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                tr(title),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Colors.black54,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.1,
                ),
              ),
            ),
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE3EADA)),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0)
                        const Divider(
                          height: 1,
                          indent: 64,
                          color: Color(0xFFEDF1E8),
                        ),
                      rows[i],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );

  Widget _row({
    Key? key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) => ListTile(
    key: key,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
    leading: Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: _brandGreen.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: _brandGreen, size: 21),
    ),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Text(
      subtitle,
      style: const TextStyle(fontSize: 12.5, color: Colors.black54),
    ),
    trailing: const Icon(Icons.chevron_right, color: Colors.black38),
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final gateway = auth ?? sudhamrtamAuth;
    // Rows for a signed-in customer only, with the server.
    if (gateway case final ApiPhoneAuthGateway api) {
      return StreamBuilder<AuthUser?>(
        stream: api.authStateChanges(),
        initialData: api.currentUser,
        builder: (context, snapshot) =>
            _page(context, gateway, snapshot.data == null ? null : api),
      );
    }
    return _page(context, gateway, null);
  }

  Widget _page(
    BuildContext context,
    PhoneAuthGateway? gateway,
    ApiPhoneAuthGateway? signedIn,
  ) {
    final wide = isWideSite(context);
    final reminders = signedIn == null ? null : sudhamrtamReminders;

    final account = _group(context, 'MY ACCOUNT', [
      _row(
        icon: Icons.person_outline,
        title: tr('My Profile'),
        subtitle: tr('Your name and personal details'),
        onTap: () => _openCustomerProfile(context),
      ),
      _row(
        icon: Icons.location_on_outlined,
        title: tr('Saved Addresses'),
        subtitle: tr('Your delivery addresses'),
        onTap: () => _openSavedAddresses(context),
      ),
      // More numbers on the same account (owner decision 2026-12-19).
      if (signedIn != null)
        _row(
          key: const Key('openLoginNumbers'),
          icon: Icons.group_outlined,
          title: tr('Login numbers'),
          subtitle: tr('Let family sign in with their own number'),
          onTap: () => openLoginNumbers(Navigator.of(context), signedIn),
        ),
      // Evening reminder (owner decision 2026-11-25).
      if (reminders != null)
        EveningReminderTile(
          key: ValueKey(signedIn!.currentUser?.uid),
          client: reminders,
        ),
    ]);

    final ordersAndBills = _group(context, 'ORDERS & BILLS', [
      _row(
        icon: Icons.receipt_long_outlined,
        title: tr('My Orders'),
        subtitle: tr('Your orders and where they are'),
        onTap: () => _openOrderHistory(context),
      ),
      _row(
        icon: Icons.request_quote_outlined,
        title: tr('Milk Bills'),
        subtitle: tr('See and pay your monthly milk bills'),
        onTap: () => _openMilkBills(context),
      ),
    ]);

    // Everything to reach us in one place (owner 2026-12-25: Contact
    // us belongs with support).
    final support = _group(context, 'SUPPORT', [
      _row(
        icon: Icons.help_outline,
        title: tr('Help & Support'),
        subtitle: tr('Call us, email us or raise a query'),
        onTap: () => _openHelpSupport(context),
      ),
      _row(
        icon: Icons.contact_phone_outlined,
        title: tr('Contact us'),
        subtitle: tr('Phone, email and address'),
        onTap: () => _openPage(context, sudhamrtamContactUrl),
      ),
      // Spoiled milk is not charged (owner request 2026-12-18).
      _row(
        icon: Icons.verified_outlined,
        title: tr('Milk not good?'),
        subtitle: tr('Send a photo; spoiled milk is not charged'),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const SpoiledMilkScreen()),
        ),
      ),
      _row(
        icon: Icons.rate_review_outlined,
        title: tr('Send Feedback'),
        subtitle: tr('Tell us how we are doing'),
        onTap: () => _openFeedback(context),
      ),
      // English or Telugu (owner request 2026-12-26).
      ListTile(
        key: const Key('accountLanguage'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        leading: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: _brandGreen.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.translate, color: _brandGreen, size: 21),
        ),
        title: Text(
          tr('Language'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        trailing: const LanguageSwitch(),
      ),
      // The first-login tour again (phone app only, like the tour).
      if (!wide)
        _row(
          key: const Key('accountShowTour'),
          icon: Icons.tour_outlined,
          title: tr('Show the app tour'),
          subtitle: tr('A quick look at Shop, Subscriptions and more'),
          onTap: () => appTourRequests.value++,
        ),
    ]);

    final legal = _group(context, 'POLICIES', [
      _row(
        icon: Icons.privacy_tip_outlined,
        title: tr('Privacy Policy'),
        subtitle: tr('What we collect and how we use it'),
        onTap: () => _openPage(context, sudhamrtamPrivacyUrl),
      ),
      _row(
        icon: Icons.description_outlined,
        title: tr('Terms of Use'),
        subtitle: tr('Orders, subscriptions, bills and payments'),
        onTap: () => _openPage(context, sudhamrtamTermsUrl),
      ),
      _row(
        icon: Icons.currency_rupee,
        title: tr('Refunds and Cancellations'),
        subtitle: tr('Cancel the evening before; refunds in 5–7 working days'),
        onTap: () => _openPage(context, sudhamrtamRefundsUrl),
      ),
    ]);

    return ListView(
      padding: EdgeInsets.fromLTRB(16, wide ? 24 : 16, 16, 16),
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 12),
          child: Text(
            tr('My Account'),
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        // Who is signed in, with the photo; or sign in.
        _SignInCard(auth: gateway),
        const SizedBox(height: 20),
        // A website (owner, 2026-11-24): two columns.
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Column(children: [account, ordersAndBills])),
              const SizedBox(width: 20),
              Expanded(child: Column(children: [support, legal])),
            ],
          )
        else ...[
          account,
          ordersAndBills,
          support,
          legal,
        ],
        // Delete my account: signed in, with the server only.
        if (signedIn != null)
          Center(
            child: TextButton.icon(
              key: const Key('openDeleteAccount'),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFC62828),
              ),
              onPressed: () => _openDeleteAccount(context, signedIn),
              icon: const Icon(Icons.delete_outline),
              label: Text(tr('Delete my account')),
            ),
          ),
        const SizedBox(height: 16),
        // Footer.
        Center(
          child: Text(
            tr('Sudhamrtam • Pure by Nature'),
            style: TextStyle(color: Colors.black45, fontSize: 12),
          ),
        ),
        const SizedBox(height: 4),
        const Center(
          child: Text(
            '$sudhamrtamCompanyName\n'
            'Legal name: $sudhamrtamLegalName (Proprietor)\n'
            'GSTIN: $sudhamrtamGstin\n'
            'FSSAI Lic. No: $sudhamrtamFssai',
            key: Key('accountLicences'),
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black45, fontSize: 11, height: 1.5),
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// Shows who is signed in, or offers phone sign-in.
///
/// Signing in is optional for now: the app works without it.
class _SignInCard extends StatelessWidget {
  const _SignInCard({required this.auth});

  final PhoneAuthGateway? auth;

  static const Color _brandGreen = Color(0xFF82B440);

  @override
  Widget build(BuildContext context) {
    final gateway = auth;

    if (gateway == null) {
      return Card(
        child: ListTile(
          leading: Icon(Icons.cloud_off_outlined),
          title: Text(tr('Sign-in unavailable')),
          subtitle: Text(
            tr(
              'Sign-in needs the Sudhamrtam server, which this build does not use yet.',
            ),
          ),
        ),
      );
    }

    return StreamBuilder<AuthUser?>(
      stream: gateway.authStateChanges(),
      initialData: gateway.currentUser,
      builder: (context, snapshot) {
        final user = snapshot.data;

        if (user == null) {
          return Card(
            child: ListTile(
              leading: const Icon(Icons.login, color: _brandGreen),
              title: Text(tr('Sign in with phone')),
              subtitle: Text(tr('Use your mobile number and a one-time code')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final signedIn = await Navigator.of(context).push<bool>(
                  MaterialPageRoute<bool>(
                    builder: (_) => PhoneLoginScreen(auth: gateway),
                  ),
                );

                if (signedIn == true && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('Signed in successfully.'))),
                  );
                }
              },
            ),
          );
        }

        // The name, with the number under it (owner, 2026-11-24); laid
        // out as a tidy card (owner, 2026-12-07).
        return _SignedInCard(
          gateway: gateway,
          phone: phoneText(user.phoneNumber),
        );
      },
    );
  }
}

/// The signed-in card: a small "Signed in" label, the name (or the
/// number when no name is saved) in bold, the number under a name, and
/// pills for "Verified" and the Reg No. The Reg No is the number on
/// every bill (owner decision 2026-11-11), once a plan is approved.
class _SignedInCard extends StatefulWidget {
  const _SignedInCard({required this.gateway, required this.phone});

  final PhoneAuthGateway gateway;
  final String phone;

  @override
  State<_SignedInCard> createState() => _SignedInCardState();
}

class _SignedInCardState extends State<_SignedInCard> {
  late final Future<String?> _regNo = sudhamrtamAccount.refreshRegNo();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The photo, tap to change (owner redesign 2026-12-25).
            const ProfilePhotoAvatar(radius: 28),
            const SizedBox(width: 14),
            Expanded(
              child: SignedInName(
                auth: widget.gateway,
                builder: (context, _, name) {
                  final hasName = name != null && name.trim().isNotEmpty;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('SIGNED IN'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: muted,
                          letterSpacing: 1,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          hasName ? name : widget.phone,
                          key: const Key('accountSignedInAs'),
                          maxLines: 1,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (hasName && widget.phone.isNotEmpty)
                        Text(
                          widget.phone,
                          maxLines: 1,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: muted,
                          ),
                        ),
                      const SizedBox(height: 8),
                      FutureBuilder<String?>(
                        future: _regNo,
                        builder: (context, regNo) => Wrap(
                          key: const Key('accountRegNo'),
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _Pill(
                              icon: Icons.check_circle,
                              text: tr('Verified'),
                              color: _cardGreen,
                            ),
                            if (regNo.data != null)
                              _Pill(
                                icon: Icons.badge_outlined,
                                text: tr('Reg No {no}', {'no': regNo.data}),
                                color: muted,
                              ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            TextButton.icon(
              onPressed: widget.gateway.signOut,
              icon: const Icon(Icons.logout, size: 18),
              label: Text(tr('Sign out')),
            ),
          ],
        ),
      ),
    );
  }
}

const Color _cardGreen = Color(0xFF82B440);

/// A small rounded label with an icon, for "Verified" and the Reg No.
class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          text,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: color),
        ),
      ],
    ),
  );
}
