import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../../api/checkout_api.dart';
import '../../core/config.dart';
import '../../services/iap_service.dart';
import '../../state/auth_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../theme/theme_mode.dart';
import '../../widgets/segmented_selector.dart';
import '../../widgets/app_card.dart';
import '../../widgets/secondary_button.dart';
import '../../print/print_catalog.dart' show isPrintRegionAllowed;
import '../legal/help_screen.dart';
import '../legal/legal_screen.dart';
import '../print/my_orders_screen.dart';
import 'checkout_webview_screen.dart';

class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  TokenPackage? _loading;
  bool _deleting = false;

  // Store billing (App Store / Google Play). Both stores require their own billing
  // for in-app digital credits, so neither phone may fall through to the Creem web
  // checkout — that remains for the web app, and for prints (physical goods).
  final bool _useIap = Platform.isIOS || Platform.isAndroid;
  List<ProductDetails> _iapProducts = [];
  bool _iapLoading = false;
  bool _iapUnavailable = false;
  String? _iapBusyProductId;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;

  @override
  void initState() {
    super.initState();
    if (_useIap) _initIap();
  }

  @override
  void dispose() {
    _purchaseSub?.cancel();
    super.dispose();
  }

  Future<void> _initIap() async {
    setState(() => _iapLoading = true);
    final iap = ref.read(iapServiceProvider);
    // Listen first so interrupted/pending transactions are delivered on launch.
    _purchaseSub = iap.purchaseStream.listen(
      _onPurchaseUpdates,
      onError: (_) {},
    );
    try {
      if (!await iap.available()) {
        if (mounted) setState(() => _iapUnavailable = true);
        return;
      }
      final products = await iap.loadProducts();
      // The packs only — Social / HD single downloads are sold in the export paywall.
      if (mounted) {
        setState(() => _iapProducts = [for (final p in products) if (IapService.productTokens.containsKey(p.id)) p]);
      }
      // Android: pick up any purchase a previous verify failed to finish. No-op on iOS.
      await iap.recoverUnfinished();
    } finally {
      if (mounted) setState(() => _iapLoading = false);
    }
  }

  Future<void> _onPurchaseUpdates(List<PurchaseDetails> purchases) async {
    final iap = ref.read(iapServiceProvider);
    for (final p in purchases) {
      switch (p.status) {
        case PurchaseStatus.pending:
          if (mounted) setState(() => _iapBusyProductId = p.productID);
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          try {
            await iap.verifyAndComplete(p);
            await ref.read(authControllerProvider.notifier).refreshUser();
            _snack('Downloads added — thank you!');
          } catch (e) {
            _snack('Purchase verification failed: $e');
          } finally {
            if (mounted) setState(() => _iapBusyProductId = null);
          }
        case PurchaseStatus.error:
          await iap.complete(p); // clear it from the queue
          _snack(p.error?.message ?? 'Purchase failed.');
          if (mounted) setState(() => _iapBusyProductId = null);
        case PurchaseStatus.canceled:
          if (mounted) setState(() => _iapBusyProductId = null);
      }
    }
  }

  Future<void> _buyIap(ProductDetails product) async {
    if (_iapBusyProductId != null) return;
    setState(() => _iapBusyProductId = product.id);
    try {
      await ref.read(iapServiceProvider).buy(product);
    } catch (e) {
      _snack('Could not start purchase: $e');
      if (mounted) setState(() => _iapBusyProductId = null);
    }
  }

  /// Debug-only stand-ins for the three token packs.
  ///
  /// App Store Connect will not let a product reach "Ready to Submit" without a
  /// review screenshot, and the app cannot load real products until they ARE ready —
  /// so the first screenshot of this screen can never come from real data. These
  /// render the actual UI with the actual numbers so it can be taken.
  ///
  /// [kDebugMode] only, deliberately: a release build can never show them, so the
  /// shipped app still shows the honest "unavailable" state if StoreKit is silent.
  /// Prices are display strings only — Apple always charges what App Store Connect
  /// says, never this.
  static final List<ProductDetails> _placeholderProducts = [
    ProductDetails(
      id: 'com.imagiastore.studio.tokens.single',
      title: '1 Token',
      description: 'One high-resolution mosaic download.',
      price: '€17.99',
      rawPrice: 17.99,
      currencyCode: 'EUR',
    ),
    ProductDetails(
      id: 'com.imagiastore.studio.tokens.pack5',
      title: '5 Tokens',
      description: 'Five high-resolution mosaic downloads.',
      price: '€59.99',
      rawPrice: 59.99,
      currencyCode: 'EUR',
    ),
    ProductDetails(
      id: 'com.imagiastore.studio.tokens.pack10',
      title: '10 Tokens',
      description: 'Ten high-resolution mosaic downloads.',
      price: '€99.99',
      rawPrice: 99.99,
      currencyCode: 'EUR',
    ),
  ];

  List<Widget> _buildIapTiles() {
    if (_iapLoading) {
      return [
        Padding(
          padding: EdgeInsets.all(AppSpacing.x4),
          child: Center(
            child: CircularProgressIndicator(color: AppColors.accent),
          ),
        ),
      ];
    }
    // Unavailable covers both "StoreKit said no" and "no products came back" —
    // which is every state before the products are Ready to Submit.
    final unavailable = _iapUnavailable || _iapProducts.isEmpty;
    final products = unavailable && kDebugMode
        ? _placeholderProducts
        : _iapProducts;
    if (products.isEmpty) {
      return [
        Text(
          'Purchases are unavailable right now. Please try again later.',
          style: AppTypography.caption.copyWith(color: AppColors.textSecondary),
        ),
      ];
    }
    return [
      for (final p in products)
        _IapTile(
          product: p,
          tokens: IapService.productTokens[p.id] ?? 0,
          loading: _iapBusyProductId == p.id,
          disabled: _iapBusyProductId != null,
          onTap: () => _buyIap(p),
        ),
    ];
  }

  Future<void> _purchase(TokenPackage pkg) async {
    setState(() => _loading = pkg);
    try {
      final res = await ref.read(checkoutApiProvider).createCheckout(pkg);
      if (!res.isOk || res.data == null) {
        _snack(res.error ?? 'Could not start checkout.');
        return;
      }
      if (!mounted) return;
      final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => CheckoutWebviewScreen(checkoutUrl: res.data!),
        ),
      );
      // Refresh balance regardless — the purchase may have completed even if we
      // didn't detect the redirect.
      await ref.read(authControllerProvider.notifier).refreshUser();
      if (ok == true) _snack('Downloads added — thank you!');
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  Future<void> _confirmDeleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete account?'),
        content: const Text(
          'This permanently deletes your account, mosaics, projects, tokens '
          'and order history. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _deleting = true);
    try {
      // On success the auth state flips to signedOut and the router redirects.
      await ref.read(authControllerProvider.notifier).deleteAccount();
    } catch (e) {
      _snack('$e');
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final user = auth.user;

    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.screen),
          children: [
            // Profile + balance
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.x4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(user?.name ?? '—', style: AppTypography.title),
                  Text(
                    user?.email ?? '',
                    style: AppTypography.body.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.x3),
                  if (AppConfig.freeRenders)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.x3,
                        vertical: AppSpacing.x1,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(AppRadius.chip),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Text(
                        'Mosaics are free to create',
                        style: AppTypography.label.copyWith(
                          color: AppColors.accent,
                        ),
                      ),
                    )
                  else
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.x3,
                            vertical: AppSpacing.x1,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceRaised,
                            borderRadius: BorderRadius.circular(AppRadius.chip),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: TweenAnimationBuilder<int>(
                            tween: IntTween(
                              begin: 0,
                              end: user?.tokenBalance ?? 0,
                            ),
                            duration: const Duration(milliseconds: 600),
                            curve: Curves.easeOut,
                            builder: (_, value, _) => Text(
                              '$value Ultra HD download${value == 1 ? '' : 's'}'
                              // Social / HD downloads bought in the paywall, not used yet.
                              '${(user?.hdBalance ?? 0) > 0 ? ' · ${user!.hdBalance} HD' : ''}'
                              '${(user?.socialBalance ?? 0) > 0 ? ' · ${user!.socialBalance} Social' : ''}',
                              style: AppTypography.number(
                                AppTypography.label,
                              ).copyWith(color: AppColors.accent),
                            ),
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => ref
                              .read(authControllerProvider.notifier)
                              .refreshUser(),
                          child: const Text('Refresh'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.x6),
            const SectionLabel('Appearance'),
            const SizedBox(height: AppSpacing.x2),
            SegmentedSelector<AppThemeChoice>(
              options: const [
                SegmentOption(AppThemeChoice.system, 'System'),
                SegmentOption(AppThemeChoice.light, 'Light'),
                SegmentOption(AppThemeChoice.dark, 'Dark'),
              ],
              selected: ref.watch(themeChoiceProvider),
              onSelected: (c) => ref.read(themeChoiceProvider.notifier).set(c),
            ),
            // Token purchases are hidden during the free-render launch bridge —
            // except in debug, so the purchase UI can always be reached (and
            // photographed) on whichever device is to hand.
            if (!AppConfig.freeRenders || kDebugMode) ...[
              const SizedBox(height: AppSpacing.x6),
              const SectionLabel('Ultra HD download packs'),
              const SizedBox(height: AppSpacing.x1),
              Text(
                'Each one is a full-resolution download. Social and HD sizes are sold when you download.',
                style: AppTypography.caption,
              ),
              const SizedBox(height: AppSpacing.x3),
              // In DEBUG, the StoreKit tiles win whenever real products have not
              // loaded — whatever platform this is. That is what makes the App
              // Store review screenshot show the App Store prices (17.99/59.99/
              // 99.99) rather than the web/Creem ones, which are a different
              // product sold at a different price. Release builds are unaffected.
              if (_useIap || (kDebugMode && _iapProducts.isEmpty))
                ..._buildIapTiles()
              else
                for (final pkg in TokenPackage.values)
                  _PackageTile(
                    pkg: pkg,
                    loading: _loading == pkg,
                    disabled: _loading != null,
                    onTap: () => _purchase(pkg),
                  ),
            ],
            if (isPrintRegionAllowed()) ...[
              const SizedBox(height: AppSpacing.x6),
              _LinkTile(
                icon: Icons.local_shipping_outlined,
                label: 'My print orders',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const MyOrdersScreen()),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.x6),
            const SectionLabel('Help & legal'),
            const SizedBox(height: AppSpacing.x2),
            _LinkTile(
              icon: Icons.help_outline,
              label: 'How it works',
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const HelpScreen())),
            ),
            _LinkTile(
              icon: Icons.privacy_tip_outlined,
              label: 'Privacy Policy',
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => LegalScreen.privacy())),
            ),
            _LinkTile(
              icon: Icons.description_outlined,
              label: 'Terms of Service',
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => LegalScreen.terms())),
            ),
            const SizedBox(height: AppSpacing.x6),
            SecondaryButton(
              label: 'Sign out',
              icon: Icons.logout,
              onPressed: _deleting
                  ? null
                  : () => ref.read(authControllerProvider.notifier).signOut(),
            ),
            const SizedBox(height: AppSpacing.x2),
            TextButton.icon(
              onPressed: _deleting ? null : _confirmDeleteAccount,
              icon: _deleting
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.error,
                      ),
                    )
                  : const Icon(Icons.delete_outline, size: 18),
              label: const Text('Delete account'),
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
            ),
          ],
        ),
      ),
    );
  }
}

