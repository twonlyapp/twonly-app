import 'package:flutter/foundation.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/services/subscription.service.dart';

/// A [PurchasesProvider] on a fixed [plan], with no store behind it.
class FakePurchases extends ChangeNotifier
    with DiagnosticableTreeMixin
    implements PurchasesProvider {
  FakePurchases([this.plan = SubscriptionPlan.Free]);

  @override
  SubscriptionPlan plan;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
