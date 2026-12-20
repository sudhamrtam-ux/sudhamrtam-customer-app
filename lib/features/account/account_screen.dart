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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Open $url in your browser.')));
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your account was deleted.')),
      );
    }
  }

  /// Builds a reusable Account menu tile.
  /// A section's tiles: one under the other on a phone; on a website
  /// (owner, 2026-11-24) three a row, like a shop's account page.
  Widget _tileGroup(BuildContext context, List<Widget> tiles) {
    if (!isWideSite(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: tiles,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 24) / 3;
        return Wrap(
          spacing: 12,
          children: [
            for (final tile in tiles) SizedBox(width: width, child: tile),
          ],
        );
      },
    );
  }

  Widget _buildAccountTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: _brandGreen.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: _brandGreen),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right, color: Colors.black45),
        onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SizedBox(height: 16),

        // Account header: the photo (tap to change) when signed in.
        const Center(child: ProfilePhotoAvatar()),

        const SizedBox(height: 12),

        Text(
          'My Account',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontWeight: FontWeight.bold),
        ),

        const SizedBox(height: 8),

        const Text(
          'Welcome to Sudhamrtam',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.black54),
        ),

        const SizedBox(height: 12),

        const Text(
          'Pure goodness, delivered with care.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _brandGreen, fontWeight: FontWeight.w500),
        ),

        const SizedBox(height: 20),

        _SignInCard(auth: auth ?? sudhamrtamAuth),

        const SizedBox(height: 20),

        // Account management heading.
        Text(
          'ACCOUNT MANAGEMENT',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Colors.black54,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.1,
          ),
        ),

        const SizedBox(height: 12),

        _tileGroup(context, [
          // My Profile — active.
          _buildAccountTile(
            icon: Icons.person_outline,
            title: 'My Profile',
            subtitle: 'View and update your personal details',
            onTap: () => _openCustomerProfile(context),
          ),

          // Saved Addresses — active.
          _buildAccountTile(
            icon: Icons.location_on_outlined,
            title: 'Saved Addresses',
            subtitle: 'Manage your delivery addresses',
            onTap: () => _openSavedAddresses(context),
          ),

          // My Orders — existing working feature.
          _buildAccountTile(
            icon: Icons.receipt_long_outlined,
            title: 'My Orders',
            subtitle: 'View your order history and order status',
            onTap: () => _openOrderHistory(context),
          ),

          // Milk Bills — monthly bills from the server.
          _buildAccountTile(
            icon: Icons.request_quote_outlined,
            title: 'Milk Bills',
            subtitle: 'See and pay your monthly milk bills',
            onTap: () => _openMilkBills(context),
          ),

          // Spoiled milk is not charged (owner request 2026-12-18).
          _buildAccountTile(
            icon: Icons.verified_outlined,
            title: 'Milk not good?',
            subtitle: 'Send a photo; you are not charged for spoiled milk',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SpoiledMilkScreen(),
              ),
            ),
          ),
        ]),

        // More numbers on the same account (owner decision 2026-12-19):
        // signed in, with the server only.
        if ((auth ?? sudhamrtamAuth) case final ApiPhoneAuthGateway gateway)
          StreamBuilder<AuthUser?>(
            stream: gateway.authStateChanges(),
            initialData: gateway.currentUser,
            builder: (context, snapshot) => snapshot.data == null
                ? const SizedBox.shrink()
                : _tileGroup(context, [
                    KeyedSubtree(
                      key: const Key('openLoginNumbers'),
                      child: _buildAccountTile(
                        icon: Icons.group_outlined,
                        title: 'Login numbers',
                        subtitle: 'Let family sign in with their own number',
                        onTap: () =>
                            openLoginNumbers(Navigator.of(context), gateway),
                      ),
                    ),
                  ]),
          ),

        // Evening reminder (owner decision 2026-11-25): signed in only.
        if ((auth ?? sudhamrtamAuth) case final ApiPhoneAuthGateway gateway)
          if (sudhamrtamReminders case final reminders?)
            StreamBuilder<AuthUser?>(
              stream: gateway.authStateChanges(),
              initialData: gateway.currentUser,
              builder: (context, snapshot) => snapshot.data == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _tileGroup(context, [
                        EveningReminderTile(
                          key: ValueKey(snapshot.data!.uid),
                          client: reminders,
                        ),
                      ]),
                    ),
            ),

        const SizedBox(height: 20),

        // Support heading.
        Text(
          'SUPPORT',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Colors.black54,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.1,
          ),
        ),

        const SizedBox(height: 12),

        _tileGroup(context, [
          // Send Feedback — stars, topic and message to the team.
          _buildAccountTile(
            icon: Icons.rate_review_outlined,
            title: 'Send Feedback',
            subtitle: 'Tell us how we are doing',
            onTap: () => _openFeedback(context),
          ),

          // Help & Support: call, email or raise a query.
          _buildAccountTile(
            icon: Icons.help_outline,
            title: 'Help & Support',
            subtitle: 'Call us, email us or raise a query',
            onTap: () => _openHelpSupport(context),
          ),

          // The first-login tour again (phone app only, like the tour).
          if (!isWideSite(context))
            KeyedSubtree(
              key: const Key('accountShowTour'),
              child: _buildAccountTile(
                icon: Icons.tour_outlined,
                title: 'Show the app tour',
                subtitle: 'A quick look at Shop, Subscriptions and more',
                onTap: () => appTourRequests.value++,
              ),
            ),
        ]),

        const SizedBox(height: 20),

        Text(
          'ABOUT',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Colors.black54,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.1,
          ),
        ),

        const SizedBox(height: 12),

        _tileGroup(context, [
          _buildAccountTile(
            icon: Icons.privacy_tip_outlined,
            title: 'Privacy Policy',
            subtitle: 'What we collect and how we use it',
            onTap: () => _openPage(context, sudhamrtamPrivacyUrl),
          ),

          _buildAccountTile(
            icon: Icons.description_outlined,
            title: 'Terms of Use',
            subtitle: 'Orders, subscriptions, bills and payments',
            onTap: () => _openPage(context, sudhamrtamTermsUrl),
          ),

          _buildAccountTile(
            icon: Icons.currency_rupee,
            title: 'Refunds and Cancellations',
            subtitle: 'Cancel the evening before; refunds in 5–7 working days',
            onTap: () => _openPage(context, sudhamrtamRefundsUrl),
          ),

          _buildAccountTile(
            icon: Icons.contact_phone_outlined,
            title: 'Contact us',
            subtitle: 'Phone, email and address',
            onTap: () => _openPage(context, sudhamrtamContactUrl),
          ),
        ]),

        // Delete my account: signed in, with the server only.
        if ((auth ?? sudhamrtamAuth) case final ApiPhoneAuthGateway gateway)
          StreamBuilder<AuthUser?>(
            stream: gateway.authStateChanges(),
            initialData: gateway.currentUser,
            builder: (context, snapshot) => snapshot.data == null
                ? const SizedBox.shrink()
                : Center(
                    child: TextButton.icon(
                      key: const Key('openDeleteAccount'),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFC62828),
                      ),
                      onPressed: () => _openDeleteAccount(context, gateway),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete my account'),
                    ),
                  ),
          ),

        const SizedBox(height: 24),

        // Footer.
        const Center(
          child: Text(
            'Sudhamrtam • Pure by Nature',
            style: TextStyle(color: Colors.black45, fontSize: 12),
          ),
        ),
        const SizedBox(height: 4),
        const Center(
          child: Text(
            '$sudhamrtamCompanyName\n'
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
      return const Card(
        child: ListTile(
          leading: Icon(Icons.cloud_off_outlined),
          title: Text('Sign-in unavailable'),
          subtitle: Text(
            'Sign-in needs the Sudhamrtam server, which this build does not use yet.',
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
              title: const Text('Sign in with phone'),
              subtitle: const Text(
                'Use your mobile number and a one-time code',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final signedIn = await Navigator.of(context).push<bool>(
                  MaterialPageRoute<bool>(
                    builder: (_) => PhoneLoginScreen(auth: gateway),
                  ),
                );

                if (signedIn == true && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Signed in successfully.')),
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
            Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: Color(0xFFEAF3DC),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.verified_user, color: _cardGreen),
            ),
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
                        'SIGNED IN',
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
                            const _Pill(
                              icon: Icons.check_circle,
                              text: 'Verified',
                              color: _cardGreen,
                            ),
                            if (regNo.data != null)
                              _Pill(
                                icon: Icons.badge_outlined,
                                text: 'Reg No ${regNo.data}',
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
              label: const Text('Sign out'),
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
