import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../core/widgets/site_layout.dart';
import '../../models/catalog_repository.dart';
import '../../models/product.dart';
import '../../models/order_cutoff.dart';
import 'product_details_screen.dart';
import 'product_image.dart';
import 'shuddham_heading.dart';
import 'shuddham_types.dart';
import '../../core/lang.dart';

const _green = Color(0xFF82B440);

class ShopScreen extends StatelessWidget {
  const ShopScreen({
    super.key,
    this.catalog,
    this.category,
    this.onCategoryChanged,
    this.footer,
  });

  /// The website's footer, below the products (wide screens only).
  final Widget? footer;

  /// Optional override for tests; defaults to the app catalog.
  final CatalogRepository? catalog;

  /// Shows only this category (null: all products).
  final String? category;

  /// Called when the customer picks a category chip. Without it
  /// the chips are hidden.
  final ValueChanged<String?>? onCategoryChanged;

  @override
  Widget build(BuildContext context) {
    final repository = catalog ?? sudhamrtamCatalog;

    return AnimatedBuilder(
      animation: repository,
      builder: (context, _) {
        final allProducts = repository.products;
        final categories = <String>{
          for (final product in allProducts) product.category,
        }.toList();
        // A category that no longer exists falls back to all.
        final selected = categories.contains(category) ? category : null;
        // One card per product; its sizes are chosen on its page.
        final products = productsByName(
          selected == null
              ? allProducts
              : allProducts.where((p) => p.category == selected).toList(),
        );
        final others = [
          for (final sizes in products)
            if (!isShuddham(sizes.first)) sizes,
        ];
        final vegetables = [
          for (final sizes in products)
            if (isShuddham(sizes.first)) sizes,
        ];

        return SafeArea(
          child: RefreshIndicator(
            color: _green,
            onRefresh: repository.refresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: sitePagePadding(
                    context,
                    top: isWideSite(context) ? 24 : 16,
                    bottom: isWideSite(context) ? 40 : 16,
                  ),
                  sliver: SliverList.list(
                    children: [
                      Text(
                        tr('Our Products'),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        tr(
                          'Discover pure dairy, wood-pressed oils and natural honey.',
                        ),
                      ),
                      if (repository.canUseServer)
                        _CatalogStatus(repository: repository),
                      if (onCategoryChanged != null &&
                          categories.length > 1) ...[
                        const SizedBox(height: 16),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final option in <String?>[
                                null,
                                ...categories,
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    key: Key('shopCategory_${option ?? 'all'}'),
                                    label: Text(option ?? tr('All')),
                                    selected: option == selected,
                                    selectedColor: _green.withValues(
                                      alpha: 0.25,
                                    ),
                                    onSelected: (_) =>
                                        onCategoryChanged!(option),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      if (products.isEmpty)
                        Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            tr('No products are available yet.'),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else ...[
                        if (others.isNotEmpty) _grid(context, others),
                        // The vegetables line under its own name (owner
                        // request 2026-12-20).
                        if (vegetables.isNotEmpty) ...[
                          if (others.isNotEmpty) const SizedBox(height: 28),
                          const ShuddhamHeading(),
                          const SizedBox(height: 16),
                          // Ready cut, Whole, Leafy greens (2026-12-22).
                          ShuddhamTypes(
                            vegetables: vegetables,
                            grid: (shown) => _grid(context, shown),
                          ),
                        ],
                      ],
                      const SizedBox(height: 20),
                      Center(
                        child: Text(
                          tr('Pure • Natural • Traditional'),
                          style: TextStyle(
                            color: _green,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (footer != null)
                  SliverFillRemaining(
                    // A short page: the footer still sits at the bottom.
                    hasScrollBody: false,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: footer,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _grid(BuildContext context, List<List<Product>> products) =>
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: products.length,
        // Phones: two a row. A website: four or more, at a normal size.
        gridDelegate: isWideSite(context)
            ? const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 290,
                crossAxisSpacing: 20,
                mainAxisSpacing: 20,
                childAspectRatio: 0.74,
              )
            : const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.68,
              ),
        itemBuilder: (context, index) => _ProductCard(sizes: products[index]),
      );
}

// =====================================================
// CATALOG STATUS
// =====================================================

class _CatalogStatus extends StatelessWidget {
  const _CatalogStatus({required this.repository});

  final CatalogRepository repository;

  @override
  Widget build(BuildContext context) {
    final String? text;

    if (repository.isRefreshing) {
      text = tr('Updating prices…');
    } else if (repository.lastRefreshError != null) {
      text = repository.source == CatalogSource.cached
          ? tr('Could not reach the server. Showing saved prices.')
          : tr('Could not reach the server. Showing standard prices.');
    } else {
      text = null;
    }

    if (text == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, color: Colors.black54),
      ),
    );
  }
}

// =====================================================
// PRODUCT CARD
// =====================================================

class _ProductCard extends StatelessWidget {
  const _ProductCard({required this.sizes});

  /// The product in each of its sizes (often just one).
  final List<Product> sizes;

  /// The size shown and opened: the cheapest one on sale.
  Product get product {
    final onSale = sizes.where((p) => p.isAvailable).toList()
      ..sort((a, b) => a.price.compareTo(b.price));
    return onSale.firstOrNull ?? sizes.first;
  }

  @override
  Widget build(BuildContext context) {
    final product = this.product;
    final available = product.isAvailable;
    final sizesOnSale = sizes.where((p) => p.isAvailable).length;
    final color = available ? _green : Colors.grey;

    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => ProductDetailsScreen(
              productId: product.id,
              productName: product.name,
              category: product.category,
              productIcon: product.icon,
              description: product.description,
              unit: product.unit,
              price: product.price,
            ),
          ),
        );
      },
      child: Card(
        color: available ? const Color(0xFFF5F8F0) : const Color(0xFFF2F2F2),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFE1EBCF)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(
                child: Opacity(
                  // Unavailable products look faded.
                  opacity: available ? 1 : 0.4,
                  child: ProductImage(
                    productId: product.id,
                    icon: product.icon,
                    iconColor: color,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                product.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                product.category,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Colors.black54),
              ),
              const SizedBox(height: 6),
              Text(
                !available
                    ? tr('Out of stock')
                    : sizesOnSale > 1
                    ? tr('From ₹{price}', {
                        'price': product.price.toStringAsFixed(0),
                      })
                    : '₹${product.price.toStringAsFixed(0)} / ${product.unit}',
                style: TextStyle(fontWeight: FontWeight.w600, color: color),
              ),
              if (available && (product.stockLeft ?? 0) > 0)
                Text(
                  tr('Only {n} left', {'n': product.stockLeft}),
                  key: Key('stock-left-${product.id}'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFB26A00),
                  ),
                ),
              if (available)
                if (productCutoffText(product, DateTime.now()) case final text?)
                  Text(
                    text,
                    key: Key('cutoff-${product.id}'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF2F4A14),
                    ),
                  ),
              if (sizesOnSale > 1)
                Text(
                  tr('{n} sizes', {'n': sizesOnSale}),
                  key: Key('sizes-${product.id}'),
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
