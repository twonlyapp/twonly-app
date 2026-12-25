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
  ChatDesign,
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
  // Only shown on this device, so the app alone enforces it.
  PremiumFeatures.ChatDesign: [
    SubscriptionPlan.Family,
    SubscriptionPlan.Plus,
    SubscriptionPlan.Tester,
    SubscriptionPlan.Pro,
  ],
};

/// Mirrors `upload_size_limit` of the server's plans: how many bytes of sent
/// media the server holds for a user at once. An upload counts until every
/// recipient has downloaded it. Every paid plan, Plus included, shares it.
const int freePlanInTransitLimitBytes = 250000000;
const int paidPlanInTransitLimitBytes = 2000000000;

/// Mirrors `memories_size_limit` of the server's plans. It is the only limit
/// in which a Plus user differs from the Pro or Family owner who added them.
const int plusPlanMemoriesLimitBytes = 2000000000;
const int proPlanMemoriesLimitBytes = 25000000000;
const int familyPlanMemoriesLimitBytes = 50000000000;
const int testerPlanMemoriesLimitBytes = 250000000000;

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

/// How many friends a plan's owner can add as Plus users. Mirrors the
/// server's limit of additional accounts per plan.
int plusSpotsFor(SubscriptionPlan plan) => switch (plan) {
  SubscriptionPlan.Pro || SubscriptionPlan.Tester => 1,
  SubscriptionPlan.Family => 4,
  SubscriptionPlan.Free || SubscriptionPlan.Plus => 0,
};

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
