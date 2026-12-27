import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../core/widgets/site_layout.dart';
import '../../services/account_api_client.dart';
import '../../services/account_sync_service.dart';
import '../../core/name_case.dart';
import '../../core/lang.dart';

const _green = Color(0xFF82B440);

/// After signing in, asks for the name when the account has none
/// (owner decision 2026-12-08: the name is mandatory, the email is
/// optional). Opens on a new sign-in and, for customers who signed
/// in earlier without a name, at the next app start.
///
/// Returns true once the name is saved to the account, false when
/// the customer is no longer signed in (they chose Sign out, or the
/// session ended). Pushes [ProfileDetailsScreen] only when needed.
Future<bool> ensureProfileName(
  BuildContext context, {
  AccountSyncService? account,
}) async {
  final sync = account ?? sudhamrtamAccount;
  if (!sync.isSignedIn) return false;
  // Fetch the account first: a returning customer's name is on the
  // server, so they are not asked again.
  await sync.syncNow();
  // Not fetched (no internet): whether a name is missing is unknown,
  // so the sign-in waits until it is (owner request 2026-12-09).
  if (sync.isSignedIn && !sync.isSynced) {
    if (!context.mounted) return false;
    final loaded = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AccountNotLoadedScreen(account: sync),
      ),
    );
    if (loaded != true) return false;
  }
  if (!await sync.needsName()) return sync.isSignedIn;
  if (!context.mounted) return false;
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => ProfileDetailsScreen(account: sync),
    ),
  );
  return saved == true;
}

/// Shown after signing in when the account could not be fetched:
/// Try again until it is (pops true), or Sign out (pops false). No
/// Back, so the name step cannot be skipped.
class AccountNotLoadedScreen extends StatefulWidget {
  const AccountNotLoadedScreen({super.key, required this.account});

  final AccountSyncService account;

  @override
  State<AccountNotLoadedScreen> createState() => _AccountNotLoadedState();
}

class _AccountNotLoadedState extends State<AccountNotLoadedScreen> {
  bool _trying = false;
  bool _failedAgain = false;

  Future<void> _retry() async {
    setState(() => _trying = true);
    await widget.account.syncNow();
    if (!mounted) return;
    if (!widget.account.isSignedIn) {
      Navigator.of(context).pop(false);
    } else if (widget.account.isSynced) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _trying = false;
        _failedAgain = true;
      });
    }
  }

  Future<void> _signOut() async {
    setState(() => _trying = true);
    await widget.account.auth?.signOut();
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: SiteScaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(tr('Your account')),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const Icon(Icons.wifi_off_outlined, size: 56, color: _green),
              const SizedBox(height: 16),
              Text(
                tr('Could not load your account'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                _failedAgain
                    ? tr(
                        'Still no connection. Check your internet and try again.',
                      )
                    : tr('Check your internet connection and try again.'),
                key: const Key('accountNotLoadedText'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black54),
              ),
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('accountRetry'),
                onPressed: _trying ? null : _retry,
                style: FilledButton.styleFrom(
                  backgroundColor: _green,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(50),
                ),
                child: _trying
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(tr('Try again')),
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  key: const Key('accountSignOut'),
                  onPressed: _trying ? null : _signOut,
                  child: Text(tr('Sign out')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Your details": full name (required) and email (optional). There
/// is no Back or Skip; the only other way out is Sign out.
class ProfileDetailsScreen extends StatefulWidget {
  ProfileDetailsScreen({super.key, AccountSyncService? account})
    : account = account ?? sudhamrtamAccount;

  final AccountSyncService account;

  @override
  State<ProfileDetailsScreen> createState() => _ProfileDetailsScreenState();
}

class _ProfileDetailsScreenState extends State<ProfileDetailsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();

  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  static String? validateName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) return tr('Please enter your name.');
    if (name.length < 2) return tr('Name must contain at least 2 characters.');
    if (name.length > 100) return tr('Name cannot exceed 100 characters.');
    return null;
  }

  static String? validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return null;
    if (email.length > 254) return tr('Email address is too long.');
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return tr('Enter a valid email address.');
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final email = _emailController.text.trim();
      await widget.account.saveProfile(
        fullName: cleanName(_nameController.text),
        email: email.isEmpty ? null : email,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on AccountApiException catch (error) {
      if (!mounted) return;
      // The session ended: they are signed out, nothing to fill in.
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
            'Your name is needed to use your Sudhamrtam account. You can sign in again any time.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Stay')),
          ),
          TextButton(
            key: const Key('confirmSignOut'),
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
    final phone = widget.account.verifiedPhone;
    return PopScope(
      canPop: false,
      child: SiteScaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(tr('Your details')),
        ),
        body: SafeArea(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const Icon(Icons.waving_hand_outlined, size: 56, color: _green),
                const SizedBox(height: 16),
                Text(
                  tr('Welcome to Sudhamrtam'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  phone == null
                      ? tr('Tell us your name to continue.')
                      : tr(
                          'Signed in as +91 {phone}. Tell us your name to continue.',
                          {'phone': phone},
                        ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 24),
                TextFormField(
                  key: const Key('detailsNameField'),
                  controller: _nameController,
                  enabled: !_saving,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  // "D Lokesh Kumar" however it is typed (owner 2026-12-09).
                  inputFormatters: const [NameCaseFormatter()],
                  textInputAction: TextInputAction.next,
                  maxLength: 100,
                  decoration: InputDecoration(
                    labelText: tr('Full Name *'),
                    hintText: tr('Enter your full name'),
                    prefixIcon: Icon(Icons.person_outline),
                    border: OutlineInputBorder(),
                  ),
                  validator: validateName,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('detailsEmailField'),
                  controller: _emailController,
                  enabled: !_saving,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: tr('Email Address (Optional)'),
                    hintText: tr('For bills and receipts'),
                    prefixIcon: Icon(Icons.email_outlined),
                    border: OutlineInputBorder(),
                  ),
                  validator: validateEmail,
                  onFieldSubmitted: (_) => _save(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    key: const Key('detailsError'),
                    style: const TextStyle(color: Color(0xFFB3261E)),
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  key: const Key('detailsSave'),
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
                    key: const Key('detailsSignOut'),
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
