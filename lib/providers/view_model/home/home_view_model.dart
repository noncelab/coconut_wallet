import 'package:collection/collection.dart';
import 'package:coconut_wallet/ccos/ccos_feature_registry.dart';
import 'package:coconut_wallet/ccos/ccos_home_entry.dart';
import 'package:coconut_wallet/model/feature/feature_item.dart';
import 'package:coconut_wallet/model/home/home_configuration.dart';
import 'package:coconut_wallet/model/home/home_item.dart';
import 'package:coconut_wallet/model/home/home_item_definition.dart';
import 'package:coconut_wallet/model/home/home_item_ids.dart';
import 'package:coconut_wallet/model/home/home_preset.dart';
import 'package:coconut_wallet/model/home/shortcut_wallet_context.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/home_configuration_repository.dart';
import 'package:coconut_wallet/services/feature/feature_registry.dart';
import 'package:coconut_wallet/services/home/home_grid_layout.dart';
import 'package:coconut_wallet/services/home/home_item_registry.dart';
import 'package:coconut_wallet/services/home/home_presets.dart';
import 'package:coconut_wallet/services/home/builtin_home_widgets.dart';
import 'package:flutter/foundation.dart';

class HomeViewModel extends ChangeNotifier {
  static const _legacyDummyWidgetId = 'dummy_widget';

  final HomeConfigurationRepository _repository;
  final List<WalletItemBase> Function() _wallets;
  final FeatureRegistry features;
  final List<HomePreset> _presets;
  final bool Function(FeatureItem feature) _isFeatureAvailable;
  final bool _legacyFakeBalanceActive;
  final bool _legacyBalanceHidden;
  final PriceProvider? _priceProvider;
  late final HomeItemRegistry registry;
  late HomeConfiguration _configuration;
  final Listenable? _walletListChanges;
  final void Function()? _onAddWalletHintDismissed;
  late final ValueNotifier<bool> _noWallets = ValueNotifier(_wallets().isEmpty);
  bool _addWalletHintDismissed;
  final void Function()? _onAllFeaturesHintDismissed;
  bool _allFeaturesHintDismissed;
  bool _addWalletHintReminded = false;
  int _addWalletHintNudges = 0;
  final bool Function(String featureId) _isCcosFeatureActivated;
  final bool Function() _isCcosActivationReady;
  final Listenable? _ccosActivationChanges;
  final List<CcosFeatureListing> Function() _ccosListings;
  Map<String, bool>? _ccosActive;
  final CcosHomeEntryLog? _ccosHomeEntries;

  HomeViewModel({
    required HomeConfigurationRepository repository,
    required List<WalletItemBase> Function() wallets,
    required ShortcutTap onShortcutTap,
    FeatureRegistry? features,
    List<HomeItemDefinition>? widgetDefinitions,
    List<HomePreset>? presets,
    bool Function(FeatureItem feature)? isFeatureAvailable,
    bool legacyFakeBalanceActive = false,
    bool legacyBalanceHidden = false,
    PriceProvider? priceProvider,
    Listenable? walletListChanges,
    bool addWalletHintDismissed = false,
    void Function()? onAddWalletHintDismissed,
    bool allFeaturesHintDismissed = false,
    void Function()? onAllFeaturesHintDismissed,
    bool Function(String featureId)? isCcosFeatureActivated,
    bool Function()? isCcosActivationReady,
    Listenable? ccosActivationChanges,
    List<CcosFeatureListing> Function()? ccosListings,
    CcosHomeEntryLog? ccosHomeEntries,
  }) : _repository = repository,
       _ccosHomeEntries = ccosHomeEntries,
       _allFeaturesHintDismissed = allFeaturesHintDismissed,
       _onAllFeaturesHintDismissed = onAllFeaturesHintDismissed,
       _walletListChanges = walletListChanges,
       _addWalletHintDismissed = addWalletHintDismissed,
       _onAddWalletHintDismissed = onAddWalletHintDismissed,
       _isFeatureAvailable = isFeatureAvailable ?? ((_) => true),
       _isCcosFeatureActivated = isCcosFeatureActivated ?? ((_) => false),
       _isCcosActivationReady = isCcosActivationReady ?? (() => true),
       _ccosActivationChanges = ccosActivationChanges,
       _ccosListings = ccosListings ?? (() => CcosFeatureRegistrySource.allListings),
       _legacyFakeBalanceActive = legacyFakeBalanceActive,
       _legacyBalanceHidden = legacyBalanceHidden,
       _priceProvider = priceProvider,
       _wallets = wallets,
       _presets = presets ?? builtinHomePresets(),
       features = features ?? FeatureRegistry.builtin() {
    registry = HomeItemRegistry();
    for (final definition in widgetDefinitions ?? builtinHomeWidgets()) {
      registry.register(definition);
    }
    registry.registerShortcuts(this.features, onTap: onShortcutTap, noWallets: _noWallets);
    registry.registerCcosEntries(_ccosListings(), onTap: onShortcutTap);
    _configuration = _load();
    _priceProvider?.setHomeWidgetFiats(widgetFiats);
    _walletListChanges?.addListener(_onWalletListChanged);
    if (_isCcosActivationReady()) _ccosActive = _currentCcosActive();
    _ccosActivationChanges?.addListener(_onCcosActivationChanged);
  }

