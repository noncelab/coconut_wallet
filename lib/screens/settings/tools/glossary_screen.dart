import 'dart:convert';

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/constants/app_language.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/utils/locale_sort_util.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

class GlossaryScreen extends StatefulWidget {
  static double gutter = 16;

  /// 바텀 시트로 열면 뒤로가기 대신 닫기 버튼을 쓴다.
  final bool isBottomSheet;

  const GlossaryScreen({super.key, this.isBottomSheet = false});

  @override
  State<GlossaryScreen> createState() => _GlossaryScreenState();
}

class _GlossaryScreenState extends State<GlossaryScreen> {
  List<String> termList = [];
  Map<String, dynamic> termDetails = {};
  Map<String, List<String>> groupedTermList = {};
  late final String _language;

  @override
  void initState() {
    super.initState();
    _language = context.read<PreferenceProvider>().language;
    _loadData();
  }

  Future<void> _loadData() async {
    String detailsContent = await rootBundle.loadString('assets/files/glossary_details_$_language.json');
    setState(() {
      termDetails = json.decode(detailsContent);
      termList = termDetails.keys.toList();
      if (_language == AppLanguage.ko.code) {
        termList.sort();
        groupedTermList = groupByInitialsKo(termList);
      } else if (_language == AppLanguage.ja.code) {
        termList.sort();
        groupedTermList = groupByInitialsJa(termList);
      } else if (_language == AppLanguage.th.code) {
        termList.sort((a, b) => _thaiSortKey(a).compareTo(_thaiSortKey(b)));
        groupedTermList = groupByInitialsTh(termList);
      } else {
        termList.sort((a, b) => _latinSortKey(a).compareTo(_latinSortKey(b)));
        groupedTermList = groupByInitialsLatin(termList);
      }
    });
  }

  String getInitialKr(String input) {
    const int kSBase = 0xAC00;
    const int kLBase = 0x1100;
    const int kLEnd = 0x1112;

    List<String> initials = [
      'ㄱ',
      'ㄲ',
      'ㄴ',
      'ㄷ',
      'ㄸ',
      'ㄹ',
      'ㅁ',
      'ㅂ',
      'ㅃ',
      'ㅅ',
      'ㅆ',
      'ㅇ',
      'ㅈ',
      'ㅉ',
      'ㅊ',
      'ㅋ',
      'ㅌ',
      'ㅍ',
      'ㅎ',
    ];

    // 첫 글자 추출
    String firstChar = input[0];
    int codeUnit = firstChar.codeUnitAt(0);

    // 한글인지 확인
    if (codeUnit >= kSBase && codeUnit <= kSBase + (initials.length * 21 * 28) - 1) {
      // 초성 인덱스 계산
      int initialIndex = (codeUnit - kSBase) ~/ (21 * 28);
      return initials[initialIndex];
    } else if (codeUnit >= kLBase && codeUnit <= kLEnd) {
      // 자모음인 경우 바로 반환
      return firstChar;
    } else {
      // 한글이 아닌 경우
      return firstChar;
    }
  }

  Map<String, List<String>> groupByInitialsKo(List<String> terms) {
    Map<String, List<String>> groupedTerms = {};

    for (String term in terms) {
      String initial = getInitialKr(term);

      if (!groupedTerms.containsKey(initial)) {
        groupedTerms[initial] = [];
      }
      groupedTerms[initial]!.add(term);
    }

    return groupedTerms;
  }

  String getInitialJp(String input) {
    if (input.isEmpty) return 'その他';

    // 첫 코드포인트
    final runes = input.runes.iterator..moveNext();
    int cp = runes.current;

    // 장음부호(ー)로 시작하면 다음 문자로 대체
    if (cp == 0x30FC /* ー */ ) {
      if (runes.moveNext()) {
        cp = runes.current;
      } else {
        return 'その他';
      }
    }

    // 일본어(히라가나/가타카나)
    if (_isHiragana(cp) || _isKatakana(cp)) {
      final header = _japaneseHeaderFor(cp);
      return header;
    }

    // 영문
    final String ch = String.fromCharCode(cp);
    final int cu = ch.codeUnitAt(0);
    final bool isAsciiLetter = (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A);
    if (isAsciiLetter) return ch.toUpperCase();

    // 숫자
    final bool isDigit = (cu >= 0x30 && cu <= 0x39);
    if (isDigit) return '0-9';

    // 그 외(한자/기호 등)
    return 'その他';
  }

  static const _accents = {
    'á': 'a',
    'à': 'a',
    'ä': 'a',
    'é': 'e',
    'è': 'e',
    'í': 'i',
    'ó': 'o',
    'ö': 'o',
    'ú': 'u',
    'ü': 'u',
    'ñ': 'n',
  };

