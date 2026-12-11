import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/analytics/hot_wallet_usage_tracker.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/preferences/electrum_server_provider.dart';
import 'package:coconut_wallet/providers/preferences/feature_settings_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/providers/goal_reminder_sync.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/providers/rescue_ready_provider.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/visibility_provider.dart';
import 'package:coconut_wallet/providers/wallet_appearance_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/realm/subscription_repository.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/transaction_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/repository/realm/wallet_preferences_repository.dart';
import 'package:coconut_wallet/repository/realm/wallet_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/wallet_appearance_repository.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/wallet/wallet_background_photo_store.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

List<SingleChildWidget> buildAppProviders({
  required RealmManager realmManager,
  required bool isMainFlow,
  required bool isFirebaseAnalyticsUsed,
  required NetworkType networkType,
  String? iosRegionCode,
}) {
  return [
    ChangeNotifierProvider(create: (_) => VisibilityProvider()),
    ChangeNotifierProvider(create: (_) => ConnectivityProvider()),
    ChangeNotifierProvider(create: (_) => AuthProvider()),
    ChangeNotifierProvider(create: (_) => FeatureSettingsProvider()),
    Provider.value(value: realmManager),
    Provider<AnalyticsService>(
      create:
          (context) =>
              AnalyticsService(isFirebaseAnalyticsUsed ? FirebaseAnalytics.instance : null, !isFirebaseAnalyticsUsed),
    ),
    // Repository providers must be registered before dependent providers.
    Provider<AddressRepository>(create: (context) => AddressRepository(context.read<RealmManager>())),
    Provider<TransactionRepository>(create: (context) => TransactionRepository(context.read<RealmManager>())),
    Provider<UtxoRepository>(create: (context) => UtxoRepository(context.read<RealmManager>())),
    Provider<TransactionDraftRepository>(create: (context) => TransactionDraftRepository(context.read<RealmManager>())),
    Provider<WalletRepository>(
      create: (context) => WalletRepository(context.read<RealmManager>(), context.read<TransactionDraftRepository>()),
    ),
    Provider<SubscriptionRepository>(create: (context) => SubscriptionRepository(context.read<RealmManager>())),
    Provider<WalletPreferencesRepository>(
      create: (context) => WalletPreferencesRepository(context.read<RealmManager>()),
    ),
    ChangeNotifierProvider(create: (_) => ElectrumServerProvider()),
    ChangeNotifierProvider(create: (_) => BlockExplorerProvider()),
    ChangeNotifierProvider(
      create:
          (context) => PreferenceProvider(
            context.read<WalletPreferencesRepository>(),
            context.read<ElectrumServerProvider>(),
            context.read<BlockExplorerProvider>(),
            featureSettingsProvider: context.read<FeatureSettingsProvider>(),
            iosRegionCode: iosRegionCode,
          ),
    ),
    ChangeNotifierProvider<PriceProvider>(
      create: (context) => PriceProvider(context.read<ConnectivityProvider>(), context.read<PreferenceProvider>()),
    ),
    ChangeNotifierProvider(create: (context) => UtxoTagProvider(context.read<UtxoRepository>())),
    ChangeNotifierProvider(create: (context) => TransactionProvider(context.read<TransactionRepository>())),
    if (isMainFlow) ...[
      Provider(create: (_) => SendInfoProvider()),
      ChangeNotifierProvider<WalletProvider>(
        create: (context) {
          return WalletProvider(
            Provider.of<AddressRepository>(context, listen: false),
            Provider.of<TransactionRepository>(context, listen: false),
            Provider.of<UtxoRepository>(context, listen: false),
            Provider.of<WalletRepository>(context, listen: false),
            (count) async {
              await context.read<VisibilityProvider>().setWalletCount(count);
            },
            Provider.of<PreferenceProvider>(context, listen: false),
          );
        },
      ),
      ChangeNotifierProvider<WalletAppearanceProvider>(
        lazy: false,
        create:
            (context) => WalletAppearanceProvider(
              repository: WalletAppearanceRepository(),
              photoStore: WalletBackgroundPhotoStore(),
              lifecycleEvents: context.read<WalletProvider>().lifecycleEvents,
            )..init(),
      ),
      ChangeNotifierProvider<NodeProvider>(
        create: (context) {
          final walletProvider = context.read<WalletProvider>();
          final nodeProvider = NodeProvider(
            context.read<ElectrumServerProvider>().getElectrumServer(),
            networkType,
            context.read<ConnectivityProvider>(),
            walletProvider.walletLoadStateNotifier,
            walletProvider.walletItemListNotifier,
            isFirebaseAnalyticsUsed ? context.read<AnalyticsService>() : null,
            hasTransactionHistory: isFirebaseAnalyticsUsed ? _hasTransactionHistory(context) : null,
          );
          walletProvider.setWalletUnsubscriber((wallet) async {
            await nodeProvider.unsubscribeWallet(wallet);
          });
          return nodeProvider;
        },
      ),
      // Wallet Health: 앱 시작부터 스토어 권한 확인과 안전 점검을 돌린다
      Provider<EntitlementService>(
        lazy: false,
        create: (context) => createEntitlementService(analytics: context.read<AnalyticsService>()),
        dispose: (_, service) => service.dispose(),
      ),
      ChangeNotifierProvider<SafetyProvider>(
        lazy: false,
        create:
            (context) => SafetyProvider(
              walletProvider: context.read<WalletProvider>(),
              nodeProvider: context.read<NodeProvider>(),
              authProvider: context.read<AuthProvider>(),
              connectivityProvider: context.read<ConnectivityProvider>(),
              realmManager: context.read<RealmManager>(),
              analytics: context.read<AnalyticsService>(),
            ),
      ),
      ChangeNotifierProvider<RescueReadyProvider>(
        lazy: false,
        create:
            (context) => RescueReadyProvider(
              walletProvider: context.read<WalletProvider>(),
              nodeProvider: context.read<NodeProvider>(),
              entitlement: context.read<EntitlementService>(),
            ),
      ),
      // 모으기 알림: 목표 수량 화면이 닫혀 있어도 잔액·목표가 바뀌면 예약 본문의 수량을 맞춘다
      Provider<GoalReminderSync>(
        lazy: false,
        create: (context) {
          final walletProvider = context.read<WalletProvider>();
          final preferences = context.read<PreferenceProvider>();
          final nodeProvider = context.read<NodeProvider>();
          final sharedPrefs = SharedPrefsRepository();
          return GoalReminderSync(
            dataChanges: Listenable.merge([
              walletProvider,
              walletProvider.walletLoadStateNotifier,
              walletProvider.walletItemListNotifier,
              preferences,
              nodeProvider,
              nodeProvider.currentBlockNotifier,
              sharedPrefs.targetChanges,
              sharedPrefs.hodlSelectionChanges,
            ]),
            isReady: () => walletProvider.walletLoadState == WalletLoadState.loadCompleted,
            walletIds:
                () => GoalReminderSync.scopedWalletIds(sharedPrefs, [
                  for (final wallet in walletProvider.walletItemList) wallet.id,
                ]),
            balanceOf:
                (id) =>
                    preferences.isFakeBalanceActive
                        ? preferences.getFakeBalance(id).round()
                        : walletProvider.getWalletBalance(id).total,
            targetSatsOf: sharedPrefs.getWalletTargetSats,
            amountText: (sats) => preferences.currentUnit.displayBitcoinAmount(sats, withUnit: true),
          );
        },
        dispose: (_, sync) => sync.dispose(),
      ),
      if (isFirebaseAnalyticsUsed)
        Provider<HotWalletUsageTracker>(
          lazy: false,
          create:
              (context) => HotWalletUsageTracker(
                syncStateStream: context.read<NodeProvider>().syncStateStream,
                walletItemList: context.read<WalletProvider>().walletItemListNotifier,
                hasTransactionHistory: _hasTransactionHistory(context),
                analyticsService: context.read<AnalyticsService>(),
              ),
          dispose: (_, tracker) => tracker.dispose(),
        ),
    ],
  ];
}

bool Function(int walletId) _hasTransactionHistory(BuildContext context) {
  final realmManager = context.read<RealmManager>();
  final transactionRepository = context.read<TransactionRepository>();
  return (walletId) {
    realmManager.realm.refresh();
    return transactionRepository.getTransactionRecordList(walletId).isNotEmpty;
  };
}
