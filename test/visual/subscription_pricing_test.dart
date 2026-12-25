import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:twonly/src/model/purchasable_product.model.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/visual/views/settings/subscription/subscription.view.dart';

PurchasableProduct product(
  String id,
  double price, {
  String currency = 'EUR',
}) => PurchasableProduct(
  ProductDetails(
    id: id,
    title: id,
    description: '',
    price: '$price',
    rawPrice: price,
    currencyCode: currency,
  ),
);

void main() {
  test('Plus spots per plan', () {
    expect(plusSpotsFor(SubscriptionPlan.Free), 0);
    expect(plusSpotsFor(SubscriptionPlan.Plus), 0);
    expect(plusSpotsFor(SubscriptionPlan.Pro), 1);
    expect(plusSpotsFor(SubscriptionPlan.Tester), 1);
    expect(plusSpotsFor(SubscriptionPlan.Family), 4);
  });

  test('per person price shares the year among owner and Plus users', () {
    final family = product('family_yearly', 60);
    expect(perPersonMonthlyPrice(SubscriptionPlan.Family, family), 1);
    final pro = product('pro_yearly', 24);
    expect(perPersonMonthlyPrice(SubscriptionPlan.Pro, pro), 1);
  });

  test('yearly saving compared with paying monthly', () {
    final yearly = product('pro_yearly', 30);
    expect(yearlySavingPercent(yearly, product('pro_monthly', 5)), 50);
    // A saving below 5% is not worth pointing out.
    expect(yearlySavingPercent(yearly, product('pro_monthly', 2.6)), isNull);
    // Prices in different currencies cannot be compared.
    expect(
      yearlySavingPercent(yearly, product('pro_monthly', 5, currency: 'USD')),
      isNull,
    );
    expect(yearlySavingPercent(yearly, product('pro_monthly', 0)), isNull);
  });
}