  String _latinSortKey(String term) => term.toLowerCase().split('').map((char) => _accents[char] ?? char).join();

  /// 태국어 사전 순서에 가깝게: 자음 앞에 쓰는 모음(เ แ โ ใ ไ)은 뒤 자음 자리에서 견주고 성조는 무시한다. 영문 용어는 영어와 같다.
  String _thaiSortKey(String term) => thaiDictionaryKey(_latinSortKey(term));

  /// 영어·스페인어·독일어: 첫 글자(악센트 제거) 알파벳, 숫자는 0-9
  Map<String, List<String>> groupByInitialsLatin(List<String> terms) => _groupByFirstCharacter(terms, _latinSortKey);

  /// 태국어: 첫 자음으로 묶는다. 앞 모음으로 시작하는 용어(예: โหนด)는 뒤 자음(ห) 묶음에 들어간다.
  Map<String, List<String>> groupByInitialsTh(List<String> terms) => _groupByFirstCharacter(terms, _thaiSortKey);

  Map<String, List<String>> _groupByFirstCharacter(List<String> terms, String Function(String) sortKey) {
    final grouped = <String, List<String>>{};
    for (final term in terms) {
      final key = sortKey(term);
      final first = key.isEmpty ? '' : key[0];
      final initial = RegExp(r'[0-9]').hasMatch(first) ? '0-9' : first.toUpperCase();
      (grouped[initial] ??= []).add(term);
    }
    return grouped;
  }

  Map<String, List<String>> groupByInitialsJa(List<String> terms) {
    final Map<String, List<String>> grouped = {};
    for (final term in terms) {
      final initial = getInitialJp(term);
      (grouped[initial] ??= []).add(term);
    }
    return grouped;
  }

  // ===== 아래는 일본어 헬퍼 =====

  bool _isHiragana(int cp) => (cp >= 0x3040 && cp <= 0x309F);
  bool _isKatakana(int cp) => (cp >= 0x30A0 && cp <= 0x30FF);

  // 일본어 헤더: あ/か/さ/た/な/は/ま/や/ら/わ/ん/その他
  String _japaneseHeaderFor(int cp) {
    final String ch = String.fromCharCode(cp);
    final String base = _normalizeKana(ch);

    // 각 행(히라가나/가타카나 + 탁점/반탁점/소형 포함)
    const aSet = 'あぁいぃうぅえぇおぉアイィウゥエェオォ';
    const kSet = 'かがきぎくぐけげこごカガキギクグケゲコゴ';
    const sSet = 'さざしじすずせぜそぞサザシジスズセゼソゾ';
    const tSet = 'ただちぢつづてでとどタダチヂツヅテデトド';
    const nSet = 'なにぬねのナニヌネノ';
    const hSet = 'はばぱひびぴふぶぷへべぺほぼぽハバパヒビピフブプヘベペホボポ';
    const mSet = 'まみむめもマミムメモ';
    const ySet = 'やゃゆゅよょヤャユュヨョ';
    const rSet = 'らりるれろラリルレロ';
    const wSet = 'わゐゑをゎヮワヰヱヲ';
    const nOnly = 'んン';

    if (aSet.contains(base)) return 'あ';
    if (kSet.contains(base)) return 'か';
    if (sSet.contains(base)) return 'さ';
    if (tSet.contains(base)) return 'た';
    if (nSet.contains(base)) return 'な';
    if (hSet.contains(base)) return 'は';
    if (mSet.contains(base)) return 'ま';
    if (ySet.contains(base)) return 'や';
    if (rSet.contains(base)) return 'ら';
    if (wSet.contains(base)) return 'わ';
    if (nOnly.contains(base)) return 'ん';

    return 'その他';
  }

