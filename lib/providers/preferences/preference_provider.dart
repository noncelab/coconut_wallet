import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:coconut_wallet/ccos/ccos_feature_registry.dart';
import 'package:coconut_wallet/ccos/ccos_feature_runtime.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/constants/app_language.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/constants/wallet_constants.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/model/preference/home_feature.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/preferences/electrum_server_provider.dart';
import 'package:coconut_wallet/providers/preferences/feature_settings_provider.dart';
import 'package:coconut_wallet/enums/utxo_enums.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/repository/realm/wallet_preferences_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/utils/locale_util.dart';
import 'package:intl/intl.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/system_chrome_util.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:collection/collection.dart';
import 'package:tuple/tuple.dart';

class PreferenceProvider extends ChangeNotifier {
  final SharedPrefsRepository _sharedPrefs = SharedPrefsRepository();
  final WalletPreferencesRepository _walletPreferencesRepository;
  late final CcosFeatureActivationStore _ccosFeatureActivationStore;
  late final CcosFeatureEntitlementStore _ccosFeatureEntitlementStore;
  static const CcosFeatureAvailabilityResolver _ccosAvailabilityResolver = CcosFeatureAvailabilityResolver();

  // FeatureSettingsProvider는 선택적으로 주입받을 수 있음 (Facade 패턴)
  // 주입되지 않으면 내부에서 직접 관리 (하위 호환성)
  FeatureSettingsProvider? _featureSettingsProvider;

  final ElectrumServerProvider _electrumServerProvider;
  final BlockExplorerProvider _blockExplorerProvider;

  /// 홈 화면 잔액 숨기기 on/off 여부
  late bool _isBalanceHidden;
  bool get isBalanceHidden => _isBalanceHidden;

  late bool _isFakeBalanceActive;
  bool get isFakeBalanceActive => _isFakeBalanceActive;

  late bool _isFiatBalanceHidden;
  bool get isFiatBalanceHidden => _isFiatBalanceHidden;

  late HomeAddWalletOption _homeAddWalletOption;
  HomeAddWalletOption get homeAddWalletOption => _homeAddWalletOption;

  late List<WalletFilter> _walletFilterOrder;
  List<WalletFilter> get walletFilterOrder => List.unmodifiable(_walletFilterOrder);
  late Set<WalletFilter> _visibleWalletFilters;
  Set<WalletFilter> get visibleWalletFilters => Set.unmodifiable(_visibleWalletFilters);
  bool isWalletFilterVisible(WalletFilter filter) =>
      filter == WalletFilter.all || filter == WalletFilter.watchOnly || _visibleWalletFilters.contains(filter);

  /// 가짜 잔액 총량
  late int? _fakeBalanceTotalBtc;
  int? get fakeBalanceTotalAmount => _fakeBalanceTotalBtc;

  late BitcoinUnit _bitcoinUnit;
  bool get isBtcUnit => _bitcoinUnit.isBtcUnit;
  BitcoinUnit get currentUnit => _bitcoinUnit;

  /// 전체 주소 보기 화면 '사용 전 주소만 보기' 여부
  late bool _showOnlyUnusedAddresses;
  bool get showOnlyUnusedAddresses => _showOnlyUnusedAddresses;

  /// 보내기 화면 [수신자 추가하기 카드] 확인 여부
  late bool _hasSeenAddRecipientCard;
  bool get hasSeenAddRecipientCard => _hasSeenAddRecipientCard;

  /// 언어 설정
  late String _language;
  String get language => _language;

  /// 숫자 형식 프리셋
  late NumberFormatPreset _numberFormatPreset;
  NumberFormatPreset get numberFormatPreset => _numberFormatPreset;

  /// UTXO 수동선택 모드 여부
  late bool _isManualUtxoSelectionMode;
  bool get isManualUtxoSelectionMode => _isManualUtxoSelectionMode;

  /// 보내기와 받기에서 금액을 법정 화폐로도 입력할 수 있게 할지. 끄면 비트코인 단위로만 입력한다.
  late bool _fiatAmountInput;
  bool get fiatAmountInput => _fiatAmountInput;

  late TransactionFeeLevel _defaultFeeLevel;
  TransactionFeeLevel get defaultFeeLevel => _defaultFeeLevel;

  /// 선택된 통화
  late FiatCode _selectedFiat;
  FiatCode get selectedFiat => _selectedFiat;

  /// 지갑 순서
  late List<int> _walletOrder;
  List<int> get walletOrder => _walletOrder;

  /// 지갑 즐겨찾기 목록
  late List<int> _favoriteWalletIds;
  List<int> get favoriteWalletIds => _favoriteWalletIds;
  late bool _hasInitializedFavoriteWalletIds;

  /// 총 잔액에서 제외할 지갑 목록
  /// 0.x의 "총 잔액에서 제외" 목록. 1.0부터 합계에 쓰지 않는다("모든 지갑"은 전체 합산, 일부만 보려면 위젯·인사이트에서 지갑을 고른다).
  /// Realm에 남아 있는 값이라 지갑 삭제 때 정리만 한다.
  late List<int> _excludedFromTotalBalanceWalletIds;
  List<int> get excludedFromTotalBalanceWalletIds => _excludedFromTotalBalanceWalletIds;

  /// 홈 화면에 표시할 기능(최근 거래, 분석 ...)
  // FeatureSettingsProvider로 위임
  List<HomeFeature> get homeFeatures => _featureSettingsProvider?.features ?? [];

