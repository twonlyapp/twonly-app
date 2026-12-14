// ignore_for_file: constant_identifier_names

import 'package:twonly/core/user_config.dart';

enum SubscriptionPlan {
  Free,
  Tester,
  Family,
  Pro,
  Plus,
}

enum PremiumFeatures {
  RestoreFlames,
  ProApps,
  OnVacation,
  StreakIcon,
  HqImages,
}

const Map<PremiumFeatures, List<SubscriptionPlan>> planPermissions = {
  PremiumFeatures.RestoreFlames: [
    SubscriptionPlan.Family,
    SubscriptionPlan.Plus,
    SubscriptionPlan.Tester,
    SubscriptionPlan.Pro,
  ],
  PremiumFeatures.ProApps: [
    SubscriptionPlan.Family,
    SubscriptionPlan.Plus,
    SubscriptionPlan.Tester,
    SubscriptionPlan.Pro,
  ],
  // Mirrors `vacation_allowed` in Rust, which enforces it.
  PremiumFeatures.OnVacation: [
    SubscriptionPlan.Family,
    SubscriptionPlan.Plus,
    SubscriptionPlan.Tester,
    SubscriptionPlan.Pro,
  ],
  // Only shown on this device, so the app alone enforces it.
  PremiumFeatures.StreakIcon: [
    SubscriptionPlan.Family,
    SubscriptionPlan.Plus,
    SubscriptionPlan.Tester,
    SubscriptionPlan.Pro,
  ],
  // The camera's own photo instead of a screenshot of the preview. Taken on
  // this device, so the app alone enforces it.
  PremiumFeatures.HqImages: [
    SubscriptionPlan.Family,
    SubscriptionPlan.Plus,
    SubscriptionPlan.Tester,
    SubscriptionPlan.Pro,
  ],
};

bool isUserAllowed(SubscriptionPlan plan, PremiumFeatures feature) {
  final allowedPlans = planPermissions[feature] ?? [];
  return allowedPlans.contains(plan);
}

/// Whether the shutter takes HQ images for a user on [subscriptionPlan].
bool hqImagesAllowed(String subscriptionPlan) =>
    isUserAllowed(planFromString(subscriptionPlan), PremiumFeatures.HqImages);

/// Whether the shutter takes HQ images: the [user] switched them on in the
/// camera and the plan still includes them.
bool hqImagesEnabled(UserConfig user) =>
    user.hqImages && hqImagesAllowed(user.subscriptionPlan);

bool isPayingUser(SubscriptionPlan plan) {
  return plan == SubscriptionPlan.Family ||
      plan == SubscriptionPlan.Pro ||
      plan == SubscriptionPlan.Tester;
}

SubscriptionPlan planFromString(String value) {
  final input = value.trim().toLowerCase();
  for (final v in SubscriptionPlan.values) {
    final name = v.name;
    final compareName = name.toLowerCase();
    if (compareName == input) return v;
  }
  return SubscriptionPlan.Free;
}
