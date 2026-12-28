import 'package:coconut_wallet/enums/electrum_enums.dart';

class SharedPrefKeys {
  static const String kWalletCount = 'WALLET_COUNT';
  static const String kFaucetHistories = "FAUCET_HISTORIES";
  static const String kIsSetPin = "IS_SET_PIN";
  static const String kPinLength = "PIN_LENGTH";
  static const String kIsSetBiometrics = "IS_SET_BIOMETRICS"; // 생체 인증 사용 여부

  /// Fake Balance
  static const String kFakeBalanceTotal = 'FAKE_BALANCE_TOTAL';
  static const String kFakeBalanceMap = 'FAKE_BALANCE_MAP';

  static const String kNextVersionUpdateDialogDate = "NEXT_VERSION_UPDATE_DIALOG_DATE";
  static const String kCanCheckBiometrics = "CAN_CHECK_BIOMETRICS";
  static const String kIsBtcUnit = "IS_BTC_UNIT"; // deprecated: 마이그레이션 전용
  static const String kBitcoinUnit = "BITCOIN_UNIT";
  static const String kShowOnlyUnusedAddresses = "SHOW_ONLY_UNUSED_ADDRESSES";
  static const String kReceivingTooltipLastShownDate = "RECEIVING_TOOLTIP_LAST_SHOWN_DATE";
  static const String kChangeTooltipLastShownDate = "CHANGE_TOOLTIP_LAST_SHOWN_DATE";
  static const String kIsBalanceHidden = "IS_BALANCE_HIDDEN";
  static const String kIsFiatBalanceHidden = "IS_FIAT_BALANCE_HIDDEN";
  // deprecated
  static const String kHideTermsShortcut = "IS_OPEN_TERMS_SCREEN";
  static const String kNextIdField = 'nextId';
  static const String kUtxoSortOrder = 'UTXO_SORT_ORDER';
  static const String kUtxoTierThemeId = 'UTXO_TIER_THEME_ID';

  static const String kSelectWalletGridView = 'SELECT_WALLET_GRID_VIEW';

  static const String kHodlInsightsWalletIds = 'HODL_INSIGHTS_WALLET_IDS';

  /// Home Features
  static const String kWalletOrder = "WALLET_ORDER"; // 지갑 순서
  static const String kFavoriteWalletIds = "FAVORITE_WALLET_IDS"; // 즐겨찾기된 지갑 목록
  static const String kExcludedFromTotalBalanceWalletIds =
      "EXCLUDED_FROM_TOTAL_BALANCE_WALLET_IDS"; // 홈화면 총 잔액에서 제외할 지갑 목록
  static const String kHomeFeatures = "HOME_FEATURES"; // 홈 화면에 표시할 기능(최근 거래, 분석, ...)
  static const String kHomeAddWalletOption = "HOME_ADD_WALLET_OPTION"; // 홈 화면 상단 지갑 추가 버튼
  static const String kUnbackedHotWalletWarningDismissedAt = "UNBACKED_HOT_WALLET_WARNING_DISMISSED_AT";
  static const String kAppLockWarningDismissedAt = "APP_LOCK_WARNING_DISMISSED_AT";
  static const String kWalletFilterOrder = "WALLET_FILTER_ORDER"; // 홈 화면 지갑 필터 칩 순서
  static const String kVisibleWalletFilters = "VISIBLE_WALLET_FILTERS"; // 홈 화면에 표시할 지갑 필터 칩
  static const String kAnalysisPeriod = "ANALYSIS_PERIOD"; // 분석 위젯에 사용되는 조회 기간
  static const String kAnalysisPeriodStart = "ANALYSIS_PERIOD_START"; // 분석 위젯에 사용되는 조회 기간 시작 날짜
  static const String kAnalysisPeriodEnd = "ANALYSIS_PERIOD_END"; // 분석 위젯에 사용되는 조회 기간 종료 날짜
  static const String kSelectedTransactionTypeIndices = "SELECTED_TRANSACTION_TYPE_INDICES"; // 분석 위젯에 사용되는 거래 유형

  /// 리뷰 요청 관련
  static const String kHaveSent = 'HAVE_SENT';
  static const String kHaveReviewed = 'HAVE_REVIEWED';
  static const String kAppRunCountAfterRejectReview = 'APP_RUN_COUNT_AFTER_REJECT_REVIEW';

  /// Language
  static const String kLanguage = 'LANGUAGE';

