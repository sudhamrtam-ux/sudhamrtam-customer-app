import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/sudhamrtam_app.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../core/widgets/site_layout.dart';
import '../../services/returns_api_client.dart';
import '../shop/product_image.dart';
import '../../core/lang.dart';

/// The words customers read about the reply time (owner request
/// 2026-12-26), on return requests and help queries.
String get replyTimeText => tr("We'll reply within 24–48 hours.");

/// The server takes photos up to this size (`MAX_PHOTO_BYTES`).
const maxReturnPhotoBytes = 300 * 1024;
const maxReturnPhotos = 3;

/// Takes or chooses a photo, made small enough to upload; null if the
/// customer cancelled. Tests replace it.
Future<Uint8List?> Function(ImageSource source) pickReturnPhoto =
    (source) async {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 70,
      );
      return file?.readAsBytes();
    };

/// What was wrong, in the order shown, as the customer reads it.
Map<String, String> get returnProblems => <String, String>{
  'damaged': tr('Damaged or leaking'),
  'bad_quality': tr('Not good (taste, smell, quality)'),
  'wrong_item': tr('Wrong item'),
  'missing_item': tr('Missing'),
  'expired': tr('Expired or stale'),
  'other': tr('Something else'),
};

/// Why an item cannot be asked about, as the customer reads it.
String notReturnableText(String reason) => switch (reason) {
  'fresh_dairy' =>
    tr(
      "Fresh Dairy items can't be returned in the app. Please message us "
      'in Help & Support.',
    ),
  'too_late' => tr('More than 24 hours since it was delivered.'),
  'not_delivered' => tr('Not delivered yet.'),
  'already_asked' => tr('You have already asked about this.'),
  _ => tr('This item cannot be asked about.'),
};

/// "Return or replace items" (owner decisions 2026-12-26): within 24
/// hours of delivery, with 1-3 photos; Fresh Dairy is not offered.
/// Pops true once a request is sent.
class ReturnRequestScreen extends StatefulWidget {
  const ReturnRequestScreen({
    super.key,
    required this.orderId,
    this.orderRef,
    this.api,
  });

  final String orderId;
  final String? orderRef;

  /// For tests; else the app's returns client.
  final ReturnsApiClient? api;

  @override
  State<ReturnRequestScreen> createState() => _ReturnRequestScreenState();
}

class _ReturnRequestScreenState extends State<ReturnRequestScreen> {
  static const _brand = Color(0xFF82B440);
  static const _dark = Color(0xFF3F6A14);
  static const _border = Color(0xFFD5D9D9);

  ReturnsApiClient? get _api => widget.api ?? sudhamrtamReturns;

  List<ReturnableLine>? _lines;
  String? _loadError;

