import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/widgets/page_app_bar.dart';
import '../../core/widgets/site_layout.dart';
import '../../services/login_numbers_client.dart';
import '../../services/phone_auth_service.dart';
import 'customer_name.dart';
import '../../core/lang.dart';

const _green = Color(0xFF82B440);
const _red = Color(0xFFB3261E);

/// Account → Login numbers (owner decision 2026-12-19): more mobile
/// numbers, e.g. husband and wife, that log in to the same account. Only
/// the main number adds and removes them.
class LoginNumbersScreen extends StatefulWidget {
  const LoginNumbersScreen({super.key, required this.client});

  final LoginNumbersClient client;

  @override
  State<LoginNumbersScreen> createState() => _LoginNumbersScreenState();
}

class _LoginNumbersScreenState extends State<LoginNumbersScreen> {
  LoginNumbers? _numbers;
  String? _error;

  /// The number being removed now.
  String? _removing;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final numbers = await widget.client.list();
      if (mounted) setState(() => _numbers = numbers);
    } on LoginNumbersException catch (e) {
      if (mounted) setState(() => _error = tr(e.message));
    }
  }

  Future<void> _add() async {
    final numbers = await Navigator.of(context).push<LoginNumbers>(
      MaterialPageRoute<LoginNumbers>(
        builder: (_) => AddLoginNumberScreen(client: widget.client),
      ),
    );
    if (numbers == null || !mounted) return;
    setState(() => _numbers = numbers);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Added. They can now sign in with that number.')),
      ),
    );
  }

  Future<void> _remove(LoginNumber number) async {
    final who = number.label ?? phoneText(number.phone);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Remove {who}?', {'who': who})),
        content: Text(
          tr(
            '{phone} will be signed out and can no longer open this account. Orders and subscriptions stay as they are.',
            {'phone': phoneText(number.phone)},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Keep')),
          ),
          TextButton(
            key: const Key('loginNumberRemoveYes'),
            style: TextButton.styleFrom(foregroundColor: _red),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Remove')),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      _removing = number.phone;
      _error = null;
    });
    try {
      final numbers = await widget.client.remove(number.phone);
      if (mounted) setState(() => _numbers = numbers);
    } on LoginNumbersException catch (e) {
      if (mounted) setState(() => _error = tr(e.message));
    } finally {
      if (mounted) setState(() => _removing = null);
    }
  }

  Widget _tile(
    LoginNumbers numbers,
    String phone, {
    required String title,
    required String note,
    Widget? trailing,
  }) {
    final here = phone == numbers.loginPhone;
    return Card(
      key: Key('loginNumber-$phone'),
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: const Icon(Icons.phone_iphone, color: _green),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(here ? '$note · ${tr('This phone')}' : note),
        trailing: trailing,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final numbers = _numbers;
    return SiteScaffold(
      appBar: PageAppBar(title: Text(tr('Login numbers'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              tr(
                'Let someone at home use this account with their own mobile number. They can order, change subscriptions, and see and pay bills.',
              ),
              style: TextStyle(color: Colors.black54, height: 1.4),
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Text(_error!, style: const TextStyle(color: _red)),
              const SizedBox(height: 12),
            ],
            if (numbers == null && _error == null)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (numbers == null)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: _load,
                  child: Text(tr('Try again')),
                ),
              )
            else ...[
              _tile(
                numbers,
                numbers.mainPhone,
                title: phoneText(numbers.mainPhone),
                note: tr('Main number, used on bills'),
              ),
              for (final other in numbers.others)
                _tile(
                  numbers,
                  other.phone,
                  title: other.label ?? phoneText(other.phone),
                  note: other.label == null
                      ? tr('Can sign in')
                      : phoneText(other.phone),
                  trailing: !numbers.canManage
                      ? null
                      : _removing == other.phone
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : IconButton(
                          key: Key('loginNumberRemove-${other.phone}'),
                          tooltip: tr('Remove'),
                          color: _red,
                          onPressed: _removing != null
                              ? null
                              : () => _remove(other),
                          icon: const Icon(Icons.delete_outline),
                        ),
                ),
              const SizedBox(height: 4),
              if (!numbers.canManage)
                Text(
                  tr('Only the main number can add or remove numbers.'),
                  key: Key('loginNumbersMainOnly'),
                  style: TextStyle(color: Colors.black54),
                )
              else if (numbers.isFull)
                Text(
                  tr(
                    'You have added {n} numbers, the most allowed. Remove one to add another.',
                    {'n': numbers.maxOthers},
                  ),
                  key: const Key('loginNumbersFull'),
                  style: const TextStyle(color: Colors.black54),
                )
              else
                FilledButton.icon(
                  key: const Key('loginNumberAdd'),
                  onPressed: _removing != null ? null : _add,
                  style: FilledButton.styleFrom(
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                  ),
                  icon: const Icon(Icons.person_add_alt),
                  label: Text(tr('Add a number')),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Adds a number in two steps: the number, then the code sent to it.
/// Pops with the new list.
class AddLoginNumberScreen extends StatefulWidget {
  const AddLoginNumberScreen({super.key, required this.client});

  final LoginNumbersClient client;

  @override
  State<AddLoginNumberScreen> createState() => _AddLoginNumberScreenState();
}

class _AddLoginNumberScreenState extends State<AddLoginNumberScreen> {
  final _phone = TextEditingController();
  final _label = TextEditingController();
  final _code = TextEditingController();

  /// The number the code went to, and the id that goes with it.
  String? _sentTo;
  String? _challengeId;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    _label.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on LoginNumbersException catch (e) {
      if (mounted) setState(() => _error = tr(e.message));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode({bool resend = false}) async {
    final phone = resend ? _sentTo : normaliseIndianMobile(_phone.text);
    if (phone == null) {
      setState(
        () => _error = tr('Enter a valid 10-digit Indian mobile number.'),
      );
      return;
    }
    await _run(() async {
      final id = await widget.client.requestCode(phone);
      if (!mounted) return;
      setState(() {
        _sentTo = phone;
        _challengeId = id;
        _code.clear();
      });
    });
  }

  Future<void> _confirm() async {
    final code = _code.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = tr('Enter the 6-digit code.'));
      return;
    }
    await _run(() async {
      final label = _label.text.trim();
      final numbers = await widget.client.add(
        _challengeId!,
        code,
        label: label.isEmpty ? null : label,
      );
      if (mounted) Navigator.of(context).pop(numbers);
    });
  }

  @override
  Widget build(BuildContext context) {
    final enteringCode = _challengeId != null;
    return SiteScaffold(
      appBar: PageAppBar(title: Text(tr('Add a number'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (!enteringCode) ...[
              TextField(
                key: const Key('loginNumberPhone'),
                controller: _phone,
                enabled: !_busy,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[\d\s+\-]')),
                  LengthLimitingTextInputFormatter(16),
                ],
                decoration: InputDecoration(
                  labelText: tr('Their mobile number'),
                  prefixText: '+91 ',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('loginNumberLabel'),
                controller: _label,
                enabled: !_busy,
                textCapitalization: TextCapitalization.words,
                inputFormatters: [LengthLimitingTextInputFormatter(30)],
                decoration: InputDecoration(
                  labelText: tr('Whose number is it? (optional)'),
                  hintText: tr('Wife, Father, Ravi…'),
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _sendCode(),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'We will send a code to this number, so keep that phone near you. If the number already has an account that was never used to order, that account is closed, with any name and address saved in it.',
                ),
                style: TextStyle(color: Colors.black54, height: 1.4),
              ),
            ] else ...[
              Text(
                tr('Ask for the 6-digit code we sent to {phone}.', {
                  'phone': phoneText(_sentTo),
                }),
                style: const TextStyle(fontSize: 16, height: 1.4),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('loginNumberCode'),
                controller: _code,
                enabled: !_busy,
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
                onSubmitted: (_) => _confirm(),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const Key('loginNumberError'),
                style: const TextStyle(color: _red),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('loginNumberNext'),
              onPressed: _busy ? null : (enteringCode ? _confirm : _sendCode),
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(50),
              ),
              child: _busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      enteringCode ? tr('Add this number') : tr('Send code'),
                    ),
            ),
            if (enteringCode)
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _challengeId = null;
                            _error = null;
                          }),
                    child: Text(tr('Change number')),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _sendCode(resend: true),
                    child: Text(tr('Resend code')),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