  /// 특정 기능이 활성화되어 있는지 확인
  bool isHomeFeatureEnabled(HomeFeatureType type) {
    return _featureSettingsProvider?.isEnabled(type) ?? false;
  }

  // 분석 위젯 설정 (FeatureSettingsProvider로 위임)
  int get analysisPeriod => _featureSettingsProvider?.analysisPeriod ?? 30;
  Tuple2<DateTime?, DateTime?> get analysisPeriodRange =>
      _featureSettingsProvider?.analysisPeriodRange ?? const Tuple2(null, null);
  AnalysisTransactionType get selectedAnalysisTransactionType =>
      _featureSettingsProvider?.selectedAnalysisTransactionType ?? AnalysisTransactionType.all;

  late UtxoOrder _utxoSortOrder;
  UtxoOrder get utxoSortOrder => _utxoSortOrder;

  /// UTXO 구간별 색상 테마
  late UtxoTierTheme _utxoTierTheme;
  UtxoTierTheme get utxoTierTheme => _utxoTierTheme;

  /// 테마 variant
  late CoconutThemeVariant _themeVariant;
  CoconutThemeVariant get themeVariant => _themeVariant;

  late DateTime? _openStoreIntroCardHiddenUntil;
  Set<String> _ccosActivatedFeatureIds = <String>{};
  Map<String, CcosFeatureEntitlement> _ccosEntitlements = <String, CcosFeatureEntitlement>{};
  bool _isCcosRuntimeReady = false;
  bool get shouldShowOpenStoreIntroCard {
    // CCOS 기능을 활성화한 사용자는 카드를 더이상 띄우지 않는다.
    if (getCcosFeatureAvailability(CcosFeatureRegistrySource.featuredListing.id).isActivated) {
      return false;
    }
    // 활성화하지 않은 사용자는 30일 재노출 로직 적용
    final hiddenUntil = _openStoreIntroCardHiddenUntil;
    return hiddenUntil == null || DateTime.now().isAfter(hiddenUntil);
  }

  bool get isCcosRuntimeReady => _isCcosRuntimeReady;

  /// [iosRegionCode]는 AppBootstrap이 읽은 iOS 지역 설정이다.
  /// [systemLocale]·[timeZoneName]은 테스트에서 기기 값을 고정할 때만 넘긴다. 없으면 기기 값을 쓴다.
  PreferenceProvider(
    this._walletPreferencesRepository,
    this._electrumServerProvider,
    this._blockExplorerProvider, {
    FeatureSettingsProvider? featureSettingsProvider,
    String? iosRegionCode,
    Locale? systemLocale,
    String? timeZoneName,
  }) : _featureSettingsProvider = featureSettingsProvider {
    _ccosFeatureActivationStore = SharedPrefsCcosFeatureActivationStore(_sharedPrefs);
    _ccosFeatureEntitlementStore = SharedPrefsCcosFeatureEntitlementStore(_sharedPrefs);

    _initializeLanguageFromSystem(systemLocale);
    // 통화 설정 초기화. 앱 언어(_language)를 쓰므로 언어 초기화 뒤에 둔다.
    _selectedFiat = resolveInitialFiat(
      _sharedPrefs,
      iosRegionCode: iosRegionCode,
      systemLocale: systemLocale ?? PlatformDispatcher.instance.locale,
      appLanguage: _language,
      timeZoneName: timeZoneName ?? DateTime.now().timeZoneName,
    );
    _initializeNumberFormatFromLocale();

    _electrumServerProvider.addListener(notifyListeners);
    _blockExplorerProvider.addListener(notifyListeners);
    _fakeBalanceTotalBtc = _sharedPrefs.getIntOrNull(SharedPrefKeys.kFakeBalanceTotal);
    _isFiatBalanceHidden = _sharedPrefs.getBool(SharedPrefKeys.kIsFiatBalanceHidden);
    _isFakeBalanceActive = _fakeBalanceTotalBtc != null;
    _isBalanceHidden = _sharedPrefs.getBool(SharedPrefKeys.kIsBalanceHidden);
    _homeAddWalletOption = HomeAddWalletOption.values.firstWhere(
      (option) => option.name == _sharedPrefs.getString(SharedPrefKeys.kHomeAddWalletOption),
      orElse: () => HomeAddWalletOption.all,
    );
    _walletFilterOrder = _loadWalletFilterOrder();
    _visibleWalletFilters = _loadVisibleWalletFilters();
    _bitcoinUnit = _loadBitcoinUnit();
    _showOnlyUnusedAddresses = _sharedPrefs.getBool(SharedPrefKeys.kShowOnlyUnusedAddresses);
    _hasInitializedFavoriteWalletIds = _walletPreferencesRepository.hasWalletPreferences();
    _walletOrder = _walletPreferencesRepository.getWalletOrder().toList();
    _favoriteWalletIds = _walletPreferencesRepository.getFavoriteWalletIds().toList();
    _excludedFromTotalBalanceWalletIds = _walletPreferencesRepository.getExcludedWalletIds().toList();
    // FeatureSettingsProvider가 없으면 내부에서 생성 (하위 호환성)
    // 주입된 경우에는 이미 초기화되어 있음
    _featureSettingsProvider ??= FeatureSettingsProvider();
    _hasSeenAddRecipientCard = _sharedPrefs.getBool(SharedPrefKeys.kHasSeenAddRecipientCard);
    _utxoSortOrder =
        _sharedPrefs.getString(SharedPrefKeys.kUtxoSortOrder).isNotEmpty
            ? UtxoOrder.values.firstWhere(
              (e) => e.name == _sharedPrefs.getString(SharedPrefKeys.kUtxoSortOrder),
              orElse: () => UtxoOrder.byAmountDesc,
            )
            : UtxoOrder.byAmountDesc;
    _isManualUtxoSelectionMode = _sharedPrefs.getBool(SharedPrefKeys.kIsManualUtxoSelectionMode);
    _fiatAmountInput = _sharedPrefs.getBool(SharedPrefKeys.kFiatAmountInput);
    final savedFeeLevel = _sharedPrefs.getString(SharedPrefKeys.kDefaultFeeLevel);
    _defaultFeeLevel = TransactionFeeLevel.values.firstWhere(
      (level) => level.name == savedFeeLevel,
      orElse: () => TransactionFeeLevel.halfhour,
    );
    _utxoTierTheme = UtxoTierThemes.fromId(_sharedPrefs.getString(SharedPrefKeys.kUtxoTierThemeId));

    _themeVariant = _loadThemeVariant();
    _openStoreIntroCardHiddenUntil = _loadOpenStoreIntroCardHiddenUntil();

    Future<void>.microtask(loadCcosRuntimeState);
  }

