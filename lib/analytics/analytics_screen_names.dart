import 'package:coconut_wallet/model/safety/safety_check.dart';

class AnalyticsScreenNames {
  // 진입 플로우 (Navigator.push를 타지 않아 FirebaseAnalyticsObserver가 못 잡는 화면)
  static const String splash = 'splash';

  /// 앱을 열 때 새 버전이 있으면 뜨는 업데이트 안내(start_screen.dart)
  static const String splashUpdateDialog = 'splash-update-dialog';
  static const String pinCheck = 'pin-check';
  static const String walletHome = 'wallet-home';
  static const String allFeatures = 'all-features';

  // CCOS 오픈 스토어 인트로 내부 화면
  static const String ccosOpenStoreIntro = 'ccos-open-store-intro';
  static const String ccosOpenStoreFirstPowCreatorDetail = 'ccos-open-store-first-pow-creator-detail';
  static const String ccosOpenStoreFirstPowFeatureDetail = 'ccos-open-store-first-pow-feature-detail';
  static const String ccosOpenStoreFirstPowDeliveryDetail = 'ccos-open-store-first-pow-delivery-detail';

  static const String glossary = 'glossary';

  // 바텀시트 (PopupRoute라 FirebaseAnalyticsObserver의 기본 route is PageRoute 필터에 걸러짐)
  static const String walletHomeGlossarySheet = 'wallet-home-glossary-sheet';
  static const String walletHomeAppSettingsSheet = 'wallet-home-app-settings-sheet';
  static const String walletHomeReviewSurveySheet = 'wallet-home-review-survey-sheet';
  static const String walletHomeSelectUtxoSheet = 'wallet-home-select-utxo-sheet';
  static const String walletHomeAnalysisFilterSheet = 'wallet-home-analysis-filter-sheet';
  static const String walletHomeGlossaryTermDetailSheet = 'wallet-home-glossary-term-detail-sheet';
  static const String walletHomeDeleteWalletAuthSheet = 'wallet-home-delete-wallet-auth-sheet';
  // 홈 지갑 추가 탑시트 (wallet_add_dialog.dart, WalletAddDialogMode별)
  static const String walletHomeAddWalletTypeSheet = 'wallet-home-add-wallet-type-sheet';
  static const String walletHomeAddWatchOnlySourceSheet = 'wallet-home-add-watch-only-source-sheet';
  static const String walletHomeAddHotWalletActionSheet = 'wallet-home-add-hot-wallet-action-sheet';
  static const String bitbox02SignReconnectDeviceSheet = 'bitbox02-sign-reconnect-device-sheet';
  static const String sendConfirmConnectBitbox02Sheet = 'send-confirm-connect-bitbox02-sheet';
  static const String sendSelectUtxoSheet = 'send-select-utxo-sheet';
  static const String sendSelectWalletSheet = 'send-select-wallet-sheet';
  static const String sendAddressListSheet = 'send-address-list-sheet';
  static const String sendLoadDraftSheet = 'send-load-draft-sheet';
  static const String sendHotWalletPassphraseSheet = 'send-hot-wallet-passphrase-sheet';
  static const String broadcastingCompleteReviewSurveySheet = 'broadcasting-complete-review-survey-sheet';
  static const String appInfoLicenseSheet = 'app-info-license-sheet';
  static const String appSettingsUnitSheet = 'app-settings-unit-sheet';
  static const String appSettingsFiatSheet = 'app-settings-fiat-sheet';
  static const String appSettingsLanguageSheet = 'app-settings-language-sheet';
  static const String appSettingsNumberFormatSheet = 'app-settings-number-format-sheet';
  static const String appSettingsDefaultFeeLevelSheet = 'app-settings-default-fee-level-sheet';
  static const String appSettingsThemeSheet = 'app-settings-theme-sheet';
  static const String appSettingsPinSetSheet = 'app-settings-pin-set-sheet';
  static const String appSettingsPinCheckSheet = 'app-settings-pin-check-sheet';
  static const String p2pCalculatorSelectWalletSheet = 'p2p-calculator-select-wallet-sheet';
  static const String p2pCalculatorFiatSheet = 'p2p-calculator-fiat-sheet';
  static const String addressListAddressQrSheet = 'address-list-address-qr-sheet';
  static const String addressSearchAddressQrSheet = 'address-search-address-qr-sheet';
  static const String mergeUtxosPreviewUtxosSheet = 'merge-utxos-preview-utxos-sheet';
  static const String mergeUtxosSelectMethodSheet = 'merge-utxos-select-method-sheet';
  static const String mergeUtxosSelectAmountRangeSheet = 'merge-utxos-select-amount-range-sheet';
  static const String mergeUtxosSelectTagSheet = 'merge-utxos-select-tag-sheet';
  static const String mergeUtxosSelectReceiveAddressSheet = 'merge-utxos-select-receive-address-sheet';
  static const String utxoOverviewTierThemeSheet = 'utxo-overview-tier-theme-sheet';
  static const String utxoOverviewIntervalInfoSheet = 'utxo-overview-interval-info-sheet';
  static const String utxoOverviewTagApplySheet = 'utxo-overview-tag-apply-sheet';
  static const String splitUtxoSelectUtxosSheet = 'split-utxo-select-utxos-sheet';
  static const String splitUtxoSelectMethodSheet = 'split-utxo-select-method-sheet';
  static const String receiveAddressSelectWalletSheet = 'receive-address-select-wallet-sheet';
  static const String homeShortcutSelectWalletSheet = 'home-shortcut-select-wallet-sheet';
  static const String walletAddMenuSheet = 'wallet-add-menu-sheet';
  static const String walletAddWatchOnlySourcesSheet = 'wallet-add-watch-only-sources-sheet';
  static const String walletAddHotWalletActionsSheet = 'wallet-add-hot-wallet-actions-sheet';
  static const String receiveAddressSetAmountSheet = 'receive-address-set-amount-sheet';
  static const String qrDetailSetAmountSheet = 'qr-detail-set-amount-sheet';
  static const String walletDetailSelectUtxoSheet = 'wallet-detail-select-utxo-sheet';
  static const String walletDetailFaucetSheet = 'wallet-detail-faucet-sheet';
  static const String walletDetailAppSettingsSheet = 'wallet-detail-app-settings-sheet';
  static const String walletDetailMoveToVaultNoBalanceSheet = 'wallet-detail-move-to-vault-noBalance-sheet';
  static const String walletDetailMoveToVaultNoWatchOnlyWalletSheet =
      'wallet-detail-move-to-vault-noWatchOnlyWallet-sheet';
  static const String walletDetailMoveToVaultSelectWalletSheet =
      'wallet-detail-move-to-vault-selectWatchOnlyWallet-sheet';
  static const String walletInfoAuthSheet = 'wallet-info-auth-sheet';
  static const String walletInfoXpubSheet = 'wallet-info-xpub-sheet';
  static const String walletInfoMfpSheet = 'wallet-info-mfp-sheet';
  static const String walletInfoEditTargetAmountSheet = 'wallet-info-edit-target-amount-sheet';
  static const String walletInfoEditSheet = 'wallet-info-edit-sheet';
  static const String walletInfoDescriptorSheet = 'wallet-info-descriptor-sheet';
  static const String walletInfoTaprootSpendTypeSheet = 'wallet-info-taproot-spend-type-sheet';
  static const String walletResyncAuthSheet = 'wallet-resync-auth-sheet';
  static const String hotWalletAuthSheet = 'hot-wallet-auth-sheet';
  static const String hotWalletAppLockGuideSheet = 'hot-wallet-app-lock-guide-sheet';
  static const String hotWalletAppearanceSettingsSheet = 'hot-wallet-appearance-settings-sheet';
  static const String trezorBleConnectResumeSheet = 'trezor-ble-connect-resume-sheet';
  static const String trezorUsbConnectResumeSheet = 'trezor-usb-connect-resume-sheet';
  static const String trezorBleConnectSheet = 'trezor-ble-connect-sheet';
  static const String trezorTransportSelectSheet = 'trezor-transport-select-sheet';
  static const String addressScanQrSheet = 'address-scan-qr-sheet';
  static const String estimatedFeeSelectSheet = 'estimated-fee-select-sheet';
  static const String transactionDetailEditMemoSheet = 'transaction-detail-edit-memo-sheet';
  static const String utxoTagEditTagSheet = 'utxo-tag-edit-tag-sheet';
  static const String utxoTagAddTagSheet = 'utxo-tag-add-tag-sheet';
  static const String utxoDetailTagApplySheet = 'utxo-detail-tag-apply-sheet';
  static const String walletAddAirgapMfpSheet = 'wallet-add-airgap-mfp-sheet';
  static const String tagApplyEditTagSheet = 'tag-apply-edit-tag-sheet';
  static const String tagApplyAddTagSheet = 'tag-apply-add-tag-sheet';
}