  /// Chosen items: line number to quantity.
  final Map<int, int> _chosen = {};
  String _wants = 'refund';
  String? _problem;
  final _note = TextEditingController();
  final List<Uint8List> _photos = [];

  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = _api;
    if (api == null) {
      setState(() => _loadError = tr('Returns need the internet and sign-in.'));
      return;
    }
    setState(() => _loadError = null);
    try {
      final lines = await api.returnable(widget.orderId);
      if (!mounted) return;
      setState(() {
        _lines = lines;
        // One item that can be asked about: chosen already.
        final open = lines.where((l) => l.canAsk).toList();
        if (open.length == 1) _chosen[open.single.lineNo] = 1;
      });
    } on ReturnsException catch (e) {
      if (mounted) setState(() => _loadError = tr(e.message));
    }
  }

  Future<void> _addPhoto(ImageSource source) async {
    final bytes = await pickReturnPhoto(source);
    if (bytes == null || !mounted) return;
    if (bytes.length > maxReturnPhotoBytes) {
      setState(
        () => _error = tr('That photo is too large. Please try another one.'),
      );
      return;
    }
    setState(() {
      _photos.add(bytes);
      _error = null;
    });
  }

  /// What still has to be filled in; null when it can be sent.
  String? get _missing {
    if (_chosen.isEmpty) return tr('Choose the items.');
    if (_problem == null) return tr('Say what was wrong.');
    if (_problem == 'other' && _note.text.trim().isEmpty) {
      return tr('Please type what was wrong.');
    }
    if (_photos.isEmpty) return tr('Add at least one photo.');
    return null;
  }

  Future<void> _send() async {
    final api = _api;
    final missing = _missing;
    if (api == null || _sending) return;
    if (missing != null) {
      setState(() => _error = missing);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final sent = await api.ask(
        widget.orderId,
        items: Map.of(_chosen),
        wants: _wants,
        problem: _problem!,
        note: _note.text,
        photos: List.of(_photos),
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('return-sent'),
          icon: const Icon(Icons.check_circle, color: _brand, size: 48),
          title: Text(tr('Request sent')),
          content: Text(
            '${tr('We have your request about {items}.', {'items': sent.items.map((i) => i.productName).join(', ')})} '
            '$replyTimeText ${tr('You can follow it under Returns.')}',
          ),
          actions: [
            FilledButton(
              key: const Key('return-sent-ok'),
              onPressed: () => Navigator.pop(context),
              style: FilledButton.styleFrom(backgroundColor: _brand),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ReturnsException catch (e) {
      if (mounted) setState(() => _error = tr(e.message));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _section(String title, Widget child, {String? hint}) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: _dark,
          ),
        ),
        if (hint != null) ...[
          const SizedBox(height: 2),
          Text(hint, style: const TextStyle(color: Colors.black54)),
        ],
        const SizedBox(height: 10),
        child,
      ],
    ),
  );

  Widget _itemRow(ReturnableLine line) {
    final chosen = _chosen[line.lineNo];
    final can = line.canAsk;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            key: Key('return-item-${line.lineNo}'),
            value: chosen != null,
            activeColor: _brand,
            onChanged: can
                ? (on) => setState(() {
                    if (on == true) {
                      _chosen[line.lineNo] = 1;
                    } else {
                      _chosen.remove(line.lineNo);
                    }
                    _error = null;
                  })
                : null,
          ),
          SizedBox.square(
            dimension: 56,
            child: Opacity(
              opacity: can ? 1 : 0.5,
              child: ProductImage(
                productId: line.productId,
                icon: Icons.shopping_basket_outlined,
                iconSize: 28,
                borderRadius: 8,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.productName,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                    color: can ? Colors.black87 : Colors.black45,
                  ),
                ),
                Text(
                  '${line.unitLabel} × ${line.quantity}',
                  style: const TextStyle(color: Colors.black54),
                ),
                if (!can && line.notReturnable != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      notReturnableText(line.notReturnable!),
                      key: Key('not-returnable-${line.lineNo}'),
                      style: const TextStyle(
                        color: Color(0xFF8D6E00),
                        fontSize: 13,
                      ),
                    ),
                  ),
                if (chosen != null && line.returnableQty > 1)
                  Row(
                    children: [
                      Text(tr('How many?')),
                      IconButton(
                        key: Key('return-less-${line.lineNo}'),
                        onPressed: chosen > 1
                            ? () => setState(
                                () => _chosen[line.lineNo] = chosen - 1,
                              )
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text(
                        '$chosen',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        key: Key('return-more-${line.lineNo}'),
                        onPressed: chosen < line.returnableQty
                            ? () => setState(
                                () => _chosen[line.lineNo] = chosen + 1,
                              )
                            : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _photoRow() {
    final phone =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final full = _photos.length >= maxReturnPhotos;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_photos.isNotEmpty)
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (i, p) in _photos.indexed)
                Stack(
                  key: Key('return-photo-$i'),
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        p,
                        width: 96,
                        height: 96,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 96,
                          height: 96,
                          color: const Color(0xFFEFEFEF),
                          child: const Icon(Icons.photo_outlined),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 2,
                      top: 2,
                      child: InkWell(
                        key: Key('return-photo-remove-$i'),
                        onTap: () => setState(() => _photos.removeAt(i)),
                        child: const CircleAvatar(
                          radius: 12,
                          backgroundColor: Colors.black54,
                          child: Icon(
                            Icons.close,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        if (_photos.isNotEmpty) const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            if (phone)
              OutlinedButton.icon(
                key: const Key('return-take-photo'),
                onPressed: full ? null : () => _addPhoto(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(tr('Take photo')),
              ),
            OutlinedButton.icon(
              key: const Key('return-choose-photo'),
              onPressed: full ? null : () => _addPhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(tr('Choose photo')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _form(List<ReturnableLine> lines) {
    final anyOpen = lines.any((l) => l.canAsk);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF3F8EA),
            border: Border.all(color: const Color(0xFFCFE3B1)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.info_outline, color: _dark),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${tr('Something not right? Tell us within 24 hours of delivery, with a photo.')} '
                  '$replyTimeText',
                  key: const Key('return-reply-time'),
                ),
              ),
            ],
          ),
        ),
        _section(
          tr('Which items?'),
          Column(children: [for (final l in lines) _itemRow(l)]),
        ),
        if (anyOpen) ...[
          _section(
            tr('What would you like?'),
            SegmentedButton<String>(
              key: const Key('return-wants'),
              segments: [
                ButtonSegment(
                  value: 'refund',
                  label: Text(tr('Refund')),
                  icon: Icon(Icons.currency_rupee),
                ),
                ButtonSegment(
                  value: 'replacement',
                  label: Text(tr('Replacement')),
                  icon: Icon(Icons.autorenew),
                ),
              ],
              selected: {_wants},
              onSelectionChanged: (s) => setState(() => _wants = s.first),
            ),
          ),
          _section(
            tr('What was wrong?'),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final e in returnProblems.entries)
                      ChoiceChip(
                        key: Key('return-problem-${e.key}'),
                        label: Text(e.value),
                        selected: _problem == e.key,
                        selectedColor: const Color(0xFFDCEBC6),
                        onSelected: (_) => setState(() {
                          _problem = e.key;
                          _error = null;
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('return-note'),
                  controller: _note,
                  maxLines: 3,
                  maxLength: 500,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: _problem == 'other'
                        ? tr('Please tell us what was wrong')
                        : tr('Tell us more (optional)'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          _section(
            tr('Photos'),
            _photoRow(),
            hint: tr(
              'At least 1, up to {n}: the item, the label or the package.',
              {'n': maxReturnPhotos},
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                _error!,
                key: const Key('return-error'),
                style: const TextStyle(color: Color(0xFFB3261E)),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const Key('return-send'),
              onPressed: _sending ? null : _send,
              style: FilledButton.styleFrom(
                backgroundColor: _brand,
                minimumSize: const Size.fromHeight(48),
                shape: const StadiumBorder(),
              ),
              child: Text(_sending ? tr('Sending…') : tr('Send request')),
            ),
          ),
        ] else
          Text(
            tr(
              'None of these items can be asked about in the app now. Please message us in Help & Support.',
            ),
            key: Key('return-none'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = _lines;
    return SiteScaffold(
      appBar: PageAppBar(
        title: Text(
          widget.orderRef == null
              ? tr('Return or replace items')
              : tr('Return or replace · {orderRef}', {
                  'orderRef': widget.orderRef,
                }),
        ),
      ),
      body: _loadError != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_loadError!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _load,
                      child: Text(tr('Try again')),
                    ),
                  ],
                ),
              ),
            )
          : lines == null
          ? const Center(child: CircularProgressIndicator(color: _brand))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: _form(lines),
                ),
              ),
            ),
    );
  }
}
