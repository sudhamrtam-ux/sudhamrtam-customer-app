import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sudhamrtam_customer_app/features/home/combo_price_table.dart';
import 'package:sudhamrtam_customer_app/features/home/offer_tile.dart';

/// The combo's price table (owner request 2026-12-02): the products,
/// the total, the discount and what the customer pays.
void main() {
  // The owner's oils combo: four 1 kg oils, 8% off.
  Widget table(Color ink) => ComboPriceTable(
    lines: const [
      ComboPriceLine(
        name: 'Coconut Oil 1 kg',
        quantity: 1,
        unitPricePaise: 60000,
      ),
      ComboPriceLine(
        name: 'Groundnut Oil 1 kg',
        quantity: 1,
        unitPricePaise: 50000,
      ),
      ComboPriceLine(
        name: 'Sesame Oil 1 kg',
        quantity: 1,
        unitPricePaise: 55000,
      ),
      ComboPriceLine(
        name: 'Sunflower Oil 1 kg',
        quantity: 2,
        unitPricePaise: 24500,
      ),
    ],
    fullPaise: 214000,
    savingsPaise: 17120,
    pricePaise: 196880,
    discountLabel: '8% off',
    ink: ink,
  );

  String text(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  Widget tile({required double width, required double height}) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          height: height,
          child: Builder(
            builder: (context) => ComboTile(
              colour: const Color(0xFF2E6B1F),
              headline: '8% off',
              title: 'Wood-Churned Purity',
              tag: 'Oils',
              items: const [],
              price: '₹1,968.80',
              fullPrice: '₹2,140.00',
              footnote: 'Ends 6 Dec',
              details: table,
              onDetails: () => showComboPriceDetails(
                context,
                title: 'Wood-Churned Purity',
                table: table,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('each product, the total, the discount and the price', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: table(Colors.black))),
    );
    expect(find.text('Coconut Oil 1 kg'), findsOneWidget);
    // 2 × ₹245 = ₹490 on its own line.
    expect(find.text('₹245.00'), findsOneWidget);
    expect(find.text('₹490.00'), findsOneWidget);
    expect(find.text('₹2,140.00'), findsOneWidget);
    expect(find.text('Offer discount (8% off)'), findsOneWidget);
    expect(text(tester, 'combo-price-discount'), '− ₹171.20');
    expect(text(tester, 'combo-price-pay'), '₹1,968.80');
  });

  testWidgets('a wide tile shows the table; no link needed', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(tile(width: 760, height: 300));
    expect(find.byKey(const Key('combo-price-table')), findsOneWidget);
    expect(find.byKey(const Key('combo-price-details')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tall tile (phone): Price details opens the table', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(tile(width: 360, height: 520));
    expect(find.byKey(const Key('combo-price-table')), findsNothing);
    await tester.tap(find.byKey(const Key('combo-price-details')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('combo-price-sheet')), findsOneWidget);
    expect(find.text('How the offer price is worked out'), findsOneWidget);
    expect(text(tester, 'combo-price-pay'), '₹1,968.80');
    expect(tester.takeException(), isNull);
  });
}