class _LinkTile extends StatelessWidget {
  const _LinkTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.x2),
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(AppSpacing.x4),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppColors.textSecondary),
            const SizedBox(width: AppSpacing.x3),
            Expanded(child: Text(label, style: AppTypography.body)),
            Icon(Icons.chevron_right, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}

class _PackageTile extends StatelessWidget {
  const _PackageTile({
    required this.pkg,
    required this.loading,
    required this.disabled,
    required this.onTap,
  });

  final TokenPackage pkg;
  final bool loading;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.x3),
      child: AppCard(
        onTap: disabled ? null : onTap,
        padding: const EdgeInsets.all(AppSpacing.x4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(pkg.label, style: AppTypography.label),
                  const SizedBox(height: 2),
                  Text(
                    // EUR, like everything else priced in this app (see the
                    // wall-art screen) — these tiles were the only place still
                    // printing a dollar sign over euro amounts.
                    '€${(pkg.price / pkg.tokens).toStringAsFixed(2)} per render',
                    style: AppTypography.caption,
                  ),
                ],
              ),
            ),
            if (loading)
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.accent,
                ),
              )
            else
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: AppGradients.brand,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.x3,
                    vertical: AppSpacing.x2,
                  ),
                  child: Text(
                    '€${pkg.price.toStringAsFixed(2)}',
                    style: AppTypography.label.copyWith(
                      color: AppColors.onAccent,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Token-pack tile backed by an Apple IAP product (Apple's localized price).
class _IapTile extends StatelessWidget {
  const _IapTile({
    required this.product,
    required this.tokens,
    required this.loading,
    required this.disabled,
    required this.onTap,
  });

  final ProductDetails product;
  final int tokens;
  final bool loading;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = '$tokens Ultra HD download${tokens == 1 ? '' : 's'}';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.x3),
      child: AppCard(
        onTap: disabled ? null : onTap,
        padding: const EdgeInsets.all(AppSpacing.x4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: AppTypography.label),
                  const SizedBox(height: 2),
                  Text(
                    'Full resolution · ${tokens == 1 ? 'one picture' : '$tokens pictures'}',
                    style: AppTypography.caption,
                  ),
                ],
              ),
            ),
            if (loading)
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.accent,
                ),
              )
            else
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: AppGradients.brand,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.x3,
                    vertical: AppSpacing.x2,
                  ),
                  child: Text(
                    product.price,
                    style: AppTypography.label.copyWith(
                      color: AppColors.onAccent,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
