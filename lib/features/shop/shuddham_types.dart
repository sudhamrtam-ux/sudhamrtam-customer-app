import 'package:flutter/material.dart';

import '../../models/product.dart';
import '../../core/lang.dart';

/// The vegetable types in Shop order (owner decisions 2026-12-22/23):
/// cut (also shelled peas and sprouts), whole, bunch (leafy greens and
/// lettuce), piece. A vegetable sold both cut and whole is two
/// products.
const shuddhamTypes = ['cut', 'whole', 'bunch', 'piece'];

/// What customers see for a type; null: a vegetable without one yet.
String shuddhamTypeLabel(String? type) => switch (type) {
  'cut' => tr('Ready cut'),
  'whole' => tr('Whole'),
  'bunch' => tr('Leafy greens'),
  'piece' => tr('By piece'),
  _ => tr('More vegetables'),
};

/// The Shuddham vegetables with buttons All · Ready cut · Whole · Leafy
/// greens · By piece, and under All a heading for each type (owner decision
/// 2026-12-22). Until the owner sets types, just the vegetables, as
/// before.
class ShuddhamTypes extends StatefulWidget {
  const ShuddhamTypes({
    super.key,
    required this.vegetables,
    required this.grid,
  });

  /// One entry per vegetable: its sizes.
  final List<List<Product>> vegetables;

  /// Lays out some of them (the Shop's grid).
  final Widget Function(List<List<Product>> vegetables) grid;

  @override
  State<ShuddhamTypes> createState() => _ShuddhamTypesState();
}

class _ShuddhamTypesState extends State<ShuddhamTypes> {
  static const _green = Color(0xFF82B440);
  static const _ink = Color(0xFF2F4A14);

  /// The chosen button; null: All.
  String? _type;

  /// A type this app does not know yet goes under More vegetables.
  List<List<Product>> _of(String? type) => [
    for (final sizes in widget.vegetables)
      if ((shuddhamTypes.contains(sizes.first.vegetableType)
              ? sizes.first.vegetableType
              : null) ==
          type)
        sizes,
  ];

  @override
  Widget build(BuildContext context) {
    final present = [
      for (final type in [...shuddhamTypes, null])
        if (_of(type).isNotEmpty) type,
    ];
    // No types set yet: nothing to choose between.
    if (present.every((t) => t == null)) return widget.grid(widget.vegetables);
    final chosen = present.contains(_type) ? _type : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final option in <String?>[null, for (final t in present) ?t])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    key: Key('shuddhamType_${option ?? 'all'}'),
                    label: Text(
                      option == null
                          ? tr('All')
                          : '${shuddhamTypeLabel(option)} '
                                '(${_of(option).length})',
                    ),
                    selected: option == chosen,
                    selectedColor: _green.withValues(alpha: 0.25),
                    onSelected: (_) => setState(() => _type = option),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (chosen != null)
          widget.grid(_of(chosen))
        else
          for (final (i, type) in present.indexed) ...[
            if (i > 0) const SizedBox(height: 20),
            Padding(
              key: Key('shuddhamHeading_${type ?? 'none'}'),
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                shuddhamTypeLabel(type),
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold, color: _ink),
              ),
            ),
            widget.grid(_of(type)),
          ],
      ],
    );
  }
}
