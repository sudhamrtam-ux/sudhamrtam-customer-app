import 'package:flutter/material.dart';

import '../../models/product.dart';
import '../../core/lang.dart';

/// The vegetables line is called Shuddham (owner decision 2026-12-20).
bool isShuddham(Product product) => isShuddhamCategory(product.category);

bool isShuddhamCategory(String category) =>
    category.toLowerCase().contains('vegetable');

/// The vegetables picture on Home's category card: the food part of the
/// owner's poster, without its words (owner request 2026-12-20).
const String shuddhamCategoryAsset = 'assets/images/vegetables_category.jpg';

/// The heading over the vegetables, in the Shop and on Home. Every
/// vegetable is cleaned (onion and garlic are kept dry, not washed);
/// only those that keep well are cut, so the line below the tagline
/// says that.
class ShuddhamHeading extends StatelessWidget {
  const ShuddhamHeading({super.key, this.onSeeAll});

  /// Opens all vegetables (Home); without it there is no button.
  final VoidCallback? onSeeAll;

  static const _ink = Color(0xFF2F4A14);

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('shuddham-heading'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF3DA),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFCFE0B4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.eco, color: Color(0xFF4F7A1F), size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Shuddham'),
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800, color: _ink),
                ),
                Text(
                  tr('Washed. Cut. Delivered.'),
                  style: TextStyle(fontWeight: FontWeight.w700, color: _ink),
                ),
                const SizedBox(height: 4),
                Text(
                  tr(
                    'Every vegetable is cleaned and ready to cook. Those that stay fresh after cutting come ready cut.',
                  ),
                  style: TextStyle(fontSize: 12.5, color: _ink, height: 1.3),
                ),
              ],
            ),
          ),
          if (onSeeAll != null)
            TextButton(
              key: const Key('shuddham-see-all'),
              onPressed: onSeeAll,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF4F7A1F),
              ),
              child: Text(
                tr('See all'),
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            )
          else
            const SizedBox(width: 8),
        ],
      ),
    );
  }
}
