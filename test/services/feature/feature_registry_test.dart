import 'dart:io';

import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/feature/feature_item.dart';
import 'package:coconut_wallet/services/feature/feature_registry.dart';
import 'package:coconut_wallet/services/feature/safety_features.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final registry = FeatureRegistry.builtin();

  test('top-level items: inventory chapters 3 and 4, add wallet split in two, safety check (13 global + 8 wallet)', () {
    expect(registry.topLevel.where((item) => item.context == FeatureContext.none), hasLength(13));
    expect(registry.topLevel.where((item) => item.context == FeatureContext.wallet), hasLength(8));
  });

  test('every top-level item can be launched and every sub-item points to an existing parent', () {
    for (final item in registry.topLevel) {
      expect(item.launch, isNotNull, reason: item.id);
    }
    for (final item in registry.all.where((item) => item.parentId != null)) {
      expect(registry.byId(item.parentId!), isNotNull, reason: item.id);
    }
  });

  test('the six wallet-context shortcuts need a wallet', () {
    const ids = [
      FeatureIds.receive,
      FeatureIds.send,
      FeatureIds.utxoOverview,
      FeatureIds.utxoOrganizer,
      FeatureIds.addresses,
      FeatureIds.utxoTags,
    ];
    for (final id in ids) {
      final item = registry.byId(id)!;
      expect(item.context, FeatureContext.wallet, reason: id);
      expect(item.shortcutEligible, isTrue, reason: id);
    }
  });

  test('shortcut icons use the dedicated shortcut and wallet-add icons', () {
    expect(registry.byId(FeatureIds.glossary)!.iconPath, FeatureShortcutIconPath.glossary);
    expect(registry.byId(FeatureIds.labelManagement)!.iconPath, FeatureShortcutIconPath.labelManagement);
    expect(registry.byId(FeatureIds.mnemonicWordList)!.iconPath, FeatureShortcutIconPath.mnemonicWordList);
    expect(registry.byId(FeatureIds.myWallets)!.iconPath, FeatureShortcutIconPath.myWallets);
    expect(registry.byId(FeatureIds.utxoOverview)!.iconPath, FeatureShortcutIconPath.utxos);
    expect(registry.byId(FeatureIds.send)!.iconPath, FeatureShortcutIconPath.send);
    expect(registry.byId(FeatureIds.walletAddHot)!.iconPath, FeatureShortcutIconPath.walletAddHot);
    expect(registry.byId(FeatureIds.walletAddWatchOnly)!.iconPath, FeatureWalletIconPath.walletAddWatchOnly);
  });

  test('send and receive shortcut icons draw the same 2px stroke at the 24px shortcut size', () {
    double strokeAt24(String path) {
      final svg = File(path).readAsStringSync();
      final viewBox = double.parse(RegExp(r'viewBox="0 0 ([0-9.]+)').firstMatch(svg)!.group(1)!);
      final stroke = double.parse(RegExp(r'stroke-width="([0-9.]+)"').firstMatch(svg)?.group(1) ?? '1');
      return stroke * 24 / viewBox;
    }

    expect(strokeAt24(registry.byId(FeatureIds.send)!.iconPath!), closeTo(2, 0.01));
    expect(strokeAt24(registry.byId(FeatureIds.receive)!.iconPath!), closeTo(2, 0.01));
  });

  test('every shortcut has an icon that points to an existing asset', () {
    for (final item in registry.shortcutEligible) {
      expect(item.iconPath, isNotNull, reason: item.id);
      expect(File(item.iconPath!).existsSync(), isTrue, reason: item.id);
    }
  });

  test('saved transactions and the P2P calculator are shortcuts that need no wallet', () {
    for (final id in [FeatureIds.transactionDraft, FeatureIds.calculator]) {
      final item = registry.byId(id)!;
      expect(item.context, FeatureContext.none, reason: id);
      expect(item.shortcutEligible, isTrue, reason: id);
    }
  });

  test('add wallet is offered as two separate items, hot wallet and watch-only', () {
    expect(registry.byId('wallet_add'), isNull);
    for (final id in [FeatureIds.walletAddHot, FeatureIds.walletAddWatchOnly]) {
      final item = registry.byId(id)!;
      expect(item.isTopLevel, isTrue, reason: id);
      expect(item.context, FeatureContext.none, reason: id);
      expect(item.shortcutEligible, isTrue, reason: id);
    }
  });

  test('wallet add searches lead to the matching kind of wallet', () {
    expect(registry.search('지갑 복원하기').first.item.id, FeatureIds.walletAddHot);
    expect(registry.search('keystone').first.item.id, FeatureIds.walletAddWatchOnly);
    expect(registry.search('xpub').first.item.id, FeatureIds.walletAddWatchOnly);
  });

  // T3-10: 버튼이 "다시 점검하기"가 되어 검색어에 "다시 점검"을 더했다. 이전 말 "다시 검사"로도 그대로 찾는다
  test('T3-10 searching 다시 점검 or the old 다시 검사 finds the safety check', () {
    for (final query in ['다시 점검', '다시 검사']) {
      expect(registry.search(query).first.item.id, SafetyFeatureIds.safetyCheck, reason: query);
    }
  });

  test('wordlist, glossary, my wallets and memo management are shortcuts that need no wallet', () {
    for (final id in [
      FeatureIds.mnemonicWordList,
      FeatureIds.glossary,
      FeatureIds.myWallets,
      FeatureIds.labelManagement,
    ]) {
      final item = registry.byId(id)!;
      expect(item.context, FeatureContext.none, reason: id);
      expect(item.shortcutEligible, isTrue, reason: id);
    }
    expect(registry.shortcutEligible, hasLength(16));
  });

  test('the open store sits under added features and is not a shortcut', () {
    final item = registry.byId(FeatureIds.openStore)!;

    expect(item.shortcutEligible, isFalse);
    expect(item.category, isNull);
    expect(item.context, FeatureContext.none);
    expect(item.iconPath, BrandIconPath.coconutPlanet);
    expect(registry.byId(FeatureIds.appSettings)!.iconPath, FeatureSettingsIconPath.settings);
    expect(registry.byId(FeatureIds.tutorial)!.iconPath, FeatureShortcutIconPath.tutorial);
    expect(registry.byId(FeatureIds.walletDetail)!.iconPath, FeatureShortcutIconPath.walletDetail);
    expect(registry.byId(FeatureIds.transactions)!.iconPath, FeatureShortcutIconPath.transactions);
    expect(item.label(), t.feature_registry.open_store);
  });

  test('wallet detail and transactions are not offered as shortcuts', () {
    for (final id in [FeatureIds.walletDetail, FeatureIds.transactions]) {
      final item = registry.byId(id)!;
      expect(item.context, FeatureContext.wallet, reason: id);
      expect(item.shortcutEligible, isFalse, reason: id);
    }
  });

  test('a sub-item match recommends its top-level parent with the matched path', () {
    final results = registry.search('PIN');

    expect(results.first.item.id, FeatureIds.appSettings);
    expect(results.first.matchedItem.id, '${FeatureIds.appSettings}.pin');
    expect(results.first.matchedPath, hasLength(2));
  });

  test('number format labels and natural aliases resolve to app settings in every locale', () {
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    const aliases = {
      AppLocale.ko: ['숫자 형식', '숫자 구분', '천 단위', '소수점'],
      AppLocale.en: ['number format', 'thousands', 'decimal'],
      AppLocale.ja: ['数値形式', '桁区切り', '小数点'],
      AppLocale.es: ['formato numérico', 'miles', 'decimales'],
      AppLocale.de: ['Zahlenformat', 'Tausendertrennzeichen', 'Dezimaltrennzeichen'],
      AppLocale.th: ['รูปแบบตัวเลข', 'หลักพัน', 'จุดทศนิยม'],
      AppLocale.id: ['format angka', 'ribuan', 'desimal'],
    };
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      for (final query in [t.settings_screen.number_format, ...aliases[locale]!]) {
        final results = registry.search(query);
        expect(results, isNotEmpty, reason: '${locale.languageCode}: $query');
        final result = results.first;
        expect(result.item.id, FeatureIds.appSettings, reason: query);
        expect(result.matchedItem.id, 'app_settings.number_format', reason: query);
        expect(result.matchedPath, [t.feature_registry.app_settings, t.settings_screen.number_format]);
        expect(result.matchedItem.context, FeatureContext.none);
        expect(result.matchedItem.launch, isNotNull);
      }
    }
  });

  test('fee rate and speed labels find the fee priority setting in every locale', () {
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      for (final query in [t.fee_rate, ...TransactionFeeLevel.values.map((level) => level.text)]) {
        final results = registry.search(query);
        expect(
          results.map((result) => result.matchedItem.id),
          contains('app_settings.default_fee_priority'),
          reason: '${locale.languageCode}: $query',
        );
      }
    }
  });

  for (final (locale, queries) in [
    (AppLocale.th, ['บาท', 'เงินบาท', 'THB', 'thb']),
    (AppLocale.id, ['rupiah', 'Rupiah', 'IDR', 'idr', 'mata uang']),
  ]) {
    test('${locale.languageCode} currency aliases lead to the currency setting', () {
      LocaleSettings.setLocaleSync(locale);
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
      for (final query in queries) {
        expect(registry.search(query).first.matchedItem.id, 'app_settings.fiat', reason: query);
      }
    });
  }

  for (final name in ['ไทย', 'Bahasa Indonesia']) {
    test('$name leads to the language setting in every locale', () {
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
      for (final locale in AppLocale.values) {
        LocaleSettings.setLocaleSync(locale);
        expect(registry.search(name).first.matchedItem.id, 'app_settings.language', reason: locale.languageCode);
      }
    });
  }

  // develop(58dc46b80)의 검색 대상: THB의 부분 문자열이 기존 언어에서 통화 설정을 끼워 넣지 않아야 한다.
  const expectedMatches = {
    AppLocale.ko: {'t': 'unit', 'h': 'language', 'b': 'unit', 'th': null},
    AppLocale.en: {'t': 'theme', 'h': 'pin_change', 'b': 'biometrics', 'th': 'theme'},
    AppLocale.ja: {'t': 'unit', 'h': 'language', 'b': 'unit', 'th': null},
    AppLocale.es: {'t': 'theme', 'h': 'biometrics', 'b': 'pin', 'th': null},
    AppLocale.de: {'t': 'number_format', 'h': 'theme', 'b': 'biometrics', 'th': 'ccos.ccos-feature-theme-coconut-pulp'},
  };
  for (final entry in expectedMatches.entries) {
    test('Thai currency aliases preserve ${entry.key.languageCode} search matches', () {
      LocaleSettings.setLocaleSync(entry.key);
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
      final registry = FeatureRegistry.builtin();
      for (final query in {...entry.value, 'hb': null, 'thb': null}.entries) {
        final matches = registry.search(query.key).where((result) => result.item.id == FeatureIds.appSettings);
        expect(matches.map((result) => result.matchedItem.id), [
          if (query.value != null) 'app_settings.${query.value}',
        ], reason: query.key);
      }
    });
  }

  test('all registered sub-features have their own launch action', () {
    for (final item in registry.all.where((item) => !item.isTopLevel)) {
      expect(item.launch, isNotNull, reason: item.id);
    }
  });

  test('availability is applied before ranking and does not hide an available sibling', () {
    final scoped = FeatureRegistry([
      FeatureItem(id: 'settings', label: () => 'Settings'),
      FeatureItem(id: 'settings.hidden', parentId: 'settings', label: () => 'Choice'),
      FeatureItem(id: 'settings.visible', parentId: 'settings', label: () => 'Choice details'),
    ]);
    final result = scoped.search('choice', isAvailable: (item) => item.id != 'settings.hidden').single;
    expect(result.matchedItem.id, 'settings.visible');
    expect(result.score, 2);
    expect(scoped.search('choice', isAvailable: (item) => item.id != 'settings'), isEmpty);
  });

  test('equal scores retain parent-first traversal and registry group order', () {
    final scoped = FeatureRegistry([
      FeatureItem(id: 'first', label: () => 'Match'),
      FeatureItem(id: 'first.child', parentId: 'first', label: () => 'Match'),
      FeatureItem(id: 'second', label: () => 'Match'),
    ]);
    final results = scoped.search('match');
    expect(results.map((result) => result.item.id), ['first', 'second']);
    expect(results.first.matchedItem.id, 'first');
  });

  test('label import and export aliases resolve to separate targets in every locale', () {
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      for (final (query, id) in [
        (t.label_management_screen.import_title, 'label_management.import'),
        (t.label_management_screen.export_title, 'label_management.export'),
      ]) {
        expect(registry.search(query).first.matchedItem.id, id, reason: locale.languageCode);
      }
    }
  });

  test('wallet info searches lead to wallet detail', () {
    expect(registry.byId('wallet_info'), isNull);
    expect(registry.search('MFP').first.item.id, FeatureIds.walletDetail);
    expect(registry.search('지갑 정보').first.item.id, FeatureIds.walletDetail);
  });

  test('a sub-item label match recommends the parent: 주소 검색 → 주소', () {
    expect(registry.search('주소 검색').first.item.id, FeatureIds.addresses);
  });

  test('only top-level items are returned, ranked by best match', () {
    final results = registry.search('보내기');

    expect(results.every((r) => r.item.parentId == null), isTrue);
    expect(results.first.item.id, FeatureIds.send);
  });

  test('a query that matches nothing returns no results and an empty query returns nothing', () {
    expect(registry.search('zzzz-no-match'), isEmpty);
    expect(registry.search('   '), isEmpty);
  });

  test('matching ignores case and spaces', () {
    expect(registry.search('p i n').first.item.id, FeatureIds.appSettings);
  });

  test('labels, sub-feature labels and search words follow the app language after it changes', () {
    final registry = FeatureRegistry.builtin();
    addTearDown(() => LocaleSettings.setLocale(AppLocale.ko));

    LocaleSettings.setLocale(AppLocale.ko);
    expect(registry.byId(FeatureIds.send)!.label(), t.feature_registry.send);
    expect(registry.search('송금').first.item.id, FeatureIds.send);

    LocaleSettings.setLocale(AppLocale.en);
    expect(registry.byId(FeatureIds.send)!.label(), 'Send');
    expect(registry.byId('${FeatureIds.walletDetail}.delete')!.label(), 'Delete wallet');
    expect(registry.search('withdraw').first.item.id, FeatureIds.send);
    expect(registry.search('recovery phrase').first.matchedPath.last, 'Back up mnemonic');
    expect(registry.search('xpub'), isNotEmpty);
  });

  test('every language has search words and a label for every sub-feature', () {
    final registry = FeatureRegistry.builtin();
    addTearDown(() => LocaleSettings.setLocale(AppLocale.ko));
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocale(locale);
      for (final item in registry.all.where((item) => item.localizedKeywords != null)) {
        expect(item.localizedKeywords!(), isNotEmpty, reason: '${locale.languageCode} ${item.id}');
        expect(item.label().trim(), isNotEmpty, reason: '${locale.languageCode} ${item.id}');
      }
    }
  });
}
