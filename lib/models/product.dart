import 'package:flutter/material.dart';

class Product {
  final String id;
  final String name;
  final String category;
  final String description;
  final double price;
  final String unit;
  final IconData icon;

  /// False when the product is not sold in the selected
  /// delivery area (or is unknown). Such products may stay
  /// in the cart but block checkout.
  final bool isAvailable;

  /// At most this many in the cart (a combo offer's limit per
  /// order); null: the cart's own limit.
  final int? maxQuantity;

  /// How many are left, as the owner typed it (owner request
  /// 2026-12-02); null: not counted. At 0 the server sends the product
  /// as not available.
  final int? stockLeft;

  /// Ordered before this hour (India time) for the next morning when
  /// it closes before the shop: 19 for vegetables (2026-12-20); null:
  /// the shop's closing time.
  final int? cutoffHourIst;

  /// Vegetables only (owner requests 2026-12-22/23): 'cut', 'whole',
  /// 'bunch' or 'piece', shown as Ready cut, Whole, Leafy greens and By
  /// piece; null: not set.
  final String? vegetableType;

  const Product({
    required this.id,
    required this.name,
    required this.category,
    required this.description,
    required this.price,
    required this.unit,
    required this.icon,
    this.isAvailable = true,
    this.maxQuantity,
    this.stockLeft,
    this.cutoffHourIst,
    this.vegetableType,
  });

  /// Placeholder for a saved cart item whose product is
  /// no longer known. Keeps the item visible instead of
  /// silently deleting it; checkout is blocked until the
  /// customer removes it.
  factory Product.unknown(String id) {
    return Product(
      id: id,
      name: 'Unavailable product',
      category: 'Unavailable',
      description: 'This product is no longer available.',
      price: 0,
      unit: '-',
      icon: Icons.help_outline,
      isAvailable: false,
    );
  }

  Product copyWith({double? price, bool? isAvailable}) {
    return Product(
      id: id,
      name: name,
      category: category,
      description: description,
      price: price ?? this.price,
      unit: unit,
      icon: icon,
      isAvailable: isAvailable ?? this.isAvailable,
      maxQuantity: maxQuantity,
      stockLeft: stockLeft,
      cutoffHourIst: cutoffHourIst,
      vegetableType: vegetableType,
    );
  }
}

/// Icon for a product that came from the server, which
/// does not send icons. Matches the built-in catalog.
IconData productIconFor(String productId, String category) {
  switch (productId) {
    case 'buffalo_milk':
    case 'cow_milk':
      return Icons.local_drink_outlined;
    case 'curd':
      return Icons.breakfast_dining_outlined;
    case 'raw_honey':
      return Icons.spa_outlined;
  }

  switch (category) {
    case 'Wood-Pressed Oils':
      return Icons.water_drop_outlined;
    case 'Ghee':
      return Icons.soup_kitchen_outlined;
    case 'Fresh Dairy':
      return Icons.egg_alt_outlined;
  }

  if (category.toLowerCase().contains('vegetable')) return Icons.eco_outlined;

  return Icons.shopping_basket_outlined;
}
