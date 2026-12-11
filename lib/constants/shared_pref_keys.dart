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

  /// 목표 수량 화면의 모으기 계획: 채울 기간과 모으는 주기(enum 이름)
  static const String kGoalPlanPeriod = 'GOAL_PLAN_PERIOD';
  static const String kGoalPlanCycle = 'GOAL_PLAN_CYCLE';

  /// 모으기 계획의 마감일(yyyy-MM-dd). 기간을 고른 날 정해 계속 쓴다.
  static const String kGoalPlanDeadline = 'GOAL_PLAN_DEADLINE';

  /// 모으기 계획의 모으는 요일(1=월~7=일, 매주). 계획 카드에서 고르고, 알림도 이 날을 따른다.
  static const String kGoalPlanWeekday = 'GOAL_PLAN_WEEKDAY';

  /// 모으기 계획의 모으는 날짜(1~28일, 매월).
  static const String kGoalPlanDay = 'GOAL_PLAN_DAY';

  /// 모으기 알림 설정(JSON): 켜짐, 시각, 요일·날짜, 수량 표시
  static const String kGoalReminder = 'GOAL_REMINDER';

  /// 모으기 알림 예약을 지우는 중이거나 지우지 못함: 다음 실행에서 설정이 꺼져 있어도 다시 지운다(B2-초기화)
  static const String kGoalReminderCancelPending = 'GOAL_REMINDER_CANCEL_PENDING';

  /// 기기에 걸어 둔 모으기 알림 예약(JSON): 일정·목표 범위와 넣은 수량·기준일. 동기화를 기다리는 동안 일정·목표 범위가
  /// 같으면 이 수량을 그대로 둔다(6-2 A). 예약을 바꾸기 시작하면 지우고, 성공하면 쓴다
  static const String kGoalReminderBooked = 'GOAL_REMINDER_BOOKED';

  /// 모으기 알림이 따르는 지갑 범위: 목표 화면이 마지막으로 알림을 맞춘 범위(카드 9). 인사이트 선택을 저장하지 않았을 때 쓴다
  static const String kGoalReminderWalletIds = 'GOAL_REMINDER_WALLET_IDS';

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
  static const String kDefaultFeeLevel = 'DEFAULT_FEE_LEVEL';

  /// 테마 variant
  static const String kThemeVariant = 'THEME_VARIANT';

  // coconut_lib older -> after 변환으로 백업 정보가 변경되었지만 아직 확인하지 않은 지갑 ID 목록
  static const String kWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate =
      'WALLET_IDS_WITH_UNACKNOWLEDGED_OLDER_TO_AFTER_BACKUP_UPDATE';

  /// Wallet Health(Epic 3): 안전 점검 상태 JSON(기준점·앱이 보낸 txid·사건·검증 기록). 비밀번호 분실 시 초기화
  static const String kSafetyState = 'SAFETY_STATE_V1';

  /// Coconut Premium 구독 상태 캐시(표시용). 비밀번호 분실 시 초기화해도 시작할 때 스토어에서 다시 확인한다
  static const String kPremiumEntitlementCache = 'PREMIUM_ENTITLEMENT_V1';

  /// 디버그·regtest 빌드 전용 Premium 강제 켜기(메인넷 릴리즈에서는 무시)
  static const String kPremiumDebugOverride = 'PREMIUM_DEBUG_OVERRIDE';

  static const String kYubikeyExpirySeen = 'YUBIKEY_EXPIRY_SEEN';
  static const String kYubikeyRenewalSeen = 'YUBIKEY_RENEWAL_SEEN';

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
    kGoalPlanPeriod,
    kGoalPlanCycle,
    kGoalPlanDeadline,
    kGoalPlanWeekday,
    kGoalPlanDay,
    kGoalReminder,
    kGoalReminderBooked,
    kGoalReminderWalletIds,
    kFavoriteWalletIds,
    kExcludedFromTotalBalanceWalletIds,
    kWalletTargetSatsMap,
    kWalletAppearanceMap,
    kAllFeaturesRecentIds,
    kAddWalletHintDismissed,
    kBalanceHistoryGestureGuideDismissed,
    kAllFeaturesHintDismissed,
    kWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate,
    kSafetyState,
    kPremiumEntitlementCache,
    kPremiumDebugOverride,
    kYubikeyExpirySeen,
    kYubikeyRenewalSeen,
  ];

  /// 코코넛 오픈 스토어 소개 카드 숨김 만료일
  static const String kOpenStoreIntroCardHiddenUntil = 'OPEN_STORE_INTRO_CARD_HIDDEN_UNTIL';

  /// CCOS feature runtime
  static const String kCcosActivatedFeatureIds = 'CCOS_ACTIVATED_FEATURE_IDS';
  static const String kCcosEntitlementSnapshots = 'CCOS_ENTITLEMENT_SNAPSHOTS';
}
