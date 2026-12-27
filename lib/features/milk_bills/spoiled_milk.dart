/// Spoiled milk is not charged (owner request 2026-12-18): the customer
/// reports a delivered subscription product with a photo, until the end
/// of the next day; Sudhamrtam checks it and takes it off the bill.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/sudhamrtam_app.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../core/widgets/site_layout.dart';
import '../../services/milk_bill_api_client.dart';
import '../support/help_support_screen.dart';
import 'milk_bills_screen.dart';
import '../../core/lang.dart';

const _green = Color(0xFF4E8A1E);
const _pale = Color(0xFFF1F7E8);
const _line = Color(0xFFDCE6D0);
const _amber = Color(0xFF8A6D00);
const _red = Color(0xFFC62828);

/// The largest photo the server takes.
const maxClaimPhotoBytes = 300 * 1024;

/// Takes or chooses the photo, small enough to send on a slow
/// connection; null if the customer cancelled. Tests replace it.
Future<Uint8List?> Function(ImageSource source) pickClaimPhoto =
    (source) async {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 960,
        maxHeight: 960,
        imageQuality: 60,
      );
      return file?.readAsBytes();
    };

/// What can be wrong, as the server knows it.
List<(String, String, IconData)> get claimProblems => [
  ('curdled', tr('Curdled'), Icons.grain),
  ('leaked', tr('Packet leaked'), Icons.water_drop_outlined),
  (
    'bad_smell',
    tr('Bad smell or taste'),
    Icons.sentiment_dissatisfied_outlined,
  ),
  ('other', tr('Something else'), Icons.more_horiz),
];

String _problemLabel(String? problem) =>
    claimProblems.where((p) => p.$1 == problem).firstOrNull?.$2 ?? '';

/// Opens the report form; true once it was sent.
Future<bool> openReportSpoiled(
  BuildContext context, {
  required MilkBillApiClient api,
  required MilkDelivery delivery,
  required MilkDeliveryItem item,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final claim = await Navigator.of(context).push<MilkClaim>(
    MaterialPageRoute(
      builder: (_) =>
          ReportSpoiledScreen(api: api, delivery: delivery, item: item),
    ),
  );
  if (claim == null) return false;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        tr('Sorry about this. We are checking it and will tell you soon.'),
      ),
      behavior: SnackBarBehavior.floating,
    ),
  );
  return true;
}

/// Where a report stands: checking, reimbursed or not, and why.
class ClaimStatus extends StatelessWidget {
  const ClaimStatus({super.key, required this.claim, this.item});

  final MilkClaim claim;

  /// The delivered item, for the units; the claim's own when null.
  final MilkDeliveryItem? item;