  /// Number format preset
  static const String kNumberFormatPreset = 'NUMBER_FORMAT_PRESET';

  /// Fiat
  static const String kSelectedFiat = 'SELECTED_FIAT';

  /// 예전 기본 통화 KRW를 지역 기본값으로 바로잡는 확인(설치당 1회)을 마쳤는지. 새 설치에서도 남긴다.
  /// 초기화 금지: 지우면 사용자가 직접 고른 KRW가 다시 바뀔 수 있다. (keysToReset에도 넣지 않는다)
  static const String kHasCheckedRegionDefaultFiat = 'HAS_CHECKED_REGION_DEFAULT_FIAT';

  /// 보내기 화면 수신자 추가 카드 확인 여부
  static const String kHasSeenAddRecipientCard = "HAS_SEEN_ADD_RECIPIENT_CARD";

  /// 지갑별 목표 수량 (sats) - Map<walletId, targetSats> JSON
  static const String kWalletTargetSatsMap = "WALLET_TARGET_SATS_MAP";

  /// 지갑별 꾸미기 값(배경 등) - Map<walletId, json> JSON
  static const String kWalletAppearanceMap = "WALLET_APPEARANCE_MAP";
  static const String kAllFeaturesRecentIds = "ALL_FEATURES_RECENT_IDS"; // All Features 최근 사용 기능(쉼표 구분)
  static const String kAddWalletHintDismissed = "ADD_WALLET_HINT_DISMISSED"; // 홈 지갑 추가 말풍선을 닫았는지
  static const String kBalanceHistoryGestureGuideDismissed = 'BALANCE_HISTORY_GESTURE_GUIDE_DISMISSED';
  static const String kAllFeaturesHintDismissed =
      "ALL_FEATURES_HINT_DISMISSED"; // All Features 안내 말풍선을 닫았거나 All Features를 열었는지

  /// 목표 수량 미설정 안내 카드 숨김 만료일 (지갑별)
  static String walletTargetSuggestionHiddenUntil(int walletId) => 'WALLET_TARGET_SUGGESTION_HIDDEN_UNTIL_$walletId';

  /// 목표 수량 사용 안 함 여부 (지갑별)
  static String walletTargetDisabled(int walletId) => 'WALLET_TARGET_DISABLED_$walletId';

  /// 지갑별 페이조인으로 받기
  static String payjoinReceiveEnabled(int walletId) => 'PAYJOIN_RECEIVE_ENABLED_$walletId';

  /// 지갑별 마지막 재동기화 완료 시각 - Map<walletId, epochMillis> JSON
  static const String kWalletLastResyncMap = "WALLET_LAST_RESYNC_MAP";

  // Electrum
  /// [DefaultElectrumServer.serverName] 또는 'CUSTOM'
  static const String kElectrumServerName = 'ELECTRUM_SERVER_NAME';
  static const String kCustomElectrumHost = 'CUSTOM_ELECTRUM_HOST';
  static const String kCustomElectrumPort = 'CUSTOM_ELECTRUM_PORT';
  static const String kCustomElectrumIsSsl = 'CUSTOM_ELECTRUM_IS_SSL';
  static const String kCustomElectrumCertFingerprint = 'CUSTOM_ELECTRUM_CERT_FINGERPRINT';
  static const String kUserServers = 'USER_SERVERS';
  static const String kBaselineGenesisHash = 'BASELINE_GENESIS_HASH';

  /// kHasLaunchedBefore 절대 초기화 금지
  static const String kHasLaunchedBefore = 'hasLaunchedBefore';

  /// 마지막으로 실행한 앱 버전, 초기화 금지
  static const String kLastRunAppVersion = 'LAST_RUN_APP_VERSION';

  // Block explorer
  static const String kUseDefaultExplorer = 'USE_DEFAULT_EXPLORER';
  static const String kCustomExplorerUrl = 'CUSTOM_EXPLORER_URL';

  /// UTXO 수동선택 모드 여부
  static const String kIsManualUtxoSelectionMode = 'IS_MANUAL_UTXO_SELECTION_MODE';

  /// 보내기와 받기에서 금액을 법정 화폐로도 입력할 수 있게 할지
  static const String kFiatAmountInput = 'FIAT_AMOUNT_INPUT';
  static const String kDefaultFeeLevel = 'DEFAULT_FEE_LEVEL';