  /// 앱 시작 때 쓸 통화를 정하고, 새로 정한 값은 저장한다. [appLanguage]는 언어 초기화를 마친 앱 언어 설정값이다.
  /// 지역은 iOS 지역 설정([iosRegionCode]), 없으면 첫 번째 선호 locale([systemLocale])의 지역을 쓴다.
  /// - 저장된 통화가 없으면(새 설치) 기기 지역, 지역이 없으면 앱 언어로 기본 통화를 정해 저장한다.
  /// - 예전 기본값 KRW가 저장된 기존 사용자는 지역이 KR이 아니고 앱 언어도 ko가 아닐 때만 같은 기준으로 바로잡는다.
  ///   KRW가 아닌 저장값은 건드리지 않고, 확인 플래그를 남겨 설치당 한 번만 확인한다.
  ///   통화를 새로 저장할 때는 저장이 확인된 뒤에 플래그를 남긴다([_saveFiatThenMarkChecked]).
  /// - [timeZoneName]이 KST(대한민국·북한)면 지역·언어와 관계없이 새 설치는 KRW로 정하고, 저장된 KRW도 바로잡지 않는다.
  ///   DateTime.timeZoneName은 Android·iOS 모두 localtime_r()의 tm_zone, 곧 기기 tz 데이터베이스의 약어다
  ///   (dart-lang/sdk 3.9.2 runtime/vm/os_android.cc·os_macos.cc의 OS::GetTimeZoneName).
  ///   IANA tzdata에서 KST는 Asia/Seoul·Asia/Pyongyang만 쓰고, 같은 UTC+9인 Asia/Tokyo는 JST, 나머지는 WIT나 +09다.
  /// - 통화 선택이 생기기 전 버전(mainnet 0.0.12·regtest 3.1.6 이하)에서 지갑을 추가·삭제한 설치는 통화가 저장돼 있지 않지만
  ///   그때 쓰던 KRW가 저장된 것으로 보고 위 보정 규칙을 적용한다. 그 버전들은 지갑을 추가·삭제할 때만 WALLET_COUNT를 남겼고,
  ///   지금은 PreferenceProvider 뒤에 만들어지는 WalletProvider만 남기므로 새 설치에서는 이 시점에 없다.
  @visibleForTesting
  static FiatCode resolveInitialFiat(
    SharedPrefsRepository prefs, {
    String? iosRegionCode,
    required Locale systemLocale,
    required String appLanguage,
    required String timeZoneName,
  }) {
    final isKoreaTimeZone = timeZoneName == 'KST';
    final region = iosRegionCode == null || iosRegionCode.isEmpty ? systemLocale.countryCode : iosRegionCode;
    final storedCode = prefs.getString(SharedPrefKeys.kSelectedFiat);
    final isPreFiatInstall = storedCode.isEmpty && prefs.isContainsKey(SharedPrefKeys.kWalletCount);
    final savedCode = isPreFiatInstall ? FiatCode.KRW.code : storedCode;
    final isRegionCheckPending = !prefs.getBool(SharedPrefKeys.kHasCheckedRegionDefaultFiat);

    final isLegacyKrwDefault =
        isRegionCheckPending &&
        savedCode == FiatCode.KRW.code &&
        !isKoreaTimeZone &&
        region?.toUpperCase() != 'KR' &&
        appLanguage != AppLanguage.ko.code;
    if (savedCode.isNotEmpty && !isLegacyKrwDefault) {
      final saved = FiatCode.values.firstWhere((fiat) => fiat.code == savedCode, orElse: () => FiatCode.KRW);
      if (isPreFiatInstall) {
        unawaited(_saveFiatThenMarkChecked(prefs, saved));
      } else if (isRegionCheckPending) {
        unawaited(_markRegionChecked(prefs));
      }
      return saved;
    }

    // 지역은 기기 설정을, 지역이 없을 때 쓰는 언어는 앱 언어 설정을 따른다.
    final fiat = isKoreaTimeZone ? FiatCode.KRW : defaultFiatForLocale(Locale(appLanguage, region));
    unawaited(_saveFiatThenMarkChecked(prefs, fiat));
    return fiat;
  }