  @override
  Widget build(BuildContext context) {
    final approved = claim.approvedQuantity ?? claim.quantity;
    final amount = deliveredAmountText(
      approved,
      item?.measure ?? claim.measure,
      item?.unitLabel ?? claim.unitLabel,
    );
    final (icon, color, title, detail) = claim.isPending
        ? (
            Icons.hourglass_top,
            _amber,
            tr('Reported: we are checking'),
            tr('We will tell you as soon as it is checked.'),
          )
        : claim.isApproved
        ? (
            Icons.verified_outlined,
            _green,
            tr('{amountPaise} reimbursed', {
              'amountPaise': billRupees(claim.amountPaise ?? 0),
            }),
            claim.asCredit
                ? tr('{amount} comes off your next bill.', {'amount': amount})
                : tr('{amount} is not charged on your bill.', {
                    'amount': amount,
                  }),
          )
        : (
            Icons.info_outline,
            _red,
            tr('Not reimbursed'),
            claim.decisionNote ?? tr('Message us in Help & Support.'),
          );
    return Container(
      key: Key('claim-${claim.id}'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: color, fontWeight: FontWeight.bold),
                ),
                Text(detail),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The report: how much, what was wrong and a photo.
class ReportSpoiledScreen extends StatefulWidget {
  const ReportSpoiledScreen({
    super.key,
    required this.api,
    required this.delivery,
    required this.item,
  });

  final MilkBillApiClient api;
  final MilkDelivery delivery;
  final MilkDeliveryItem item;

  @override
  State<ReportSpoiledScreen> createState() => _ReportSpoiledScreenState();
}

class _ReportSpoiledScreenState extends State<ReportSpoiledScreen> {
  late final int _step = widget.item.isPack ? 1 : 250;
  late int _quantity = widget.item.quantityMl;
  String? _problem;
  final _note = TextEditingController();
  Uint8List? _photo;
  String? _error;
  bool _sending = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final bytes = await pickClaimPhoto(source);
      if (bytes == null || !mounted) return;
      setState(() {
        if (bytes.length > maxClaimPhotoBytes) {
          _error = tr(
            'This picture is too large. Please take a photo instead.',
          );
        } else {
          _photo = bytes;
          _error = null;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = tr('Could not use this photo. Try another.'));
      }
    }
  }

  Future<void> _send() async {
    final problem = _problem;
    final photo = _photo;
    final note = _note.text.trim();
    final missing = problem == null
        ? tr('Choose what was wrong.')
        : problem == 'other' && note.isEmpty
        ? tr('Please type what was wrong.')
        : photo == null
        ? tr('Please add a photo, so we can check it quickly.')
        : null;
    if (missing != null) {
      setState(() => _error = missing);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final claim = await widget.api.reportSpoiled(
        date: widget.delivery.date,
        shift: widget.delivery.shift,
        productId: widget.item.productId!,
        quantity: _quantity,
        problem: problem!,
        note: note.isEmpty ? null : note,
        photo: photo!,
      );
      if (mounted) Navigator.of(context).pop(claim);
    } on MilkBillException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = tr(e.message);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final heading = Theme.of(context).textTheme.titleMedium
        ?.copyWith(fontWeight: FontWeight.bold);
    final value = item.priceOf(_quantity);
    return SiteScaffold(
      appBar: PageAppBar(title: Text(tr('Milk not good?'))),
      maxWidth: 640,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${item.productName} ${item.amountText}',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(
              tr('Delivered {date}, {shift}', {
                'date': billDateLabel(widget.delivery.date),
                'shift': billShiftLabel(widget.delivery.shift).toLowerCase(),
              }),
              style: const TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 20),
            Text(tr('What was wrong?'), style: heading),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (id, label, icon) in claimProblems)
                  ChoiceChip(
                    key: Key('problem-$id'),
                    avatar: Icon(icon, size: 18),
                    label: Text(label),
                    selected: _problem == id,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _problem = id),
                  ),
              ],
            ),
            // One choice only: nothing to choose.
            if (item.quantityMl > _step) ...[
              const SizedBox(height: 20),
              Text(tr('How much of it?'), style: heading),
              Row(
                children: [
                  IconButton.filledTonal(
                    key: const Key('spoiled-less'),
                    tooltip: tr('Less'),
                    onPressed: _quantity - _step >= _step
                        ? () => setState(() => _quantity -= _step)
                        : null,
                    icon: const Icon(Icons.remove),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      '${deliveredAmountText(_quantity, item.measure, item.unitLabel)}'
                      '${_quantity == item.quantityMl ? ' ${tr('(all)')}' : ''}',
                      key: const Key('spoiled-quantity'),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton.filledTonal(
                    key: const Key('spoiled-more'),
                    tooltip: tr('More'),
                    onPressed: _quantity + _step <= item.quantityMl
                        ? () => setState(() => _quantity += _step)
                        : null,
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            Text(tr('Photo'), style: heading),
            Text(
              tr('Show the milk and its packet clearly.'),
              style: TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 8),
            if (_photo case final photo?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    photo,
                    key: const Key('spoiled-photo'),
                    height: 220,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('spoiled-camera'),
                  onPressed: _sending ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(
                    _photo == null ? tr('Take a photo') : tr('Take again'),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('spoiled-gallery'),
                  onPressed: _sending ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(tr('Choose from gallery')),
                ),
              ],
            ),
            const SizedBox(height: 20),
            TextField(
              key: const Key('spoiled-note'),
              controller: _note,
              maxLength: 300,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: _problem == 'other'
                    ? tr('What was wrong?')
                    : tr('Anything to add? (optional)'),
                border: const OutlineInputBorder(),
              ),
            ),
            if (value > 0)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _pale,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.verified_outlined, color: _green),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tr(
                          'Once we approve it, you do not pay {value} for it.',
                          {'value': billRupees(value)},
                        ),
                        key: const Key('spoiled-value'),
                      ),
                    ),
                  ],
                ),
              ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error,
                  key: const Key('spoiled-error'),
                  style: const TextStyle(
                    color: _red,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('spoiled-send'),
              onPressed: _sending ? null : _send,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              child: _sending
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : Text(tr('Send to Sudhamrtam')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Delivered today or yesterday: what can be reported, and what was.
class _Recent {
  const _Recent(this.delivery, this.item);

  final MilkDelivery delivery;
  final MilkDeliveryItem item;
}

/// What the server lets the customer report now, newest first.
Future<List<_Recent>> _claimable(MilkBillApiClient api, DateTime now) async {
  String month(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
  final months = {
    month(now),
    month(DateTime(now.year, now.month, now.day - 1)),
  };
  final found = <_Recent>[
    for (final m in months)
      for (final d in (await api.fetchDeliveries(m)).deliveries)
        for (final i in d.items)
          if (i.canClaim && i.productId != null) _Recent(d, i),
  ];
  return found..sort((a, b) => b.delivery.date.compareTo(a.delivery.date));
}

/// On Home and Subscriptions, while a delivery can be reported: milk
/// that was not good is not charged.
class FreshPromiseCard extends StatefulWidget {
  const FreshPromiseCard({super.key, this.api, this.now = DateTime.now});

  /// Defaults to the app's.
  final MilkBillApiClient? api;
  final DateTime Function() now;

  @override
  State<FreshPromiseCard> createState() => _FreshPromiseCardState();
}

class _FreshPromiseCardState extends State<FreshPromiseCard> {
  bool _show = false;

  MilkBillApiClient? get _api => widget.api ?? sudhamrtamMilkBills;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = _api;
    if (api == null || !api.isSignedIn) return;
    try {
      final recent = await _claimable(api, widget.now());
      if (mounted) setState(() => _show = recent.isNotEmpty);
    } on MilkBillException {
      // A help only: Account still has it.
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SpoiledMilkScreen(api: _api, now: widget.now),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    return Card(
      key: const Key('freshPromiseCard'),
      margin: const EdgeInsets.only(bottom: 16),
      color: _pale,
      child: ListTile(
        leading: const Icon(Icons.verified_outlined, color: _green),
        title: Text(
          tr('Milk not good? You do not pay for it'),
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(tr('Send us a photo by the end of the next day.')),
        trailing: const Icon(Icons.chevron_right),
        onTap: _open,
      ),
    );
  }
}

/// The promise, what can be reported now, and every report so far.
class SpoiledMilkScreen extends StatefulWidget {
  const SpoiledMilkScreen({super.key, this.api, this.now = DateTime.now});

  final MilkBillApiClient? api;
  final DateTime Function() now;

  @override
  State<SpoiledMilkScreen> createState() => _SpoiledMilkScreenState();
}

class _SpoiledMilkScreenState extends State<SpoiledMilkScreen> {
  List<_Recent>? _recent;
  List<MilkClaim> _claims = const [];
  String? _error;

  MilkBillApiClient? get _api => widget.api ?? sudhamrtamMilkBills;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = _api;
    if (api == null) {
      setState(() => _error = tr('This needs a connection to Sudhamrtam.'));
      return;
    }
    setState(() => _error = null);
    try {
      final (recent, claims) = await (
        _claimable(api, widget.now()),
        api.fetchClaims(),
      ).wait;
      if (mounted) {
        setState(() {
          _recent = recent;
          _claims = claims;
        });
      }
    } on ParallelWaitError<Object?, (AsyncError?, AsyncError?)> catch (e) {
      final error = (e.errors.$1 ?? e.errors.$2)?.error;
      if (mounted) {
        setState(
          () => _error = error is MilkBillException
              ? tr(error.message)
              : tr('Could not load this. Please try again.'),
        );
      }
    }
  }

  Future<void> _report(_Recent r) async {
    final sent = await openReportSpoiled(
      context,
      api: _api!,
      delivery: r.delivery,
      item: r.item,
    );
    if (sent && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final heading = Theme.of(context).textTheme.titleMedium
        ?.copyWith(fontWeight: FontWeight.bold);
    final recent = _recent;

    Widget step(int n, String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 11,
            backgroundColor: _green,
            child: Text(
              '$n',
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );

    return SiteScaffold(
      appBar: PageAppBar(title: Text(tr('Milk not good?'))),
      maxWidth: 640,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: _pale,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Spoiled milk is never on your bill'),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: _green,
                      ),
                    ),
                    step(1, tr('Send a photo by the end of the next day.')),
                    step(2, tr('We check it and tell you.')),
                    step(3, tr('Once approved, you are not charged for it.')),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              if (_error case final error?)
                Column(
                  children: [
                    Text(error, textAlign: TextAlign.center),
                    TextButton(onPressed: _load, child: Text(tr('Try again'))),
                  ],
                )
              else if (recent == null)
                const Center(child: CircularProgressIndicator())
              else ...[
                Text(tr('Delivered today and yesterday'), style: heading),
                const SizedBox(height: 8),
                if (recent.isEmpty)
                  Text(
                    tr(
                      'Nothing to report now. Your subscription milk shows here once it is delivered.',
                    ),
                    key: Key('nothing-to-report'),
                    style: TextStyle(color: Colors.black54),
                  ),
                for (final r in recent)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      title: Text(
                        '${r.item.productName} ${r.item.amountText}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${billDateLabel(r.delivery.date)}, '
                        '${billShiftLabel(r.delivery.shift).toLowerCase()}',
                      ),
                      trailing: FilledButton.tonal(
                        key: Key(
                          'report-${r.delivery.date}-${r.delivery.shift}-${r.item.productId}',
                        ),
                        onPressed: () => _report(r),
                        child: Text(tr('Report')),
                      ),
                    ),
                  ),
                if (_claims.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(tr('Your reports'), style: heading),
                  const SizedBox(height: 8),
                  for (final c in _claims)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${c.productName} '
                            '${deliveredAmountText(c.quantity, c.measure, c.unitLabel)}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            [
                              if (c.date case final d?) billDateLabel(d),
                              if (c.shift case final s?)
                                billShiftLabel(s).toLowerCase(),
                              _problemLabel(c.problem).toLowerCase(),
                            ].join(', '),
                            style: const TextStyle(color: Colors.black54),
                          ),
                          const SizedBox(height: 6),
                          ClaimStatus(claim: c),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const HelpSupportScreen(),
                      ),
                    ),
                    icon: const Icon(Icons.support_agent_outlined),
                    label: Text(tr('Something else? Help & Support')),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