  /// 테마 variant
  static const String kThemeVariant = 'THEME_VARIANT';

  // coconut_lib older -> after 변환으로 백업 정보가 변경되었지만 아직 확인하지 않은 지갑 ID 목록
  static const String kWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate =
      'WALLET_IDS_WITH_UNACKNOWLEDGED_OLDER_TO_AFTER_BACKUP_UPDATE';

  /// 비밀번호 분실 시 초기화 대상
  /// 새로운 SharedPreferences 키를 추가할 때 비밀번호 분실 시 초기화가 필요한 키인지 확인하고,
  /// 초기화가 필요하면 반드시 아래 목록에도 함께 추가해야 합니다.
  static const List<String> keysToReset = [
    kWalletCount,
    kFaucetHistories,
    kIsSetPin,
    kPinLength,
    kIsSetBiometrics,
    kFakeBalanceTotal,
    kFakeBalanceMap,
    kWalletOrder,
    kSelectWalletGridView,
    kHodlInsightsWalletIds,
    kFavoriteWalletIds,
    kExcludedFromTotalBalanceWalletIds,
    kWalletTargetSatsMap,
    kWalletAppearanceMap,
    kAllFeaturesRecentIds,
    kAddWalletHintDismissed,
    kBalanceHistoryGestureGuideDismissed,
    kAllFeaturesHintDismissed,
    kWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate,
    kArkWallet,
    kArkWalletMemos,
    kArkWalletRejectedSends,
    kArkWalletPastMovements,
    kArkWalletBalanceOutdated,
    kArkWalletUnit,
    kArkWalletExit,
    kArkWalletExitHistory,
    kArkBoardFundingTxids,
    kArkExitFeeTxids,
    kArkExitFeeReturnTxids,
    kPendingReceiveAddresses,
    kArkExitClaimTxids,
  ];

  /// 코코넛 오픈 스토어 소개 카드 숨김 만료일
  static const String kOpenStoreIntroCardHiddenUntil = 'OPEN_STORE_INTRO_CARD_HIDDEN_UNTIL';

  /// 아크 지갑 정보(시드는 보안 저장소)
  static const String kArkWallet = 'ark_wallet_v1';

  /// 아크 거래 메모, 거래 id → 메모
  static const String kArkWalletMemos = 'ark_wallet_memos_v1';
  static const String kArkWalletRejectedSends = 'ark_wallet_rejected_sends_v1';

  /// 최신 잔액으로 업데이트하기 전의 아크 거래들
  static const String kArkWalletPastMovements = 'ark_wallet_past_movements_v1';

  /// 다른 지갑이 잔액을 써서 이 기기의 아크 잔액이 최신이 아님
  static const String kArkWalletBalanceOutdated = 'ark_wallet_balance_outdated_v1';

  /// 아크 지갑 금액 단위(sats 또는 ₿), 코코넛 단위 설정과 따로
  static const String kArkWalletUnit = 'ark_wallet_unit_v1';

  /// 진행 중이거나 끝난 서버 없이 출금 하나
  static const String kArkWalletExit = 'ark_wallet_exit_v1';

  /// 아크 출금 알림 권한을 시스템 창으로 물은 적 있음
  static const String kArkNotificationAsked = 'ark_notification_asked';

  /// 화면에서 치운 지난 서버 없이 출금들, 거래 상세에서 찾아 씀
  static const String kArkWalletExitHistory = 'ark_wallet_exit_history_v1';

  /// 아크 채우기 거래 ID들. 핫월렛 거래 상세에서 RBF를 막는 데 씀
  static const String kArkBoardFundingTxids = 'ark_board_funding_txids_v1';

  /// 서버 없이 출금 수수료를 옮긴 거래와 남은 수수료를 돌려준 거래 ID들. 핫월렛 거래 상세 안내 카드에 씀
  static const String kArkExitFeeTxids = 'ark_exit_fee_txids_v1';
  static const String kArkExitFeeReturnTxids = 'ark_exit_fee_return_txids_v1';
  static const String kPendingReceiveAddresses = 'pending_receive_addresses_v1';
  static const String kArkExitClaimTxids = 'ark_exit_claim_txids_v1';

  /// CCOS feature runtime
  static const String kCcosActivatedFeatureIds = 'CCOS_ACTIVATED_FEATURE_IDS';
  static const String kCcosEntitlementSnapshots = 'CCOS_ENTITLEMENT_SNAPSHOTS';
}
