import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../core/company.dart';
import '../../models/product.dart';
import 'product_description.dart';
import 'product_image.dart';
import 'quantity_bill.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../core/widgets/site_layout.dart';
import '../../models/order_cutoff.dart';
import '../../core/lang.dart';

class ProductDetailsScreen extends StatefulWidget {
  final String productId;
  final String productName;
  final String category;
  final IconData productIcon;
  final String description;
  final String unit;
  final double price;

  const ProductDetailsScreen({
    super.key,
    required this.productId,
    required this.productName,
    required this.category,
    required this.productIcon,
    required this.description,
    required this.unit,
    required this.price,
  });

  @override
  State<ProductDetailsScreen> createState() => _ProductDetailsScreenState();
}

class _ProductDetailsScreenState extends State<ProductDetailsScreen> {
  int _quantity = 1;

  /// The most of this product one cart may hold: its stock left when
  /// the owner counts it (2026-12-02), else 10.
  int get _maxQuantity =>
      sudhamrtamCatalog.productById(widget.productId)?.maxQuantity ??
      _defaultMaxQuantity;
  static const _defaultMaxQuantity = 10;

  /// "Only 5 left" when the stock sets the limit.
  bool get _stockLimited =>
      sudhamrtamCatalog.productById(widget.productId)?.stockLeft != null;

  String get _limitText => _stockLimited
      ? tr('Only {n} left.', {'n': _maxQuantity})
      : tr('At most {n} of one product can be in the cart.', {
          'n': _maxQuantity,
        });