  /// 통화를 먼저 저장하고, 기기 저장소가 저장을 확인했을 때(true)만 확인 플래그를 남긴다.
  /// 저장이 거절(false)되거나 실패하거나 그 사이에 앱이 꺼지면 플래그가 없으므로, 다음 실행에서 같은 확인을 다시 하고 결과는 같다.
  static Future<void> _saveFiatThenMarkChecked(SharedPrefsRepository prefs, FiatCode fiat) async {
    try {
      if (await prefs.setStringAndConfirm(SharedPrefKeys.kSelectedFiat, fiat.code)) {
        await _markRegionChecked(prefs);
      } else {
        Logger.error('PreferenceProvider: 기기 저장소가 통화 저장을 거절해 확인 플래그를 남기지 않음');
      }
    } catch (e) {
      Logger.error('PreferenceProvider: 통화 저장 실패: $e');
    }
  }

  static Future<void> _markRegionChecked(SharedPrefsRepository prefs) async {
    try {
      if (!await prefs.setBoolAndConfirm(SharedPrefKeys.kHasCheckedRegionDefaultFiat, true)) {
        Logger.error('PreferenceProvider: 기기 저장소가 확인 플래그 저장을 거절함');
      }
    } catch (e) {
      Logger.error('PreferenceProvider: 확인 플래그 저장 실패: $e');
    }
  }

  /// OS 설정에 따라 언어 설정 초기화
  /// [systemLocale]은 테스트에서 기기 언어를 고정할 때만 넘어온다. 없으면 기기 언어를 쓴다.
  void _initializeLanguageFromSystem(Locale? systemLocale) {
    _migrateLanguageCodeIfNeeded();

    bool changed = false;
    if (_sharedPrefs.isContainsKey(SharedPrefKeys.kLanguage)) {
      _language = _sharedPrefs.getString(SharedPrefKeys.kLanguage);
    } else {
      _language = getSystemLanguageCode(systemLocale);
      _sharedPrefs.setString(SharedPrefKeys.kLanguage, _language);
      changed = true;
    }

    _applyLanguageSetting();
    if (changed) {
      notifyListeners();
    }
  }

  /// 이전 국가 코드 기반 언어 코드(kr, jp)를 ISO 639-1 언어 코드(ko, ja)로 마이그레이션
  void _migrateLanguageCodeIfNeeded() {
    if (_sharedPrefs.isContainsKey(SharedPrefKeys.kLanguage)) {
      final storedLanguage = _sharedPrefs.getString(SharedPrefKeys.kLanguage);
      final migratedLanguage = migrateLanguageCode(storedLanguage);
      if (migratedLanguage != storedLanguage) {
        _sharedPrefs.setString(SharedPrefKeys.kLanguage, migratedLanguage);
      }
    }
  }

  /// 언어 설정 적용
  void _applyLanguageSetting() {
    try {
      Logger.log('Applying language setting: $_language');
      LocaleSettings.setLocaleSync(resolveAppLocale(_language));
    } catch (e) {
      // 언어 초기화 실패 시 로그 출력 (선택사항)
      Logger.log('Language initialization failed: $e');
    }
  }

  /// OS locale을 기반으로 숫자 포맷 preset을 초기화합니다.
  /// 이미 저장된 값이 있으면 해당 값을 사용하고, 없으면 시스템 locale에서 유추하여 저장합니다.
  void _initializeNumberFormatFromLocale() {
    NumberFormatPreset preset;

    if (_sharedPrefs.isContainsKey(SharedPrefKeys.kNumberFormatPreset)) {
      preset = NumberFormatPreset.fromCode(_sharedPrefs.getString(SharedPrefKeys.kNumberFormatPreset));
    } else {
      final locale = PlatformDispatcher.instance.locale;
      final localeName = Intl.canonicalizedLocale(locale.toLanguageTag());
      preset = NumberFormatPreset.fromLocale(localeName);
      _sharedPrefs.setString(SharedPrefKeys.kNumberFormatPreset, preset.name);
    }

    _numberFormatPreset = preset;
    NumberFormatConfig.instance.applyPreset(preset);
  }

  /// 설정 화면에서 사용자가 숫자 포맷 preset을 변경할 때 사용합니다.
  Future<void> changeNumberFormatPreset(NumberFormatPreset preset) async {
    _numberFormatPreset = preset;
    await _sharedPrefs.setString(SharedPrefKeys.kNumberFormatPreset, preset.name);
    NumberFormatConfig.instance.applyPreset(preset);
    notifyListeners();
  }

  /// 홈 화면 잔액 숨기기
  Future<void> changeIsBalanceHidden(bool isOn) async {
    _isBalanceHidden = isOn;
    await _sharedPrefs.setBool(SharedPrefKeys.kIsBalanceHidden, isOn);

    notifyListeners();
  }

  /// 홈 화면 법정화폐 잔액 숨기기
  Future<void> changeIsFiatBalanceHidden(bool isOn) async {
    _isFiatBalanceHidden = isOn;
    await _sharedPrefs.setBool(SharedPrefKeys.kIsFiatBalanceHidden, isOn);

    notifyListeners();
  }

  /// 홈 화면 상단 지갑 추가 버튼 설정
  Future<void> changeHomeAddWalletOption(HomeAddWalletOption option) async {
    if (_homeAddWalletOption == option) return;
    _homeAddWalletOption = option;
    await _sharedPrefs.setString(SharedPrefKeys.kHomeAddWalletOption, option.name);
    notifyListeners();
  }

