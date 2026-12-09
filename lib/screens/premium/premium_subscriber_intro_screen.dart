import 'package:coconut_wallet/screens/premium/premium_intro.dart';
import 'package:coconut_wallet/screens/premium/premium_intro_route.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class PremiumSubscriberIntroScreen extends StatelessWidget {
  const PremiumSubscriberIntroScreen._({required this.source});

  static Future<void> open(BuildContext context, {required PaywallSource source, bool fromSubscription = false}) async {
    final premium = context.read<EntitlementService?>();
    if (premium == null || !premium.showsPremium || !premium.state.value.isActive) return;
    await Navigator.of(context).push<void>(
      PremiumIntroRoute<void>(
        fromSubscription: fromSubscription,
        settings: const RouteSettings(name: '/premium/intro'),
        builder: (_) => PremiumSubscriberIntroScreen._(source: source),
      ),
    );
  }

  final PaywallSource source;

  @override
  Widget build(BuildContext context) {
    return PremiumIntroScaffold(
      key: const Key('premium-subscriber-intro'),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          child: ValueListenableBuilder<PremiumState>(
            valueListenable: context.read<EntitlementService>().state,
            builder:
                (context, state, _) => PremiumIntro(featured: premiumFeaturedFor(source), subscribed: state.isActive),
          ),
        ),
      ),
    );
  }
}
