import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:lottie/lottie.dart' show RenderCache;
import 'package:provider/provider.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/purchasable_product.model.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/elements/better_list_title.element.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/video_recording_budget.dart';
import 'package:twonly/src/visual/views/settings/subscription/additional_users.view.dart';
import 'package:url_launcher/url_launcher.dart';

class SubscriptionView extends StatefulWidget {
  const SubscriptionView({super.key});

  @override
  State<SubscriptionView> createState() => _SubscriptionViewState();
}

class _SubscriptionViewState extends State<SubscriptionView> {
  bool loaded = false;
  bool testerRequested = true;
  FrbPlanBalance? ballance;
  Contact? additionalOwner;
  String? additionalOwnerName;

  @override
  void initState() {
    super.initState();
    unawaited(initAsync());
    // The products are loaded once at startup. Ask the store again if that
    // came back empty, so a temporary failure does not hide the plans forever.
    final purchases = context.read<PurchasesProvider>();
    if (purchases.products.isEmpty &&
        purchases.storeState != StoreState.loading) {
      unawaited(purchases.reloadProducts());
    }
  }

  Future<void> initAsync() async {
    try {
      ballance = await RustApi.loadPlanBalance();
    } catch (_) {
      ballance = null;
    }
    if (ballance != null && ballance!.additionalAccountOwnerId != null) {
      final ownerId = ballance!.additionalAccountOwnerId!;
      final contact = await rust_contacts.getContact(
        id: ownerId,
        transaction: currentDatabaseSession(),
      );
      additionalOwner = contact;
      additionalOwnerName = contact == null
          ? ownerId.toString()
          : getContactDisplayName(contact);
    }
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final currentPlan = context.watch<PurchasesProvider>().plan;
    // Plus users are covered by someone else's plan, so they already have
    // every benefit even though they do not pay themselves.
    final hasBenefits =
        isPayingUser(currentPlan) || currentPlan == SubscriptionPlan.Plus;
    final showPurchaseOptions =
        !isPayingUser(currentPlan) || currentPlan == SubscriptionPlan.Tester;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.lang.settingsSubscription),
      ),
      body: ListView(
        children: [
          _Hero(
            badge: currentPlan == SubscriptionPlan.Free
                ? null
                : currentPlan.name,
            title: hasBenefits
                ? context.lang.subscriptionBenefitsTitleCurrent
                : context.lang.subscriptionBenefitsTitleUpgrade,
          ),
          if (additionalOwnerName != null)
            PlanOwnerCard(
              owner: additionalOwner,
              ownerName: additionalOwnerName!,
            ),
          const _BenefitList(),
          if (isPayingUser(currentPlan)) ...[
            const SizedBox(height: 16),
            PlanCard(plan: currentPlan),
          ],
          if (showPurchaseOptions) ...[
            _SectionHeader(title: context.lang.subscriptionCompareTitle),
            _PlanColumns(onPurchase: initAsync),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
            child: Text(
              context.lang.subscriptionPlusNote(
                _size(plusPlanMemoriesLimitBytes),
              ),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.color.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 30),
          if (isPayingUser(currentPlan) ||
              currentPlan == SubscriptionPlan.Tester) ...[
            BetterListTile(
              icon: FontAwesomeIcons.userPlus,
              text: context.lang.manageAdditionalUsers,
              subtitle: loaded ? Text('${context.lang.open}: 3') : null,
              onTap: () async {
                await context.navPush(
                  AdditionalUsersView(
                    ballance: ballance,
                  ),
                );
                await initAsync();
              },
            ),
            const Divider(),
          ],
          BetterListTile(
            icon: FontAwesomeIcons.fileContract,
            text: context.lang.termsOfService,
            trailing: const FaIcon(
              FontAwesomeIcons.arrowUpRightFromSquare,
              size: 15,
            ),
            onTap: () async {
              await launchUrl(
                Uri.parse('https://twonly.eu/de/legal/agb.html'),
                mode: LaunchMode.externalApplication,
              );
            },
          ),
          BetterListTile(
            leading: const FaIcon(
              FontAwesomeIcons.gavel,
              size: 15,
            ),
            text: context.lang.privacyPolicy,
            trailing: const FaIcon(
              FontAwesomeIcons.arrowUpRightFromSquare,
              size: 15,
            ),
            onTap: () async {
              await launchUrl(
                Uri.parse('https://twonly.eu/de/legal/privacy.html'),
                mode: LaunchMode.externalApplication,
              );
            },
          ),
        ],
      ),
    );
  }
}