  List<WalletFilter> _loadWalletFilterOrder() {
    final storedNames = _sharedPrefs.getString(SharedPrefKeys.kWalletFilterOrder).split(',');
    final storedFilters =
        storedNames
            .map((name) => WalletFilter.values.where((filter) => filter.name == name).firstOrNull)
            .whereType<WalletFilter>()
            .where((filter) => filter != WalletFilter.all)
            .toSet()
            .toList();
    final movableFilters = WalletFilter.values.where((filter) => filter != WalletFilter.all);
    return [WalletFilter.all, ...storedFilters, ...movableFilters.where((filter) => !storedFilters.contains(filter))];
  }

  Future<void> setWalletFilterOrder(List<WalletFilter> order) async {
    final movableFilters =
        order.where((filter) => filter != WalletFilter.all).toSet().toList()
          ..addAll(WalletFilter.values.where((filter) => filter != WalletFilter.all && !order.contains(filter)));
    _walletFilterOrder = [WalletFilter.all, ...movableFilters];
    await _sharedPrefs.setString(
      SharedPrefKeys.kWalletFilterOrder,
      _walletFilterOrder.map((filter) => filter.name).join(','),
    );
    notifyListeners();
  }

  Set<WalletFilter> _loadVisibleWalletFilters() {
    final stored = _sharedPrefs.getStringOrNull(SharedPrefKeys.kVisibleWalletFilters);
    if (stored == null) return {WalletFilter.watchOnly, WalletFilter.hot};
    return {
      WalletFilter.watchOnly,
      ...stored
          .split(',')
          .map((name) => WalletFilter.values.where((filter) => filter.name == name).firstOrNull)
          .whereType<WalletFilter>()
          .where((filter) => filter != WalletFilter.all),
    };
  }

  Future<void> setWalletFilterVisible(WalletFilter filter, bool isVisible) async {
    if (filter == WalletFilter.all || filter == WalletFilter.watchOnly) return;
    if (isVisible) {
      _visibleWalletFilters.add(filter);
    } else {
      _visibleWalletFilters.remove(filter);
    }
    await _sharedPrefs.setString(
      SharedPrefKeys.kVisibleWalletFilters,
      _visibleWalletFilters.map((filter) => filter.name).join(','),
    );
    notifyListeners();
  }

  Future<void> setVisibleWalletFilters(Set<WalletFilter> filters) async {
    _visibleWalletFilters = {
      WalletFilter.watchOnly,
      ...filters.where((filter) => filter != WalletFilter.all && filter != WalletFilter.watchOnly),
    };
    await _sharedPrefs.setString(
      SharedPrefKeys.kVisibleWalletFilters,
      _visibleWalletFilters.map((filter) => filter.name).join(','),
    );
    notifyListeners();
  }

  /// 가짜 잔액 활성화 상태 변경
  Future<void> toggleFakeBalanceActivation(bool isActive) async {
    _isFakeBalanceActive = isActive;
    if (!isActive) {
      await clearFakeBalanceTotalAmount();
    }
    notifyListeners();
  }

  /// 비트코인 기본 단위
  Future<void> changeBitcoinUnit(BitcoinUnit unit) async {
    if (_bitcoinUnit == unit) return;
    _bitcoinUnit = unit;
    await _sharedPrefs.setString(SharedPrefKeys.kBitcoinUnit, unit.storageKey);
    notifyListeners();
  }

  Future<void> changeUtxoTierTheme(UtxoTierTheme theme) async {
    if (_utxoTierTheme.id == theme.id) return;
    _utxoTierTheme = theme;
    await _sharedPrefs.setString(SharedPrefKeys.kUtxoTierThemeId, theme.id);
    notifyListeners();
  }

  @Deprecated('changeBitcoinUnit를 사용하세요')
  Future<void> changeIsBtcUnit(bool isBtcUnit) async {
    await changeBitcoinUnit(isBtcUnit ? BitcoinUnit.btc : BitcoinUnit.sats);
  }

  /// 기존 bool(kIsBtcUnit) → 새 String(kBitcoinUnit) 마이그레이션 포함 로딩
  BitcoinUnit _loadBitcoinUnit() {
    final newKey = _sharedPrefs.getString(SharedPrefKeys.kBitcoinUnit);
    if (newKey.isNotEmpty) {
      return BitcoinUnit.fromStorageKey(newKey);
    }

    // 새 키가 없으면 레거시 bool에서 마이그레이션
    if (_sharedPrefs.isContainsKey(SharedPrefKeys.kIsBtcUnit)) {
      final legacy = _sharedPrefs.getBool(SharedPrefKeys.kIsBtcUnit);
      final unit = BitcoinUnit.fromLegacyBool(legacy);
      _sharedPrefs.setString(SharedPrefKeys.kBitcoinUnit, unit.storageKey);
      return unit;
    }

    return BitcoinUnit.btc;
  }

  /// 주소 리스트 화면 '사용 전 주소만 보기' 옵션
  Future<void> changeShowOnlyUnusedAddresses(bool show) async {
    _showOnlyUnusedAddresses = show;
    await _sharedPrefs.setBool(SharedPrefKeys.kShowOnlyUnusedAddresses, show);
    notifyListeners();
  }

