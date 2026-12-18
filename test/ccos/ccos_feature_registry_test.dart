import 'package:coconut_wallet/ccos/ccos_feature_registry.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_feature.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_server_config.dart';
import 'package:coconut_wallet/ccos/features/coconut_theme/coconut_theme_feature.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => ArkServerConfig.isConfiguredOverride = true);

  tearDown(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    ArkServerConfig.isConfiguredOverride = null;
    ArkServerConfig.isRegtestOverride = null;
  });

  group('CcosFeatureRegistrySource', () {
    test('allListings에는 featuredListing이 포함되어 있다', () {
      // CcosFeatureListing has no == override, and featuredListing/allListings each build a
      // fresh instance per call, so compare by id rather than by object identity.
      final ids = CcosFeatureRegistrySource.allListings.map((listing) => listing.id);
      expect(ids, contains(CcosFeatureRegistrySource.featuredListing.id));
    });

    test('findListingById는 일치하는 기능을 반환한다', () {
      const id = CoconutThemeFeature.id;

      final found = CcosFeatureRegistrySource.findListingById(id);

      expect(found, isNotNull);
      expect(found!.id, id);
    });

    test('findListingById는 존재하지 않는 id에 대해 null을 반환한다', () {
      final found = CcosFeatureRegistrySource.findListingById('does-not-exist');

      expect(found, isNull);
    });
  });

  group('CoconutPulpFeature.listing', () {
    test('id가 lib/ccos/features/coconut_pulp/ 폴더명 규칙과 일치한다', () {
      expect(CoconutThemeFeature.id, 'ccos-feature-theme-coconut-pulp');
      expect(CoconutThemeFeature.listing.id, CoconutThemeFeature.id);
    });

    test('theme 카테고리로 등록되어 있고 연결된 테마 variant가 있다', () {
      final listing = CoconutThemeFeature.listing;

      expect(listing.category, CcosFeatureCategory.theme);
      expect(listing.isSelectableTheme, isTrue);
      expect(listing.linkedVariant, isNotNull);
    });

    test('무료 기능은 entitlement가 필요하지 않다', () {
      expect(CoconutThemeFeature.listing.priceType, CcosListingPriceType.free);
      expect(CoconutThemeFeature.listing.requiresEntitlement, isFalse);
    });

    for (final locale in AppLocale.values) {
      test('locale=$locale 문구가 전부 번역되어 있다', () {
        LocaleSettings.setLocaleSync(locale);

        final listing = CoconutThemeFeature.listing;

        expect(listing.title, isNotEmpty);
        expect(listing.description, isNotEmpty);
        expect(listing.author, isNotEmpty);
        expect(listing.authorBio, isNotEmpty);
        expect(listing.authorIntent, isNotEmpty);
        expect(listing.whyItBelongs, isNotEmpty);
        expect(listing.featureHelp, isNotEmpty);
        expect(listing.tags, isNotEmpty);
        if (locale == AppLocale.th) {
          expect(listing.title, 'ธีม Coconut');
        }
        if (locale == AppLocale.id) {
          expect(listing.title, 'Tema Coconut');
        }
      });
    }
  });

  group('store details', () {
    test('listings carry store details', () {
      for (final listing in CcosFeatureRegistrySource.allListings) {
        expect(listing.subtitle, isNotEmpty, reason: listing.id);
        expect(listing.iconPath, isNotEmpty, reason: listing.id);
        expect(listing.creatorStory.paragraphs, isNotEmpty, reason: listing.id);
        expect(listing.creatorStory.belief, isNotEmpty, reason: listing.id);
      }
    });

    for (final (configured, regtest, listed, addable) in [
      (true, true, true, true),
      (false, true, true, false),
      (false, false, false, false),
      (true, false, true, true),
    ]) {
      test('ark with server=$configured regtest=$regtest is listed=$listed addable=$addable', () {
        ArkServerConfig.isConfiguredOverride = configured;
        ArkServerConfig.isRegtestOverride = regtest;

        final listing = CcosFeatureRegistrySource.findListingById(ArkFeature.id);
        expect(listing != null, listed);
        if (listing != null) expect(listing.isUnavailable, !addable);
      });
    }

    test('ark is hidden without an ark server', () {
      ArkServerConfig.isConfiguredOverride = false;
      ArkServerConfig.isRegtestOverride = false;

      expect(CcosFeatureRegistrySource.allListings.map((listing) => listing.id), isNot(contains(ArkFeature.id)));
      expect(CcosFeatureRegistrySource.findListingById(ArkFeature.id), isNull);
    });

    test('ark offers a home shortcut added on activation', () {
      final shortcut = ArkFeature.listing.homeShortcut!;

      expect(shortcut.label(), ArkFeature.listing.title);
      expect(shortcut.iconPath, FeatureArkIconPath.barkWalletLogo);
      expect(shortcut.addToHomeOnActivate, isTrue);
    });

    test('the coconut theme offers no home entries', () {
      final listing = CcosFeatureRegistrySource.featuredListing;

      expect(listing.homeShortcut, isNull);
      expect(listing.homeWidget, isNull);
    });

    test('the store lists ark first, then the coconut theme', () {
      expect(CcosFeatureRegistrySource.allListings.map((listing) => listing.id), [
        ArkFeature.id,
        CoconutThemeFeature.id,
      ]);
      expect(CcosFeatureRegistrySource.featuredListing.id, CoconutThemeFeature.id);
    });

    test('ark is Bark Wallet by Second and has no quote', () {
      final listing = ArkFeature.listing;

      expect(listing.title, 'Bark Wallet');
      expect(listing.author, 'Second');
      expect(listing.iconPath, FeatureArkIconPath.barkWalletLogo);
      expect(listing.creatorStory.quote, isNull);
      expect(listing.creatorStory.quoteAttribution, isNull);
      expect(listing.screenshots, hasLength(6));
    });

    test('theme tells its own store creator story without the feedback quote', () {
      LocaleSettings.setLocaleSync(AppLocale.ko);
      final story = CoconutThemeFeature.listing.creatorStory;

      expect(story.quote, isNull);
      expect(story.quoteAttribution, isNull);
      expect(story.paragraphs, [
        '코코넛 팀은 비트코인 전용 지갑 코코넛 월렛과 볼트를 만들고 있어요.',
        '처음에 코코넛 월렛은 볼트와 구분하기 위해 의도적으로 어두운 테마만 제공했어요.',
        '하지만 코코넛 오픈 스토어를 구상하며, \'누구나 새로운 기능을 제안하고 함께 만들어가는 경험\'을 잘 보여줄 수 있는 예시가 무얼까 고민하며 코코넛 테마를 추가하게 되었어요.',
      ]);
      expect(story.belief, '코코넛 테마를 선보이며 누구나 기여할 수 있는 코코넛 오픈 스토어를 그릴 수 있길 바랐어요');
    });

    test('screenshots fall back to English outside Korean', () {
      final shot = ArkFeature.listing.screenshots.first;

      expect(shot.assetPathFor(AppLocale.ko), shot.koAssetPath);
      for (final locale in AppLocale.values.where((locale) => locale != AppLocale.ko)) {
        expect(shot.assetPathFor(locale), shot.enAssetPath);
      }
      expect(shot.koAssetPath, isNot(shot.enAssetPath));
    });

    for (final locale in AppLocale.values.where((locale) => locale != AppLocale.ko)) {
      test('locale=$locale ark store copy is translated', () {
        LocaleSettings.setLocaleSync(AppLocale.en);
        final english = ArkFeature.listing;
        LocaleSettings.setLocaleSync(locale);
        final listing = ArkFeature.listing;

        expect(listing.title, 'Bark Wallet');
        expect(listing.author, 'Second');
        expect(listing.subtitle, isNotEmpty);
        expect(listing.screenshots.every((shot) => shot.caption.isNotEmpty), isTrue);
        // 영어로 대신 보여 주지 않고 그 언어 소개 글이 나와야 한다
        if (locale != AppLocale.en) expect(listing.description, isNot(english.description));
      });
    }
  });
}