/// The owner whose paid plan is covering this account. Tapping it opens their
/// profile, so the plan can be traced back to a person instead of a name in a
/// sentence. An owner who is not (or no longer) a contact still gets the card,
/// just without somewhere to navigate to.
class PlanOwnerCard extends StatelessWidget {
  const PlanOwnerCard({
    required this.owner,
    required this.ownerName,
    super.key,
  });

  final Contact? owner;
  final String ownerName;

  @override
  Widget build(BuildContext context) {
    final owner = this.owner;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Card(
        elevation: 0,
        color: context.color.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: owner == null
              ? null
              : () => context.push(Routes.profileContact(owner.userId)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                AvatarIcon(
                  contactId: owner?.userId,
                  fontSize: 24,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.lang.partOfPaidPlanFrom,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: context.color.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        ownerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                if (owner != null) ...[
                  const SizedBox(width: 3),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: context.color.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Marks the plan the account is actually on, so the card that matters is
/// recognisable without reading any of the copy.
class CurrentPlanBadge extends StatelessWidget {
  const CurrentPlanBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: context.color.primary,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        context.lang.subscriptionCurrentPlanBadge,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: context.color.onPrimary,
        ),
      ),
    );
  }
}

FaIconData planIcon(SubscriptionPlan plan) => switch (plan) {
  SubscriptionPlan.Free => FontAwesomeIcons.circleUser,
  SubscriptionPlan.Plus => FontAwesomeIcons.star,
  SubscriptionPlan.Pro => FontAwesomeIcons.bolt,
  SubscriptionPlan.Family => FontAwesomeIcons.peopleRoof,
  SubscriptionPlan.Tester => FontAwesomeIcons.flask,
};

class PlanCard extends StatefulWidget {
  const PlanCard({
    required this.plan,
    super.key,
    this.onPurchase,
    this.paidMonthly,
    this.compact = false,
  });
  final SubscriptionPlan plan;

  /// Narrow layout for showing two plans side by side: everything stacks,
  /// and the parent provides the spacing around the card.
  final bool compact;
  final Future<void> Function()? onPurchase;
  final bool? paidMonthly;

  @override
  State<PlanCard> createState() => _PlanCardState();
}

String getFormattedPrice(PurchasableProduct product) {
  return product.price;
}

class _PlanCardState extends State<PlanCard> {
  PurchasableProduct? _isLoading;
  Future<void> onButtonPressed(PurchasableProduct? product) async {
    if (widget.onPurchase == null || _isLoading != null) return;
    if (product == null) return;
    setState(() {
      _isLoading = product;
    });
    await context.read<PurchasesProvider>().buy(product);
    await widget.onPurchase!();
    if (!mounted) return;
    setState(() {
      _isLoading = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final purchases = context.watch<PurchasesProvider>();
    final currentPlan = purchases.plan;
    PurchasableProduct? yearlyProduct;
    PurchasableProduct? monthlyProduct;

    for (final product in purchases.products) {
      if (product.id.toLowerCase().startsWith(widget.plan.name.toLowerCase())) {
        if (product.id.toLowerCase().contains('monthly')) {
          monthlyProduct = product;
        } else if (product.id.toLowerCase().contains('yearly')) {
          yearlyProduct = product;
        }
      }
    }

    // Only what sets the plans apart: everything they share is shown once in
    // the benefits above them.
    final (memoriesBytes, plusUsers) = switch (widget.plan) {
      SubscriptionPlan.Family => (familyPlanMemoriesLimitBytes, 4),
      SubscriptionPlan.Tester => (testerPlanMemoriesLimitBytes, 1),
      _ => (proPlanMemoriesLimitBytes, 1),
    };

    final isCurrent = currentPlan == widget.plan;
    final canBuy = widget.onPurchase != null && !isPayingUser(currentPlan);
    final buyable = [?yearlyProduct, ?monthlyProduct];

    final compact = widget.compact;
    final stats = [
      _PlanStat(
        value: _size(memoriesBytes),
        label: context.lang.subscriptionPlanMemories,
      ),
      _PlanStat(
        value: '+$plusUsers',
        label: context.lang.subscriptionPlanPlusUsers(plusUsers),
      ),
    ];
    final priceButtons = [
      for (final product in buyable)
        _PriceButton(
          // The yearly price is the better deal, so it gets the stronger
          // button.
          primary: product == yearlyProduct,
          loading: _isLoading == product,
          onPressed: _isLoading != null ? null : () => onButtonPressed(product),
          label:
              '${getFormattedPrice(product)} / '
              '${product == yearlyProduct ? context.lang.year : context.lang.month}',
        ),
    ];

    return Padding(
      padding: compact
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Container(
        decoration: BoxDecoration(
          color: context.color.surfaceContainer,
          borderRadius: BorderRadius.circular(20),
          border: isCurrent
              ? Border.all(color: context.color.primary, width: 2)
              : null,
        ),
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: compact ? 32 : 40,
                  height: compact ? 32 : 40,
                  decoration: BoxDecoration(
                    color: context.color.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: FaIcon(
                      planIcon(widget.plan),
                      color: context.color.onPrimaryContainer,
                      size: compact ? 15 : 18,
                    ),
                  ),
                ),
                SizedBox(width: compact ? 10 : 12),
                Expanded(
                  child: Text(
                    widget.plan.name,
                    style:
                        (compact
                                ? Theme.of(context).textTheme.titleMedium
                                : Theme.of(context).textTheme.titleLarge)
                            ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                if (isCurrent) const CurrentPlanBadge(),
              ],
            ),
            SizedBox(height: compact ? 12 : 14),
            if (compact) ...[
              stats[0],
              const SizedBox(height: 8),
              stats[1],
              // Keeps the buttons of both cards on one line.
              const Spacer(),
            ] else
              _TileRow(left: stats[0], right: stats[1]),
            if (isCurrent && widget.plan != SubscriptionPlan.Tester) ...[
              const SizedBox(height: 14),
              MyButton(
                variant: MyButtonVariant.secondaryMiddle,
                onPressed: () async {
                  var url = 'https://apps.apple.com/account/subscriptions';
                  if (Platform.isAndroid) {
                    url =
                        'https://play.google.com/store/account/subscriptions?sku=${userService.currentUser.subscriptionPlanIdStore}&package=eu.twonly';
                  }
                  await launchUrl(
                    Uri.parse(url),
                    mode: LaunchMode.externalApplication,
                  );
                },
                child: Text(context.lang.subscriptionManage),
              ),
            ],
            // Side by side the explanation would be cramped, so _PlanColumns
            // shows it once below both cards instead.
            if (canBuy && buyable.isEmpty && !compact) ...[
              const SizedBox(height: 14),
              _PlanUnavailable(
                loading: purchases.storeState == StoreState.loading,
              ),
            ],
            if (canBuy && buyable.isNotEmpty) ...[
              const SizedBox(height: 14),
              if (compact)
                for (final (index, button) in priceButtons.indexed) ...[
                  if (index > 0) const SizedBox(height: 8),
                  button,
                ]
              else
                Row(
                  children: [
                    for (final (index, button) in priceButtons.indexed) ...[
                      if (index > 0) const SizedBox(width: 10),
                      Expanded(child: button),
                    ],
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One thing a plan differs in, value first.
class _PlanStat extends StatelessWidget {
  const _PlanStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.color.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: context.color.primary,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.color.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _PriceButton extends StatelessWidget {
  const _PriceButton({
    required this.primary,
    required this.loading,
    required this.onPressed,
    required this.label,
  });

  final bool primary;
  final bool loading;
  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    return MyButton(
      variant: primary
          ? MyButtonVariant.primaryMiddle
          : MyButtonVariant.secondaryMiddle,
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading) ...[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator.adaptive(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(label, textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}

/// Shown in place of the purchase buttons when the store returned no product
/// for a plan, so the card does not just end without explanation.
class _PlanUnavailable extends StatelessWidget {
  const _PlanUnavailable({required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator.adaptive(strokeWidth: 2),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.lang.subscriptionPlanUnavailable,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: context.color.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        MyButton(
          variant: MyButtonVariant.secondaryMiddle,
          onPressed: () => context.read<PurchasesProvider>().reloadProducts(),
          child: Text(context.lang.retry),
        ),
      ],
    );
  }
}

/// A byte count that never wraps between number and unit.
String _size(int bytes) => formatBytes(bytes).replaceAll(' ', ' ');

/// Two tiles side by side, stretched to the height of the taller one.
class _TileRow extends StatelessWidget {
  const _TileRow({required this.left, required this.right});

  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: left),
          const SizedBox(width: 10),
          Expanded(child: right),
        ],
      ),
    );
  }
}

Future<void> _showInfo(BuildContext context, String title, String info) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(info),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(dialogContext.lang.ok),
        ),
      ],
    ),
  );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.title, this.badge});

  final String title;

  /// The plan the user is on, if any.
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final badge = this.badge;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
      child: Column(
        children: [
          if (badge != null) ...[
            Text(
              badge,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: context.color.primary,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
          ],
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// Everything Pro and Family have in common, listed once so the benefits of
/// paying are visible at a glance.
class _BenefitList extends StatelessWidget {
  const _BenefitList();

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    // Each must be one of the animated emoji in EmojiAnimationComp.
    final features = <(String, String)>[
      ('🔒', lang.subscriptionBenefitMemoriesBackup),
      ('🤩', lang.subscriptionHqImages),
      ('🔥', lang.subscriptionBenefitRestoreFlames),
      ('🏕️', lang.subscriptionBenefitOnVacation),
      ('😎', lang.subscriptionBenefitStreakIcon),
      ('🎡', lang.subscriptionAllApps),
      ('❤', lang.subscriptionBenefitSupport),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          _Group(
            children: [
              for (final (emoji, title) in features)
                _BenefitLine(emoji: emoji, title: title),
            ],
          ),
          const SizedBox(height: 12),
          _Group(
            children: [
              _BenefitLine(
                emoji: '💪',
                title: lang.subscriptionLimitFileSize,
                free: _size(VideoRecordingBudget.freePlanUploadLimitBytes),
                paid: _size(VideoRecordingBudget.paidPlanUploadLimitBytes),
              ),
              _BenefitLine(
                emoji: '🚀',
                title: lang.subscriptionLimitInTransit,
                free: _size(freePlanInTransitLimitBytes),
                paid: _size(paidPlanInTransitLimitBytes),
                info: lang.subscriptionBenefitInTransitDesc,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Rows grouped on one rounded surface with hairline dividers between them.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.color.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                thickness: 0.5,
                indent: 60,
                color: context.color.outlineVariant,
              ),
            child,
          ],
        ],
      ),
    );
  }
}

/// One benefit. A limit also shows the Free value struck through next to the
/// paid one, so the upgrade reads without any extra words.
class _BenefitLine extends StatelessWidget {
  const _BenefitLine({
    required this.emoji,
    required this.title,
    this.free,
    this.paid,
    this.info,
  });

  final String emoji;
  final String title;
  final String? free;
  final String? paid;
  final String? info;

  @override
  Widget build(BuildContext context) {
    final free = this.free;
    final paid = this.paid;
    final info = this.info;
    final line = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            height: 32,
            child: EmojiAnimationComp(
              emoji: emoji,
              // Small and always on screen together: a raster per frame is
              // far cheaper than redrawing nine vectors.
              renderCache: RenderCache.raster,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text.rich(
              TextSpan(
                text: title,
                children: [
                  if (info != null)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: context.color.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (free != null) ...[
            const SizedBox(width: 8),
            Text(
              free,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: context.color.onSurfaceVariant,
                decoration: TextDecoration.lineThrough,
              ),
            ),
          ],
          if (paid != null) ...[
            const SizedBox(width: 8),
            Text(
              paid,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ],
      ),
    );
    if (info == null) return line;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showInfo(context, title, info),
      child: line,
    );
  }
}

/// Pro and Family side by side, so their two differences compare at a
/// glance.
class _PlanColumns extends StatelessWidget {
  const _PlanColumns({required this.onPurchase});

  final Future<void> Function() onPurchase;

  @override
  Widget build(BuildContext context) {
    final purchases = context.watch<PurchasesProvider>();
    bool offered(SubscriptionPlan plan) => purchases.products.any(
      (product) => product.id.toLowerCase().startsWith(plan.name.toLowerCase()),
    );
    final unavailable =
        !offered(SubscriptionPlan.Pro) || !offered(SubscriptionPlan.Family);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TileRow(
            left: PlanCard(
              plan: SubscriptionPlan.Pro,
              onPurchase: onPurchase,
              compact: true,
            ),
            right: PlanCard(
              plan: SubscriptionPlan.Family,
              onPurchase: onPurchase,
              compact: true,
            ),
          ),
          if (unavailable && !isPayingUser(purchases.plan)) ...[
            const SizedBox(height: 12),
            _PlanUnavailable(
              loading: purchases.storeState == StoreState.loading,
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