  // 소형 가나를 기본형으로 정규화
  String _normalizeKana(String ch) {
    const Map<String, String> small2normal = {
      'ぁ': 'あ',
      'ぃ': 'い',
      'ぅ': 'う',
      'ぇ': 'え',
      'ぉ': 'お',
      'ゃ': 'や',
      'ゅ': 'ゆ',
      'ょ': 'よ',
      'ゎ': 'わ',
      'ァ': 'ア',
      'ィ': 'イ',
      'ゥ': 'ウ',
      'ェ': 'エ',
      'ォ': 'オ',
      'ャ': 'ヤ',
      'ュ': 'ユ',
      'ョ': 'ヨ',
      'ヮ': 'ワ',
    };
    return small2normal[ch] ?? ch;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: CoconutAppBar.build(
        title: t.glossary,
        context: context,
        onBackPressed: null,
        isBottom: widget.isBottomSheet,
      ),
      body: Padding(
        padding: EdgeInsets.only(left: GlossaryScreen.gutter, right: GlossaryScreen.gutter, top: 20),
        child: Column(
          children: [
            Expanded(
              child: ListView(
                children:
                    groupedTermList.keys.map((initial) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(initial, style: CoconutTypography.body1_16.setColor(colors.primaryText)),
                          Wrap(
                            children:
                                groupedTermList[initial]!.map((term) {
                                  return Padding(
                                    padding: const EdgeInsets.all(4.0),
                                    child: GestureDetector(
                                      onTap: () => _showBottomSheet(term: term),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(32),
                                          color: colors.surfaceMuted,
                                        ),
                                        child: Text(
                                          term,
                                          style: CoconutTypography.body2_14.setColor(colors.secondaryText),
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                          ),
                          const SizedBox(height: 20),
                        ],
                      );
                    }).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showBottomSheet({required String term}) {
    var details = termDetails[term];

    CommonBottomSheets.showDraggableScrollableSheet(
      useSafeArea: true,
      isScrollControlled: true,
      enableDrag: true,
      backgroundColor: context.coconutColors.surfaceBottomSheet,
      context: context,
      screenName: AnalyticsScreenNames.walletHomeGlossaryTermDetailSheet,
      child:
          details != null
              ? LayoutBuilder(
                builder: (context, constraints) {
                  return ConstrainedBox(
                    constraints: BoxConstraints(minHeight: MediaQuery.of(context).size.height * 0.8),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 제목
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 36, 16, 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  term,
                                  style: CoconutTypography.heading4_18.setColor(context.coconutColors.primaryText),
                                ),
                                Text(
                                  '${details['en']}',
                                  style: CoconutTypography.body2_14.setColor(context.coconutColors.secondaryText),
                                ),
                              ],
                            ),
                          ),

                          Expanded(
                            child: Container(
                              padding: EdgeInsets.fromLTRB(16, 32, 16, 32 + MediaQuery.paddingOf(context).bottom),
                              decoration: BoxDecoration(
                                color: context.coconutColors.background,
                                borderRadius: const BorderRadius.only(
                                  topLeft: Radius.circular(24),
                                  topRight: Radius.circular(24),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${details['content']}',
                                    style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText),
                                  ),
                                  const SizedBox(height: 32),
                                  Text(
                                    t.glossary_bottom_sheet.synonym,
                                    style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText),
                                  ),
                                  const SizedBox(height: 8),
                                  if (details['synonym'] != null) ...[
                                    Wrap(
                                      spacing: 8.0,
                                      runSpacing: 8.0,
                                      children:
                                          details['synonym'].map<Widget>((text) => Keyword(keyword: text)).toList(),
                                    ),
                                    const SizedBox(height: 32),
                                    Text(
                                      t.glossary_bottom_sheet.related,
                                      style: CoconutTypography.body2_14_Bold.setColor(
                                        context.coconutColors.primaryText,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    if (details['related'] != null) ...[
                                      Wrap(
                                        spacing: 8.0,
                                        runSpacing: 8.0,
                                        children:
                                            details['related'].map<Widget>((text) => Keyword(keyword: text)).toList(),
                                      ),
                                    ],
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              )
              : Center(child: Text('No details available for $term')),
    );
  }
}

class AskCard extends StatelessWidget {
  final String imagePath;
  final String title;
  final Color backgroundColor;
  final double gutter;
  final String url;
  final bool externalBrowser;

  const AskCard({
    super.key,
    required this.imagePath,
    required this.title,
    required this.backgroundColor,
    required this.gutter,
    required this.url,
    this.externalBrowser = false,
  });

  Future<void> _launchURL() async {
    final Uri url = Uri.parse(this.url);
    if (!await launchUrl(url, mode: externalBrowser ? LaunchMode.externalApplication : LaunchMode.platformDefault)) {
      throw 'Could not launch $url';
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _launchURL,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), color: backgroundColor),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                margin: const EdgeInsets.only(bottom: 4),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: Colors.white38),
                child: Image.asset(imagePath, width: 28, height: 28),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(title, style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.background)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class Keyword extends StatelessWidget {
  final String keyword;

  const Keyword({super.key, required this.keyword});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(100),
        color: context.coconutColors.glossaryKeywordBackground,
      ),
      child: Text(keyword, style: CoconutTypography.body3_12.setColor(context.coconutColors.glossaryKeywordText)),
    );
  }
}
