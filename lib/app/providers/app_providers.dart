import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/analytics/hot_wallet_usage_tracker.dart';
import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/block_timestamp_backfill.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/preferences/electrum_server_provider.dart';
import 'package:coconut_wallet/providers/preferences/feature_settings_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/rescue_ready_provider.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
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
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/wallet_appearance_repository.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder_sync.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_api.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_schedule.dart';
import 'package:coconut_wallet/services/security/yubikey_expiry_notice.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:coconut_wallet/services/wallet/wallet_background_photo_store.dart';
import 'package:coconut_wallet/utils/logger.dart';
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
    ChangeNotifierProvider(create: (_) => VisibilityProvider(realmManager)),
    ChangeNotifierProvider(create: (_) => ConnectivityProvider()),
    ChangeNotifierProvider(create: (_) => AuthProvider(realmManager: realmManager)),
    ChangeNotifierProvider(create: (_) => FeatureSettingsProvider()),
    Provider.value(value: realmManager),
    Provider<AnalyticsService>(
      create:
          (context) =>
              AnalyticsService(isFirebaseAnalyticsUsed ? FirebaseAnalytics.instance : null, !isFirebaseAnalyticsUsed),
    ),
    // 패스프레이즈 힌트 보관. 서버 주소가 없으면 null이고, 들어가는 곳은 모두 숨는다
    Provider<PassphraseHintService?>(
      create: (_) {
        final host = CoconutWalletApp.kPassphraseHintHost;
        if (host.isEmpty) return null;
        // 스킴 없는 주소는 Dio가 만들 때 던져 복구 화면까지 막는다. 잘못된 주소는 기능만 숨긴다
        final uri = Uri.tryParse(host);
        if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
          Logger.error('[PassphraseHint] invalid host setting');
          return null;
        }
        return PassphraseHintService(api: DioPassphraseHintApi(host), storage: SecureStorageRepository());
      },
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
        create: (context) {
          final connectivity = context.read<ConnectivityProvider>();
          return createEntitlementService(
            analytics: context.read<AnalyticsService>(),
            isOffline: () => connectivity.isInternetOff,
          );
        },
        dispose: (_, service) => service.dispose(),
      ),
      Provider<PriceHistorySchedule>(
        lazy: false,
        create:
            (context) =>
                PriceHistorySchedule(context.read<PreferenceProvider>(), mainnet: networkType == NetworkType.mainnet),
        dispose: (_, schedule) => schedule.dispose(),
      ),
      ChangeNotifierProvider<BlockTimestampBackfill>(
        lazy: false,
        create: (context) {
          final wallets = context.read<WalletProvider>();
          return BlockTimestampBackfill(
            context.read<TransactionRepository>(),
            context.read<NodeProvider>(),
            mainnet: networkType == NetworkType.mainnet,
            walletIds: () => wallets.walletItemList.map((wallet) => wallet.id).toSet(),
          );
        },
      ),
      ListenableProvider<PriceHistoryQuotes>(create: (context) => context.read<PriceHistorySchedule>().quotes),
      ChangeNotifierProvider<YubikeySubscription>(
        lazy: false,
        create: (context) => YubikeySubscription(context.read<EntitlementService>()),
      ),
      ChangeNotifierProvider<YubikeyExpiryNotice>(
        lazy: false,
        create:
            (context) => YubikeyExpiryNotice(
              snapshot: YubikeyLockService.instance.snapshot,
              subscription: context.read<YubikeySubscription>(),
            ),
      ),
      ChangeNotifierProvider<SafetyProvider>(
        lazy: false,
        create:
            (context) => SafetyProvider(
              logPremiumIncidentMode: context.read<EntitlementService>().showsPremium,
              walletProvider: context.read<WalletProvider>(),
              nodeProvider: context.read<NodeProvider>(),
              authProvider: context.read<AuthProvider>(),
              connectivityProvider: context.read<ConnectivityProvider>(),
              realmManager: context.read<RealmManager>(),
              analytics: context.read<AnalyticsService>(),
              yubikeyLock: YubikeyLockService.instance.snapshot,
              yubikeySubscription: context.read<YubikeySubscription>(),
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
      // 목표 화면을 열지 않아도 모으기 알림을 목표·잔액·설정에 맞춘다. 목표 화면도 이 알림 컨트롤러를 쓴다.
      Provider<GoalReminderSync>(
        lazy: false,
        create: (context) {
          final nodeProvider = context.read<NodeProvider>();
          final safety = context.read<SafetyProvider>();
          return GoalReminderSync(
            HomeWidgetsViewModel(
              walletProvider: context.read<WalletProvider>(),
              preferenceProvider: context.read<PreferenceProvider>(),
              priceProvider: context.read<PriceProvider>(),
              targetSatsOf: SharedPrefsRepository().getWalletTargetSats,
              walletUpdates: Listenable.merge([
                nodeProvider,
                nodeProvider.currentBlockNotifier,
                safety,
                SharedPrefsRepository().walletTargetChanges,
              ]),
              lastSyncedAt: () => safety.state.lastSuccessfulSyncAt,
              isWalletSynced: nodeProvider.isWalletSynced,
              usesFakeBalance: false,
            ),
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
