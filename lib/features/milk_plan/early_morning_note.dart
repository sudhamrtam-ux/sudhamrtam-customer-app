import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../database/customer_address_database_service.dart';
import '../../models/customer_address.dart';
import '../../services/account_sync_service.dart';
import '../account/address_location_gate.dart';
import '../../core/lang.dart';

/// Asked when a customer switches on Early morning (owner request
/// 2026-12-02): how to leave the milk before sunrise. Saved as the milk
/// address's delivery note, which delivery partners see on the stop.
typedef EarlyMorningNoteAsk = Future<void> Function(BuildContext context);

/// Quick choices, in the words partners read on the stop: saved in
/// English, shown in the customer's language.
const earlyMorningChoices = [
  "Don't ring the bell",
  'Ring the bell',
  'Leave at the door',
  'Hang the bag on the door handle',
  'Leave with security',
  'Put in my milk box',
];

/// The raw-milk warning (owner request 2026-12-07): early morning milk
/// is raw and should be boiled soon after it arrives. Shown in the
/// Early morning popup and on the Early morning card of a milk plan.
class RawMilkNote extends StatelessWidget {
  const RawMilkNote({super.key});

  static String get title => tr('This is raw milk');
  static String get body => tr(
    'Please boil it as soon as possible, preferably within 3 hours of delivery.',
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('raw-milk-note'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4D6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE0A100)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.local_fire_department_outlined,
            color: Color(0xFFB26A00),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$title. ',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  TextSpan(text: body),
                ],
              ),
              style: TextStyle(color: Color(0xFF5A3A00), height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

/// The delivery note's limit (the server's too).
const deliveryNoteMaxLength = 200;

/// [note] split into the quick choices it has and the rest.
({Set<String> choices, String other}) splitDeliveryNote(String? note) {
  var rest = note?.trim() ?? '';
  final choices = <String>{};
  for (final choice in earlyMorningChoices) {
    final at = rest.indexOf(choice);
    if (at < 0) continue;
    choices.add(choice);
    rest = rest.replaceRange(at, at + choice.length, '');
  }
  final other = rest
      .split(RegExp(r'\s*\.\s*'))
      .where((part) => part.trim().isNotEmpty)
      .join('. ');
  return (choices: choices, other: other);
}

/// "Don't ring the bell. Leave at the door. Gate code 1234"; null when
/// nothing is chosen.
String? joinDeliveryNote(Set<String> choices, String other) {
  final parts = [
    for (final choice in earlyMorningChoices)
      if (choices.contains(choice)) choice,
    if (other.trim().isNotEmpty) other.trim(),
  ];
  if (parts.isEmpty) return null;
  final note = parts.join('. ');
  return note.length > deliveryNoteMaxLength
      ? note.substring(0, deliveryNoteMaxLength)
      : note;
}

/// The popup: gives back the new note ('' to clear), or null for Skip.
Future<String?> showEarlyMorningNoteDialog(
  BuildContext context, {
  String? current,
}) => showDialog<String>(
  context: context,
  builder: (_) => _EarlyMorningNoteDialog(current: current),
);

/// The app's default: asks for the milk address (default, else the
/// first) and saves the answer through the account, so a signed-in
/// customer's note reaches the server. Without a saved address it asks
/// nothing: the address form has the same note.
Future<void> askEarlyMorningNote(BuildContext context) async {
  final List<CustomerAddress> addresses;
  try {
    addresses = await CustomerAddressDatabaseService.instance
        .getAddressesByCustomerId(AccountSyncService.localCustomerId);
  } catch (_) {
    return;
  }
  final address = milkAddress(addresses);
  if (address == null || !context.mounted) return;
  final note = await showEarlyMorningNoteDialog(
    context,
    current: address.deliveryNote,
  );
  if (note == null || note == (address.deliveryNote ?? '')) return;
  try {
    await sudhamrtamAccount.saveAddress(
      address.copyWith(
        deliveryNote: note.isEmpty ? null : note,
        clearDeliveryNote: note.isEmpty,
        updatedAt: DateTime.now(),
      ),
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Your delivery instructions were not saved. You can add them in Account, Saved addresses.',
            ),
          ),
        ),
      );
    }
  }
}

class _EarlyMorningNoteDialog extends StatefulWidget {
  const _EarlyMorningNoteDialog({this.current});

  final String? current;

  @override
  State<_EarlyMorningNoteDialog> createState() =>
      _EarlyMorningNoteDialogState();
}

class _EarlyMorningNoteDialogState extends State<_EarlyMorningNoteDialog> {
  late final Set<String> _choices;
  late final TextEditingController _other;

  @override
  void initState() {
    super.initState();
    final split = splitDeliveryNote(widget.current);
    _choices = split.choices;
    _other = TextEditingController(text: split.other);
  }

  @override
  void dispose() {
    _other.dispose();
    super.dispose();
  }

  void _toggle(String choice, bool on) => setState(() {
    if (!on) {
      _choices.remove(choice);
      return;
    }
    _choices.add(choice);
    // One of each pair.
    const opposite = {
      "Don't ring the bell": 'Ring the bell',
      'Ring the bell': "Don't ring the bell",
    };
    final other = opposite[choice];
    if (other != null) _choices.remove(other);
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('em-note-dialog'),
      title: Text(tr('Early morning delivery')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('We come before sunrise. How should we leave your milk?')),
            const SizedBox(height: 12),
            const RawMilkNote(),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, choice) in earlyMorningChoices.indexed)
                  FilterChip(
                    key: Key('em-choice-$i'),
                    label: Text(tr(choice)),
                    selected: _choices.contains(choice),
                    onSelected: (on) => _toggle(choice, on),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('em-note-other'),
              controller: _other,
              maxLength: 120,
              decoration: InputDecoration(
                labelText: tr('Anything else (optional)'),
                hintText: 'e.g. Gate code 1234, second floor',
                border: OutlineInputBorder(),
              ),
            ),
            Text(
              tr(
                'Our delivery partner sees this on your stop. You can change it any time in Account, Saved addresses.',
              ),
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('em-note-skip'),
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Skip')),
        ),
        FilledButton(
          key: const Key('em-note-save'),
          onPressed: () => Navigator.pop(
            context,
            joinDeliveryNote(_choices, _other.text) ?? '',
          ),
          child: Text(tr('Save')),
        ),
      ],
    );
  }
}