  // Add the selected product and show an accurate message.
  void _addToCart() {
    // Resolve by ID through the catalog, so area prices and
    // server-only products (e.g. Paneer) work.
    final product = sudhamrtamCatalog.productById(widget.productId);

    if (product == null || !product.isAvailable) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              tr('{name} is out of stock right now.', {
                'name': widget.productName,
              }),
            ),
          ),
        );
      return;
    }

    // An unfinished order keeps the cart as it is; the cart says so.
    if (sudhamrtamCart.isCheckoutLocked) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            persist: false,
            content: Text(
              tr(
                'Your last order was not completed. Open the cart to finish or cancel it first.',
              ),
            ),
            action: SnackBarAction(
              label: tr('VIEW CART'),
              onPressed: () => openTab(context, cartTab),
            ),
          ),
        );
      return;
    }

    // Check how many units are already in the cart.
    final existingItems = sudhamrtamCart.items.where(
      (item) => item.product.id == product.id,
    );

    final previousQuantity = existingItems.isEmpty
        ? 0
        : existingItems.first.quantity;

    // Add the selected quantity to the shared cart, never more than the
    // limit (the cart refuses the whole amount when it would go over).
    final max = _maxQuantity;
    // Fewer may be left now than are already in the cart.
    final room = max > previousQuantity ? max - previousQuantity : 0;
    final toAdd = _quantity.clamp(0, room);
    if (toAdd > 0) sudhamrtamCart.addProduct(product, quantity: toAdd);

    // Read the actual quantity after adding.
    final updatedItems = sudhamrtamCart.items.where(
      (item) => item.product.id == product.id,
    );

    final updatedQuantity = updatedItems.isEmpty
        ? 0
        : updatedItems.first.quantity;

    final addedQuantity = updatedQuantity - previousQuantity;

    // Build the correct confirmation message.
    String message;

    if (addedQuantity == 0) {
      message = _stockLimited
          ? tr('Only {n} left of {name}, and they are already in your cart.', {
              'n': max,
              'name': widget.productName,
            })
          : tr('Maximum quantity of {n} reached for {name}.', {
              'n': max,
              'name': widget.productName,
            });
    } else if (addedQuantity < _quantity) {
      message =
          '${tr('{n} unit(s) of {name} added.', {'n': addedQuantity, 'name': widget.productName})} '
          '${_stockLimited ? tr('Only {n} left.', {'n': max}) : tr('Maximum quantity of {n} reached.', {'n': max})}';
    } else {
      message = tr('{name} added to cart (Quantity: {n})', {
        'name': widget.productName,
        'n': addedQuantity,
      });
    }

    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          // Flutter keeps a bar with a button until it is tapped;
          // these close by themselves (2026-12-02).
          persist: false,
          content: Text(message),
          duration: const Duration(seconds: 4),
          action: addedQuantity > 0
              ? SnackBarAction(
                  label: tr('VIEW CART'),
                  onPressed: () => openTab(context, cartTab),
                )
              : null,
        ),
      );
  }

  /// Opens the same product in another size (e.g. honey 250 g).
  void _openSize(Product size) {
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => ProductDetailsScreen(
          productId: size.id,
          productName: size.name,
          category: size.category,
          productIcon: size.icon,
          description: size.description,
          unit: size.unit,
          price: size.price,
        ),
        transitionDuration: Duration.zero,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const brandGreen = Color(0xFF82B440);
    // The same product in other sizes, smallest price first.
    final sizes =
        sudhamrtamCatalog.products
            .where((p) => p.name == widget.productName && p.isAvailable)
            .toList()
          ..sort((a, b) => a.price.compareTo(b.price));

    final wide = isWideSite(context);

    // Product photo (icon when there is none).
    final photo = Container(
      key: const Key('product-photo'),
      height: wide ? null : 300,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFF5F8F0),
        borderRadius: BorderRadius.circular(20),
      ),
      child: ProductImage(
        productId: widget.productId,
        icon: widget.productIcon,
        iconSize: 100,
        borderRadius: 20,
      ),
    );

    final details = <Widget>[
      // Product name
      Text(
        widget.productName,
        style: Theme.of(context).textTheme.headlineMedium
            ?.copyWith(fontWeight: FontWeight.bold),
      ),

      const SizedBox(height: 8),

      // Product category
      Text(
        widget.category,
        style: const TextStyle(
          color: brandGreen,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),

      const SizedBox(height: 8),

      // Packaging unit, or a choice of sizes.
      if (sizes.length > 1)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final size in sizes)
              ChoiceChip(
                key: Key('size-${size.id}'),
                label: Text('${size.unit} · ₹${size.price.toStringAsFixed(0)}'),
                selected: size.id == widget.productId,
                selectedColor: const Color(0xFFE5F0D7),
                // The chosen size stays enabled (a disabled chip is
                // greyed out); tapping it again does nothing.
                onSelected: (_) {
                  if (size.id != widget.productId) _openSize(size);
                },
              ),
          ],
        )
      else
        Text(
          tr('Pack size: {unit}', {'unit': widget.unit}),
          style: const TextStyle(fontSize: 15, color: Colors.black54),
        ),

      const SizedBox(height: 12),

      // Product price
      Text(
        widget.price > 0
            ? tr('Price: ₹{price}', {'price': widget.price.toStringAsFixed(2)})
            : tr('Price to be updated'),
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.bold,
          color: brandGreen,
        ),
      ),
      // Stock left (owner request 2026-12-02).
      if (sudhamrtamCatalog.productById(widget.productId) case final p?)
        if (!p.isAvailable)
          Padding(
            key: Key('details-out-of-stock'),
            padding: EdgeInsets.only(top: 6),
            child: Text(
              tr('Out of stock'),
              style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700),
            ),
          )
        else if ((p.stockLeft ?? 0) > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              tr('Only {n} left', {'n': p.stockLeft}),
              key: const Key('details-stock-left'),
              style: const TextStyle(
                color: Color(0xFFB26A00),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),

      // Vegetables close before the shop (owner decision 2026-12-20).
      if (productCutoffText(
            sudhamrtamCatalog.productById(widget.productId),
            DateTime.now(),
          )
          case final text?)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            text,
            key: const Key('details-cutoff'),
            style: const TextStyle(
              color: Color(0xFF2F4A14),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),

      const SizedBox(height: 20),

      // Quantity selector heading
      Text(
        tr('Select Quantity'),
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.bold),
      ),

      const SizedBox(height: 12),

      // Quantity with the bill next to it (owner request
      // 2026-11-15): price × quantity before adding to the cart.
      ListenableBuilder(
        listenable: sudhamrtamCart,
        builder: (context, _) {
          final price =
              sudhamrtamCatalog.productById(widget.productId)?.price ??
              widget.price;
          // The stock may have dropped since the count was chosen.
          final max = _maxQuantity;
          if (_quantity > max && max > 0) _quantity = max;
          final inCart = sudhamrtamCart.items
              .where((item) => item.product.id == widget.productId)
              .fold(0, (sum, item) => sum + item.quantity);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              QuantityBill(
                quantity: _quantity,
                unitPrice: price,
                unit: widget.unit,
                inCart: inCart,
                maxQuantity: max,
                limitText: _limitText,
                onChanged: (q) => setState(() => _quantity = q),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                key: const Key('add-to-cart'),
                onPressed: _addToCart,
                icon: const Icon(Icons.shopping_cart_outlined),
                label: Text(
                  price > 0
                      ? '${tr('Add to Cart')} · ${billRupees(price * _quantity)}'
                      : tr('Add to Cart'),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: brandGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          );
        },
      ),

      const SizedBox(height: 20),

      // Next to the quantity (owner request 2026-11-15): short,
      // with Read more.
      ProductDescription(description: widget.description),

      const SizedBox(height: 20),

      // Brand values
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFF5F8F0),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(Icons.verified_outlined, color: brandGreen),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Pure • Natural • Traditional'),
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'FSSAI Lic. No. $sudhamrtamFssai',
                    key: Key('productFssai'),
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ];

    return Scaffold(
      appBar: PageAppBar(title: Text(tr('Product Details'))),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: wide
              ? sitePagePadding(context, top: 32, bottom: 40)
              : const EdgeInsets.all(20),
          child: wide
              // A website (owner, 2026-11-24): the photo on the left,
              // everything to choose and buy on the right.
              ? Row(
                  key: const Key('product-wide'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 5,
                      child: AspectRatio(aspectRatio: 1, child: photo),
                    ),
                    const SizedBox(width: 48),
                    Expanded(
                      flex: 6,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: details,
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [photo, const SizedBox(height: 24), ...details],
                ),
        ),
      ),
    );
  }
}