  /// 아직 추가하지 않은 오픈 스토어 기능의 항목이면 그 기능 id
  String? lockedCcosFeatureOf(FeatureItem feature) {
    final featureId = feature.ccosFeatureId;
    return featureId != null && !_isCcosFeatureActivated(featureId) ? featureId : null;
  }

  bool isLockedByCcos(HomeItemDefinition definition) {
    final featureId = definition.ccosFeatureId;
    return featureId != null && !_isCcosFeatureActivated(featureId);
  }

  Map<String, bool> _currentCcosActive() => {
    for (final listing in _ccosListings()) listing.id: _isCcosFeatureActivated(listing.id),
  };

  void _onCcosActivationChanged() {
    if (!_isCcosActivationReady()) return;
    final active = _ccosActive;
    if (active == null) {
      _ccosActive = _currentCcosActive();
      notifyListeners();
      return;
    }
    for (final listing in _ccosListings()) {
      final now = _isCcosFeatureActivated(listing.id);
      final before = active[listing.id] ?? false;
      active[listing.id] = now;
      if (now == before) continue;
      if (now) {
        final shortcut = listing.homeShortcut;
        final definition = shortcut == null ? null : registry.byId(HomeItemIds.shortcut(shortcut.id));
        if (shortcut != null && shortcut.addToHomeOnActivate && definition != null && !isOnHome(definition)) {
          addItem(definition);
          _ccosHomeEntries?.shortcutAdded(listing.id, shortcut.label());
        }
      } else {
        final shortcut = listing.homeShortcut;
        final definition = shortcut == null ? null : registry.byId(HomeItemIds.shortcut(shortcut.id));
        if (shortcut != null && definition != null && isOnHome(definition)) {
          _ccosHomeEntries?.shortcutRemoved(listing.id, shortcut.label());
        }
        final ids = {
          for (final definition in registry.all)
            if (definition.ccosFeatureId == listing.id) definition.id,
        };
        _apply(
          _configuration.items
              .where((item) => ids.contains(item.definitionId))
              .fold(_configuration, (next, item) => next.removeItem(item.id)),
        );
      }
    }
  }

  /// 지갑이 하나도 없으면 true. 지갑이 필요한 바로가기를 흐리게 하고 지갑 추가 말풍선을 띄운다.
  ValueListenable<bool> get noWallets => _noWallets;

  /// 앱 바 지갑 추가 버튼의 말풍선. 지갑이 없고, 닫지 않았거나 흐린 바로가기를 눌러 다시 부른 경우에 보인다.
  bool get showsAddWalletHint => _noWallets.value && (!_addWalletHintDismissed || _addWalletHintReminded);

  /// 흐린 바로가기를 누를 때마다 늘어난다. 말풍선이 이 값이 바뀔 때 살짝 흔들린다.
  int get addWalletHintNudges => _addWalletHintNudges;

  void _onWalletListChanged() {
    final empty = _wallets().isEmpty;
    if (_noWallets.value == empty) return;
    _noWallets.value = empty;
    if (!empty) _addWalletHintReminded = false;
    notifyListeners();
  }

  void remindAddWallet() {
    _addWalletHintReminded = true;
    _addWalletHintNudges++;
    notifyListeners();
  }

