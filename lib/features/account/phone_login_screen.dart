import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/widgets/site_layout.dart';

import 'package:flutter/services.dart';

import '../../app/sudhamrtam_app.dart';
import '../../services/account_sync_service.dart';
import '../../services/phone_auth_service.dart';
import 'address_numbers_screen.dart';
import 'profile_details_screen.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../core/lang.dart';
import '../../core/language_switch.dart';

const _green = Color(0xFF82B440);

/// Two-step phone login: enter number, then the OTP.
///
/// Pops with `true` once the customer is signed in. A customer whose
/// account has no name is asked for it first ([ensureProfileName]);
/// signing out there pops with `false`.
class PhoneLoginScreen extends StatefulWidget {
  const PhoneLoginScreen({super.key, required this.auth, this.account});

  final PhoneAuthGateway auth;

  /// The account to ask the name for; defaults to the app's.
  final AccountSyncService? account;

  @override
  State<PhoneLoginScreen> createState() => _PhoneLoginScreenState();
}

class _PhoneLoginScreenState extends State<PhoneLoginScreen> {
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();

  StreamSubscription<AuthUser?>? _authSubscription;

  String? _phoneE164;
  PhoneCodeSent? _codeSent;
  bool _busy = false;
  String? _error;
  bool _finished = false;

  /// Signed in; fetching the account (and maybe asking the name).
  bool _finishing = false;

  @override
  void initState() {
    super.initState();

    // Closes the screen however the sign-in completes.
    _authSubscription = widget.auth.authStateChanges().listen((user) {
      if (user != null) unawaited(_finish());
    });
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _phoneController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_finished || !mounted) return;
    _finished = true;
    setState(() => _finishing = true);
    final account = widget.account ?? sudhamrtamAccount;
    var ok = await ensureProfileName(context, account: account);
    // Then tower and flat as numbers, in a society (2026-12-08).
    if (ok && mounted) {
      ok = await ensureAddressNumbers(context, account: account);
    }
    if (mounted) Navigator.of(context).pop(ok);
  }

  Future<void> _requestCode({bool resend = false}) async {
    final phone = resend
        ? _phoneE164
        : normaliseIndianMobile(_phoneController.text);

    if (phone == null) {
      setState(
        () => _error = tr('Enter a valid 10-digit Indian mobile number.'),
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final result = await widget.auth.requestCode(
        phone,
        resendToken: resend ? _codeSent?.resendToken : null,
      );

      if (!mounted) return;

      switch (result) {
        case PhoneAutoVerified():
          unawaited(_finish());
        case PhoneCodeSent():
          setState(() {
            _phoneE164 = phone;
            _codeSent = result;
            _codeController.clear();
          });
      }
    } on PhoneAuthException catch (e) {
      if (mounted) setState(() => _error = tr(e.message));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmCode() async {
    final codeSent = _codeSent;
    final code = _codeController.text.trim();

    if (codeSent == null) return;

    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = tr('Enter the 6-digit code.'));
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await widget.auth.confirmCode(codeSent.verificationId, code);
      unawaited(_finish());
    } on PhoneAuthException catch (e) {
      if (mounted) setState(() => _error = tr(e.message));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changeNumber() {
    setState(() {
      _codeSent = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final enteringCode = _codeSent != null;
    final busy = _busy || _finishing;

    return SiteScaffold(
      appBar: PageAppBar(title: Text(tr('Sign in'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Center(child: LanguageSwitch()),
            const SizedBox(height: 16),
            const Icon(Icons.phone_iphone, size: 64, color: _green),
            const SizedBox(height: 16),
            Text(
              enteringCode
                  ? tr('Enter the code')
                  : tr('Sign in with your phone'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              enteringCode
                  ? tr('We sent a 6-digit code to {phone}.', {
                      'phone': _phoneE164,
                    })
                  : tr('We will send you a one-time code.'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 24),
            if (!enteringCode)
              TextField(
                key: const Key('phoneField'),
                controller: _phoneController,
                enabled: !busy,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[\d\s+\-]')),
                  LengthLimitingTextInputFormatter(16),
                ],
                decoration: InputDecoration(
                  labelText: tr('Mobile number'),
                  prefixText: '+91 ',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _requestCode(),
              )
            else
              TextField(
                key: const Key('codeField'),
                controller: _codeController,
                enabled: !busy,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                decoration: InputDecoration(
                  labelText: tr('6-digit code'),
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _confirmCode(),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Color(0xFFB3261E))),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: busy
                  ? null
                  : (enteringCode ? _confirmCode : _requestCode),
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(50),
              ),
              child: busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      enteringCode ? tr('Verify and sign in') : tr('Send code'),
                    ),
            ),
            if (enteringCode) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: busy ? null : _changeNumber,
                    child: Text(tr('Change number')),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _requestCode(resend: true),
                    child: Text(tr('Resend code')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