  /// 주소 리스트 화면 '입금'/'잔돈' 세그먼트 툴팁을 이미 봤는지 여부
  bool hasSeenReceivingTooltip() => _sharedPrefs.getString(SharedPrefKeys.kReceivingTooltipLastShownDate).isNotEmpty;
  bool hasSeenChangeTooltip() => _sharedPrefs.getString(SharedPrefKeys.kChangeTooltipLastShownDate).isNotEmpty;

  Future<void> markReceivingTooltipShown() => _markTooltipShown(SharedPrefKeys.kReceivingTooltipLastShownDate);
  Future<void> markChangeTooltipShown() => _markTooltipShown(SharedPrefKeys.kChangeTooltipLastShownDate);

  Future<void> _markTooltipShown(String key) {
    return _sharedPrefs.setString(key, DateTime.now().toIso8601String());
  }

  /// 언어 변경
  Future<void> changeLanguage(String languageCode) async {
    _language = languageCode;
    await _sharedPrefs.setString(SharedPrefKeys.kLanguage, languageCode);

    // 언어 설정 적용
    _applyLanguageSetting();

    // 언어 설정 후 상태 업데이트
    notifyListeners();
  }

  /// 통화 변경
  Future<void> changeFiat(FiatCode fiatCode) async {
    _selectedFiat = fiatCode;
    // 직접 고른 통화는 지역 보정이 다시 바꾸지 않도록, 저장이 확인되면 확인 플래그도 남긴다.
    // 앞서 플래그 저장이 실패했어도 여기서 남긴다.
    await _saveFiatThenMarkChecked(_sharedPrefs, fiatCode);
    notifyListeners();
  }

  /// 가짜 잔액 분배
  Future<void> distributeFakeBalance(
    List<WalletItemBase> wallets, {
    required bool isFakeBalanceActive,
    double? fakeBalanceTotalSats,
  }) async {
    assert(
      isFakeBalanceActive == true && fakeBalanceTotalSats != null,
      'isFakeBalanceActive일 때, fakeBalanceTotalSats는 필수 값입니다.',
    );

    var fakeBalanceTotalBtc = fakeBalanceTotalSats ?? _fakeBalanceTotalBtc!.toDouble();
    fakeBalanceTotalBtc = fakeBalanceTotalBtc / 100000000;

    if (isFakeBalanceActive != _isFakeBalanceActive) {
      await toggleFakeBalanceActivation(_isFakeBalanceActive);
    }

    if (!isFakeBalanceActive) return;

    final fixedString = fakeBalanceTotalBtc.toStringAsFixed(8).replaceAll('.', '');
    fakeBalanceTotalBtc = double.parse(fixedString);

    final Map<int, dynamic> fakeBalanceMap = {};

    final splits = FakeBalanceUtil.distributeFakeBalance(fakeBalanceTotalBtc, wallets.length, BitcoinUnit.sats);

    for (int i = 0; i < splits.length; i++) {
      final walletId = wallets[i].id;
      final fakeBalance = splits[i];
      fakeBalanceMap[walletId] = fakeBalance;
    }

    await setFakeBalanceTotalAmount(fakeBalanceTotalBtc.toInt());
    await setFakeBalanceMap(fakeBalanceMap);
    await changeIsBalanceHidden(false); // 가짜 잔액 설정 시 잔액 숨기기는 해제
  }

  /// 가짜 잔액 총량 수정
  Future<void> setFakeBalanceTotalAmount(int balance) async {
    _fakeBalanceTotalBtc = balance;
    await _sharedPrefs.setInt(SharedPrefKeys.kFakeBalanceTotal, balance);
    notifyListeners();
  }

  /// 가짜 잔액 총량 초기화
  Future<void> clearFakeBalanceTotalAmount() async {
    _fakeBalanceTotalBtc = null;
    await _sharedPrefs.deleteSharedPrefsWithKey(SharedPrefKeys.kFakeBalanceTotal);
    await _sharedPrefs.deleteSharedPrefsWithKey(SharedPrefKeys.kFakeBalanceMap);
    notifyListeners();
  }

  /// 가짜 잔액 설정
  Future<void> setFakeBalance(int walletId, int fakeBalance) async {
    final Map<int, dynamic> map = getFakeBalanceMap();
    map[walletId] = fakeBalance;
    await setFakeBalanceMap(map);
  }

  /// 가짜 잔액 불러오기
  double getFakeBalance(int walletId) {
    final Map<int, dynamic> map = getFakeBalanceMap();
    return (map[walletId] as num?)?.toDouble() ?? 0.0;
  }

  /// 가짜 잔액 삭제
  Future<void> removeFakeBalance(int walletId) async {
    final Map<int, dynamic> map = getFakeBalanceMap();
    map.remove(walletId);
    await setFakeBalanceMap(map);
  }

  /// 가짜 잔액 Map 불러오기
  Map<int, dynamic> getFakeBalanceMap() {
    final String encoded = _sharedPrefs.getString(SharedPrefKeys.kFakeBalanceMap);
    if (encoded.isEmpty) return {};
    final Map<String, dynamic> decoded = Map<String, dynamic>.from(json.decode(encoded));
    return decoded.map((key, value) => MapEntry(int.parse(key), value));
  }

  /// 가짜 잔액 Map 설정
  Future<void> setFakeBalanceMap(Map<int, dynamic> map) async {
    final Map<String, dynamic> stringKeyMap = map.map((key, value) => MapEntry(key.toString(), value));
    final String encoded = json.encode(stringKeyMap);
    await _sharedPrefs.setString(SharedPrefKeys.kFakeBalanceMap, encoded);
  }