  /// 홈을 옆으로 밀면 All Features가 나온다는 말풍선. 지갑 추가 말풍선이 떠 있지 않을 때, All Features를 한 번도 열지 않았으면 보인다.
  bool get showsAllFeaturesHint => !_allFeaturesHintDismissed && !showsAddWalletHint;

  void dismissAllFeaturesHint() {
    if (_allFeaturesHintDismissed) return;
    _allFeaturesHintDismissed = true;
    _onAllFeaturesHintDismissed?.call();
    notifyListeners();
  }

  void dismissAddWalletHint() {
    _addWalletHintReminded = false;
    if (!_addWalletHintDismissed) {
      _addWalletHintDismissed = true;
      _onAddWalletHintDismissed?.call();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _walletListChanges?.removeListener(_onWalletListChanged);
    _ccosActivationChanges?.removeListener(_onCcosActivationChanged);
    _noWallets.dispose();
    super.dispose();
  }

  HomeConfiguration get configuration => _configuration;

  /// 홈 위젯 설정에서 고른 통화. 고르지 않은 위젯은 선택 통화를 쓴다.
  Set<FiatCode> get widgetFiats => {
    for (final item in _configuration.items) ...?HomeWidgetSettings.fromConfiguration(item.configuration).fiats,
  };

  /// 현재 배치가 프리셋과 같으면 그 프리셋을 표시한다. 위젯의 개별 설정은 배치에 영향을 주지 않는다.
  String? get currentPresetId {
    for (final preset in _presets) {
      final presetItems = previewOf(preset).items;
      final currentItems = _configuration.items;
      if (presetItems.length != currentItems.length) continue;
      if (IterableZip([presetItems, currentItems]).every((pair) {
        final expected = pair[0];
        final actual = pair[1];
        return expected.definitionId == actual.definitionId &&
            expected.span == actual.span &&
            expected.position == actual.position;
      })) {
        return preset.id;
      }
    }
    return null;
  }

  ShortcutWalletContext get shortcutWalletContext => _configuration.shortcutWalletContext;

  static HomeConfiguration defaultConfiguration() {
    return HomeConfiguration(
      items: [
        const HomeItem(
          id: 'watch-only-wallet-stack',
          definitionId: HomeItemIds.watchOnlyWalletStack,
          kind: HomeItemKind.widget,
          order: 0,
          span: HomeSpan.small,
        ),
        HomeItem(
          id: 'shortcut-calculator',
          definitionId: HomeItemIds.shortcut(FeatureIds.calculator),
          kind: HomeItemKind.shortcut,
          order: 1,
          span: HomeSpan.shortcut,
        ),
      ],
    );
  }

  HomeConfiguration _load() {
    final saved = _repository.load();
    final usable = saved == null || saved.items.any((item) => item.definitionId == _legacyDummyWidgetId) ? null : saved;
    final cleaned = usable == null ? _firstInstallConfiguration() : _withoutUnregisteredShortcuts(usable);
    final positioned = HomeGridLayout(cleaned.normalize(registry.byId)).positionedConfiguration;
    if (positioned != saved) _repository.save(positioned);
    return positioned;
  }

  /// 저장된 새 홈 구성이 없을 때 이전 잔액 설정을 프리셋으로 옮긴다. 가짜 잔액이 숨김보다 우선한다.
  HomeConfiguration _firstInstallConfiguration() {
    final presetId = !_legacyFakeBalanceActive && _legacyBalanceHidden ? 'hide_balances' : defaultPresetId;
    final preset = _presets.where((preset) => preset.id == presetId).firstOrNull ?? _presets.firstOrNull;
    final configuration = preset == null ? null : _presetConfiguration(preset, HomeConfiguration(items: const []));
    return configuration == null || configuration.items.isEmpty ? defaultConfiguration() : configuration;
  }

  HomeConfiguration _withoutUnregisteredShortcuts(HomeConfiguration configuration) {
    var result = configuration;
    for (final item in configuration.items) {
      if (item.kind == HomeItemKind.shortcut && registry.byId(item.definitionId) == null) {
        result = result.removeItem(item.id);
      }
    }
    return result;
  }

  HomeConfiguration? _previousArrangement;

  bool get canUndoArrangement => _previousArrangement != null;

  void undoArrangement() {
    final previous = _previousArrangement;
    if (previous != null) _apply(previous);
  }

  HomeConfiguration _apply(HomeConfiguration next, {bool rememberArrangement = false}) {
    final positioned = HomeGridLayout(next).positionedConfiguration;
    if (rememberArrangement && positioned == _configuration) return _configuration;
    _previousArrangement = rememberArrangement ? _configuration : null;
    _configuration = positioned;
    _repository.save(_configuration);
    _priceProvider?.setHomeWidgetFiats(widgetFiats);
    notifyListeners();
    return _configuration;
  }

  HomeGridLayout _layoutFor(int? columns) =>
      HomeGridLayout(HomeGridLayout(_configuration).reflow(columns ?? _configuration.columns));

  void moveToCell(String id, HomeGridPosition position, {int? columns}) {
    final layout = _layoutFor(columns);
    final moved = layout.moveToCell(id, position);
    if (moved == layout.positionedConfiguration) return;
    _apply(moved, rememberArrangement: true);
  }

  void insertBefore(String id, String beforeId, {int? columns}) {
    final layout = _layoutFor(columns);
    final moved = layout.moveBefore(id, beforeId);
    if (moved == layout.positionedConfiguration) return;
    _apply(moved, rememberArrangement: true);
  }

  void removeItem(String id) => _apply(_configuration.removeItem(id));

  bool isOnHome(HomeItemDefinition definition) =>
      _configuration.items.any((item) => item.definitionId == definition.id);

  List<HomeItemDefinition> get widgetDefinitions =>
      registry.all.where((definition) => definition.kind == HomeItemKind.widget).toList();

  List<(HomeItemCategory, List<HomeItemDefinition>)> get widgetSections => [
    for (final category in HomeItemCategory.values)
      if (widgetDefinitions.where((definition) => definition.category == category).toList() case final definitions
          when definitions.isNotEmpty)
        (category, definitions),
  ];

  List<ShortcutDefinition> get shortcutDefinitions => registry.all.whereType<ShortcutDefinition>().toList();

  /// 홈에 아직 없고 지금 쓸 수 있는 바로가기 (예: 용어집은 앱 언어가 한국어·일본어일 때만)
  List<ShortcutDefinition> get addableShortcutDefinitions =>
      shortcutDefinitions
          .where((definition) => !isOnHome(definition) && _isFeatureAvailable(definition.feature))
          .toList();

  List<ShortcutDefinition> get shortcutsOnHome => [
    for (final item in _configuration.items)
      if (item.kind == HomeItemKind.shortcut)
        if (registry.byId(item.definitionId) case final ShortcutDefinition definition) definition,
  ];

  List<WalletItemBase> get wallets => _wallets();

  ShortcutWalletContext? walletContextWithoutAsking() => _walletContextWithoutAsking(shortcutWalletContext);

  ShortcutWalletContext? _walletContextWithoutAsking(ShortcutWalletContext current) {
    final wallets = _wallets();
    if (wallets.isEmpty) return const ShortcutWalletContext.askEveryTime();
    if (wallets.length == 1) {
      return current.mode == ShortcutWalletMode.askEveryTime
          ? ShortcutWalletContext.wallet(wallets.single.id)
          : current;
    }
    return null;
  }

  void addItem(
    HomeItemDefinition definition, {
    ShortcutWalletContext? walletContext,
    Map<String, Object?> configuration = const {},
    HomeSpan? span,
  }) {
    final base =
        walletContext == null
            ? _configuration
            : HomeConfiguration(
              version: _configuration.version,
              columns: _configuration.columns,
              items: _configuration.items,
              shortcutWalletContext: walletContext,
            );
    _apply(
      base.addItem(
        HomeItem(
          id: 'item-${DateTime.now().microsecondsSinceEpoch}',
          definitionId: definition.id,
          kind: definition.kind,
          order: 0,
          span: span != null && definition.supportedSpans.contains(span) ? span : definition.supportedSpans.first,
          configuration: configuration,
        ),
      ),
    );
  }

  /// 설정 시트로 바꿀 수 있는 값 포함 여부
  /// 지갑이 필요한 바로가기는 공통 지갑을 바꿀 수 있다.
  bool canConfigure(HomeItemDefinition definition) =>
      definition is ShortcutDefinition ? definition.requiresWalletContext : !definition.settings.isEmpty;

  bool _isArranging = false;

  /// 홈 화면 편집 중(모든 항목이 흔들리고 끌어서 옮기거나 지울 수 있음)
  bool get isArranging => _isArranging;

  void startArranging() {
    if (_isArranging) return;
    _isArranging = true;
    notifyListeners();
  }

  void finishArranging() {
    if (!_isArranging) return;
    _isArranging = false;
    notifyListeners();
  }

  HomeItem? itemOf(HomeItemDefinition definition) =>
      _configuration.items.firstWhereOrNull((item) => item.definitionId == definition.id);

  void updateItemConfiguration(String id, Map<String, Object?> configuration) {
    _apply(
      HomeConfiguration(
        version: _configuration.version,
        columns: _configuration.columns,
        items: [
          for (final item in _configuration.items) item.id == id ? item.copyWith(configuration: configuration) : item,
        ],
        shortcutWalletContext: _configuration.shortcutWalletContext,
      ),
    );
  }

  void updateShortcutWalletContext(ShortcutWalletContext walletContext) {
    _apply(
      HomeConfiguration(
        version: _configuration.version,
        columns: _configuration.columns,
        items: _configuration.items,
        shortcutWalletContext: walletContext,
      ),
    );
  }

  List<HomePreset> get presets => _presets;

  List<HomeItemDefinition> definitionsOf(HomePreset preset) =>
      preset.definitionIds.map(registry.byId).whereType<HomeItemDefinition>().toList();

  /// 프리셋을 적용했을 때의 홈 구성(저장 x)
  HomeConfiguration previewOf(HomePreset preset) => _presetConfiguration(preset, _configuration);

  HomeConfiguration _presetConfiguration(HomePreset preset, HomeConfiguration base) {
    final definitions = definitionsOf(preset);
    final needsWallet = definitions.any((definition) => definition.requiresWalletContext);
    return HomeGridLayout(
      HomeConfiguration(
        version: base.version,
        // Presets start from their canonical design so every viewport can project its shortcut groups.
        columns: HomeGridLayout.columns,
        items: [
          for (final (index, definition) in definitions.indexed)
            HomeItem(
              id: 'preset-${preset.id}-$index',
              definitionId: definition.id,
              kind: definition.kind,
              order: index,
              span: preset.spans[definition.id] ?? definition.supportedSpans.first,
              position: index == 0 ? const HomeGridPosition(0, 0) : null,
            ),
        ],
        shortcutWalletContext:
            needsWallet
                ? _walletContextWithoutAsking(base.shortcutWalletContext) ?? base.shortcutWalletContext
                : base.shortcutWalletContext,
      ),
    ).positionedConfiguration;
  }

  /// 홈 구성을 프리셋으로 바꾸고, 되돌릴 수 있게 바꾸기 전 구성을 돌려준다.
  HomeConfiguration applyPreset(HomePreset preset) {
    final previous = _configuration;
    _apply(previewOf(preset));
    return previous;
  }

  void restore(HomeConfiguration configuration) => _apply(configuration);

  /// 위젯 크기를 바꾼다. 키우든 줄이든 앞 항목은 그대로 두고, 그 항목부터 뒤 항목을 순서대로 다시 채운다.
  /// 그래서 키우면 뒤 항목이 밀려나고, 줄이면 생긴 빈칸을 뒤 항목이 당겨 와 채운다.
  void resizeItem(String id, HomeSpan span, {int? columns}) {
    final item = _configuration.items.where((item) => item.id == id).firstOrNull;
    if (item == null) return;
    final definition = registry.byId(item.definitionId);
    if (item.span == span || definition == null || !definition.supportedSpans.contains(span)) return;
    _apply(_layoutFor(columns).resizeItem(id, span));
  }

  void removeDefinition(HomeItemDefinition definition) {
    var next = _configuration;
    for (final item in _configuration.items.where((item) => item.definitionId == definition.id)) {
      next = next.removeItem(item.id);
    }
    _apply(next);
  }

  bool shouldAddWalletBeforeLaunch(FeatureItem feature) =>
      feature.context == FeatureContext.wallet && _wallets().isEmpty;
}