/// 거래 상세를 연 목적. 사건·검토 거래로 연 상세는 분석 이름만 바꾼다(T5-04).
/// 라우트 이름 /transaction-detail은 가이드·보내기 뒤 복귀가 쓰므로 그대로 둔다
enum TransactionDetailPurpose {
  incident('/incident/detail'),

  /// 지갑을 추가할 때 이미 있던 출금·코코넛 밖 자기 앞 전송(기준점 검토)
  baselineReview('/wallet-health/review/detail');

  const TransactionDetailPurpose(this.screenName);

  final String screenName;
}

/// Wallet Health 검토·권장 시트의 화면 이름(결정 #10, T5-10): 점검 종류마다 고정 이름.
/// 모든 종류를 나열한 switch라 점검 종류가 늘면 이름을 정할 때까지 컴파일되지 않는다.
/// 점수·지갑·검사 수치는 이름에 넣지 않는다
abstract final class WalletHealthSheetNames {
  static String review(SafetyCheckId id) =>
      '/wallet-health/review/${switch (id) {
        SafetyCheckId.appLock => 'app-lock',
        SafetyCheckId.appUpdate => 'app-update',
        SafetyCheckId.mnemonicBackup => 'mnemonic-backup',
        SafetyCheckId.passphraseVerify => 'passphrase-verify',
        SafetyCheckId.watchOnlyVerify => 'watch-only-verify',
        SafetyCheckId.multisigConfig => 'multisig-config',
        SafetyCheckId.bsmsBackup => 'bsms-backup',
        SafetyCheckId.unrecognizedOutgoing => 'unrecognized-outgoing',
        SafetyCheckId.txConflict => 'tx-conflict',
        SafetyCheckId.addressReuse => 'address-reuse',
        SafetyCheckId.possibleDusting => 'possible-dusting',
        SafetyCheckId.pendingOutgoingAtBaseline => 'pending-outgoing-at-baseline',
        SafetyCheckId.unexpectedSelfTransfer => 'unexpected-self-transfer',
        SafetyCheckId.serverCert => 'server-cert',
        SafetyCheckId.metadataBackup => 'metadata-backup',
      }}';

  static String recommended(RecommendedCheckId id) =>
      '/wallet-health/recommended/${switch (id) {
        RecommendedCheckId.hotPhysicalBackup => 'hot-physical-backup',
        RecommendedCheckId.hotSafeStorage => 'hot-safe-storage',
        RecommendedCheckId.hotPassphraseOffline => 'hot-passphrase-offline',
        RecommendedCheckId.multisigQuorumAccess => 'multisig-quorum-access',
        RecommendedCheckId.multisigBackupSeparation => 'multisig-backup-separation',
        RecommendedCheckId.metadataStoredOffsite => 'metadata-stored-offsite',
      }}';
}