  /// 지갑 순서 설정
  Future<void> setWalletOrder(List<int> walletOrder) async {
    _walletOrder = walletOrder;
    await _walletPreferencesRepository.setWalletOrder(walletOrder);
    notifyListeners();
  }

  /// 지갑 순서 단일 제거
  Future<void> removeWalletOrder(int walletId) async {
    _walletOrder.remove(walletId);
    await _walletPreferencesRepository.setWalletOrder(_walletOrder);
    notifyListeners();
  }

  /// 지갑 즐겨찾기 목록 설정
  Future<void> setFavoriteWalletIds(List<int> ids) async {
    _favoriteWalletIds = ids;
    await _walletPreferencesRepository.setFavoriteWalletIds(ids);
    _hasInitializedFavoriteWalletIds = true;
    notifyListeners();
  }

  /// 지갑 즐겨찾기 단일 제거
  Future<void> removeFavoriteWalletId(int walletId) async {
    _favoriteWalletIds.remove(walletId);
    await _walletPreferencesRepository.setFavoriteWalletIds(_favoriteWalletIds);
    notifyListeners();
  }

  /// 총 잔액에서 제외할 지갑 단일 제거
  Future<void> removeExcludedFromTotalBalanceWalletId(int walletId) async {
    _excludedFromTotalBalanceWalletIds.remove(walletId);
    await _walletPreferencesRepository.setExcludedWalletIds(_excludedFromTotalBalanceWalletIds);
    notifyListeners();
  }

  /// UTXO 수동 선택 지갑 목록에서 제거
  @Deprecated('Manual UTXO Selection Mode 는 이제 앱 전체 설정으로 변경되어, 개별 지갑 설정이 제거되었습니다.')
  Future<void> removeManualUtxoSelectionWalletId(int walletId) async {
    final ids = _walletPreferencesRepository.getManualUtxoSelectionWalletIds();
    if (ids.contains(walletId)) {
      ids.remove(walletId);
      await _walletPreferencesRepository.setManualUtxoSelectionWalletIds(ids);
    }
  }

  /// 홈 화면에 표시할 기능 (FeatureSettingsProvider로 위임)
  List<HomeFeature> getHomeFeatures() {
    return _featureSettingsProvider?.features ?? [];
  }

  Future<void> setHomeFeautres(List<HomeFeature> features) async {
    // FeatureSettingsProvider로 위임
    await _featureSettingsProvider?.setFeatures(features);
    notifyListeners();
  }

  Future<void> setWalletPreferences(List<WalletItemBase> walletItemList) async {
    var walletOrder = _walletOrder;
    var favoriteWalletIds = _favoriteWalletIds;

    if (walletOrder.isEmpty) {
      walletOrder = List.from(walletItemList.map((w) => w.id));
      await setWalletOrder(walletOrder);
    }
    if (!_hasInitializedFavoriteWalletIds) {
      var watchOnlyCount = 0;
      var hotWalletCount = 0;
      favoriteWalletIds =
          walletItemList
              .where((wallet) {
                if (wallet.hasLocalKey) {
                  if (hotWalletCount >= kMaxFavoriteWalletCountPerType) return false;
                  hotWalletCount++;
                  return true;
                }
                if (watchOnlyCount >= kMaxFavoriteWalletCountPerType) return false;
                watchOnlyCount++;
                return true;
              })
              .map((wallet) => wallet.id)
              .toList();
      await setFavoriteWalletIds(favoriteWalletIds);
    }

    // FeatureSettingsProvider의 동기화 메서드 사용
    await _featureSettingsProvider?.synchronizeWithDefaults(walletList: walletItemList);

    notifyListeners();
  }

  /// 분석 설정 (FeatureSettingsProvider로 위임)
  Tuple2<DateTime?, DateTime?> getAnalysisPeriodRange() {
    return _featureSettingsProvider?.getAnalysisPeriodRange() ?? const Tuple2(null, null);
  }

  Future<void> setAnalysisPeriodRange(DateTime start, DateTime end) async {
    await _featureSettingsProvider?.setAnalysisPeriodRange(start, end);
    notifyListeners();
  }

  int getAnalysisPeriod() {
    return _featureSettingsProvider?.getAnalysisPeriod() ?? 30;
  }

  Future<void> setAnalysisPeriod(int days) async {
    await _featureSettingsProvider?.setAnalysisPeriod(days);
    notifyListeners();
  }

  AnalysisTransactionType getAnalysisTransactionType() {
    return _featureSettingsProvider?.getAnalysisTransactionType() ?? AnalysisTransactionType.all;
  }

  Future<void> setAnalysisTransactionType(AnalysisTransactionType transactionType) async {
    await _featureSettingsProvider?.setAnalysisTransactionType(transactionType);
    notifyListeners();
  }

  /// 보내기 화면 [수신자 추가 카드] 확인 여부 활성화 - 보내기 화면 진입시 Bounce 애니메이션을 처리하지 않음
  Future<void> setHasSeenAddRecipientCard() async {
    _hasSeenAddRecipientCard = true;
    await _sharedPrefs.setBool(SharedPrefKeys.kHasSeenAddRecipientCard, _hasSeenAddRecipientCard);
    notifyListeners();
  }

  // 마지막으로 선택한 UTXO 정렬 방식 저장
  Future<void> setLastUtxoOrder(UtxoOrder utxoOrder) async {
    _utxoSortOrder = utxoOrder;
    await _sharedPrefs.setString(SharedPrefKeys.kUtxoSortOrder, utxoOrder.name);
    vibrateExtraLight();
    notifyListeners();
  }

  // UTXO 수동선택 모드 여부
  Future<void> setManualUtxoSelectionMode(bool isManual) async {
    _isManualUtxoSelectionMode = isManual;
    await _sharedPrefs.setBool(SharedPrefKeys.kIsManualUtxoSelectionMode, isManual);
    notifyListeners();
  }

  Future<void> setFiatAmountInput(bool isOn) async {
    _fiatAmountInput = isOn;
    await _sharedPrefs.setBool(SharedPrefKeys.kFiatAmountInput, isOn);
    notifyListeners();
  }

  Future<void> setDefaultFeeLevel(TransactionFeeLevel level) async {
    if (!await _sharedPrefs.setStringAndConfirm(SharedPrefKeys.kDefaultFeeLevel, level.name)) {
      throw StateError('Failed to save the default fee priority');
    }
    _defaultFeeLevel = level;
    notifyListeners();
  }

  CoconutThemeVariant _loadThemeVariant() {
    final stored = _sharedPrefs.getString(SharedPrefKeys.kThemeVariant);
    return CoconutThemeVariant.values.firstWhere((e) => e.name == stored, orElse: () => CoconutThemeVariant.dark);
  }

  Future<void> changeThemeVariant(CoconutThemeVariant variant) async {
    _themeVariant = variant;
    CoconutThemeController.variantNotifier.value = variant;
    await _sharedPrefs.setString(SharedPrefKeys.kThemeVariant, variant.name);
    updateSystemBarColor(variant);
    notifyListeners();
  }

  DateTime? _loadOpenStoreIntroCardHiddenUntil() {
    final stored = _sharedPrefs.getStringOrNull(SharedPrefKeys.kOpenStoreIntroCardHiddenUntil);
    if (stored == null || stored.isEmpty) {
      return null;
    }
    return DateTime.tryParse(stored);
  }

  static const Duration _openStoreIntroCardHiddenDuration = kDebugMode ? Duration(minutes: 1) : Duration(days: 30);

  Future<void> hideOpenStoreIntroCardForOneMonth() async {
    _openStoreIntroCardHiddenUntil = DateTime.now().add(_openStoreIntroCardHiddenDuration);
    await _sharedPrefs.setString(
      SharedPrefKeys.kOpenStoreIntroCardHiddenUntil,
      _openStoreIntroCardHiddenUntil!.toIso8601String(),
    );
    notifyListeners();
  }

  Future<void> loadCcosRuntimeState() async {
    _ccosActivatedFeatureIds = await _ccosFeatureActivationStore.loadActivatedFeatureIds();
    _ccosEntitlements = await _ccosFeatureEntitlementStore.loadEntitlements();
    _isCcosRuntimeReady = true;
    notifyListeners();
  }

  CcosFeatureAvailability getCcosFeatureAvailability(String featureId) {
    final listing = CcosFeatureRegistrySource.findListingById(featureId);
    if (listing == null) {
      return const CcosFeatureAvailability(
        featureId: '',
        isVisible: false,
        isActivated: false,
        isEntitled: false,
        isAvailable: false,
      );
    }

    return _ccosAvailabilityResolver.resolve(
      listing: listing,
      activatedFeatureIds: _ccosActivatedFeatureIds,
      entitlements: _ccosEntitlements,
    );
  }

  String? getCcosFeatureStatusLabel(String featureId) {
    final availability = getCcosFeatureAvailability(featureId);
    if (availability.isActivated) return t.ccos.feature_status.activated;
    if (availability.isEntitled) return t.ccos.feature_status.purchased;
    return null;
  }

  Future<void> activateCcosFeature(String featureId) async {
    await _ccosFeatureActivationStore.setActivated(featureId, true);
    _ccosActivatedFeatureIds = await _ccosFeatureActivationStore.loadActivatedFeatureIds();
    notifyListeners();
  }

  Future<void> deactivateCcosFeature(String featureId) async {
    await _ccosFeatureActivationStore.setActivated(featureId, false);
    _ccosActivatedFeatureIds = await _ccosFeatureActivationStore.loadActivatedFeatureIds();
    notifyListeners();
  }

  Future<void> markCcosFeaturePurchased(
    String featureId, {
    CcosFeatureEntitlementSource source = CcosFeatureEntitlementSource.localSnapshot,
  }) async {
    _ccosEntitlements = Map<String, CcosFeatureEntitlement>.from(_ccosEntitlements)
      ..[featureId] = CcosFeatureEntitlement(
        featureId: featureId,
        isEntitled: true,
        source: source,
        updatedAt: DateTime.now(),
      );

    await _ccosFeatureEntitlementStore.saveEntitlements(_ccosEntitlements.values);
    notifyListeners();
  }

  Future<void> purchaseAndActivateCcosFeature(
    String featureId, {
    CcosFeatureEntitlementSource source = CcosFeatureEntitlementSource.localSnapshot,
  }) async {
    await markCcosFeaturePurchased(featureId, source: source);
    await activateCcosFeature(featureId);
  }

  @override
  void dispose() {
    _electrumServerProvider.removeListener(notifyListeners);
    _blockExplorerProvider.removeListener(notifyListeners);
    super.dispose();
  }
}
