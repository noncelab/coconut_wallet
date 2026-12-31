import 'dart:typed_data' show Uint8List;
import 'package:coconut_wallet/providers/utxo_tag_provider.dart' show UtxoTagProvider;
import 'package:coconut_wallet/model/utxo/utxo_tag.dart' show UtxoTag;
import 'package:coconut_wallet/providers/wallet_provider.dart' show WalletProvider;
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart' show UtxoSummaryAssumptions;
import 'package:coconut_wallet/utils/suspicious_transaction_util.dart' show SuspiciousTransactionUtil;
import 'package:coconut_design_system/coconut_design_system.dart'
    show CoconutButton, CoconutSegmentedControl, CoconutTypography, CoconutToast;
import 'package:coconut_wallet/design_system/theme/coconut_theme_extension.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/utils/dashed_border_painter.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:file_picker/file_picker.dart';
import 'package:coconut_wallet/services/home/hodl_export.dart';
import 'package:coconut_wallet/model/feature/feature_navigation_target.dart';
import 'package:coconut_wallet/screens/settings/app_settings/app_settings_screen.dart';
import 'dart:convert';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/cupertino.dart' show CupertinoThemeData;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException, rootBundle;
import 'package:coconut_wallet/services/home/hodl_monthly_report.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/wallet_appearance.dart';
import 'package:coconut_wallet/widgets/features/wallet/card/wallet_card.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/hodl_ledger.dart';
import 'goal_amount_screen.dart';
import 'hodl_motion.dart';
import 'package:coconut_wallet/services/home/hodl_history.dart';
import 'hodl_press.dart';
import 'hodl_plot.dart';

part 'hodl_c_board.dart';
part 'hodl_c_ui.dart';
part 'hodl_c_place.dart';
part 'hodl_c_month.dart';
part 'hodl_c_pdf.dart';
part 'hodl_c_market.dart';
part 'hodl_c_goal.dart';
part 'hodl_c_balance.dart';
part 'hodl_c_health.dart';
part 'hodl_c_pockets.dart';
part 'hodl_widget_home.dart';
part 'hodl_phone_preview.dart';
part 'hodl_board_panels.dart';
part 'hodl_wallet_picker.dart';
part 'hodl_transactions.dart';
part 'hodl_health.dart';
part 'hodl_goal.dart';
part 'hodl_flow.dart';
part 'hodl_market.dart';
part 'hodl_report.dart';
part 'hodl_plus.dart';
part 'hodl_pockets.dart';
part 'hodl_calendar.dart';
part 'hodl_distribution.dart';
part 'hodl_board_cards.dart';

const _lime = Color(0xffdeff58),
    _muted = Color(0xffb2b1b9),
    _bg = Color(0xff141318),
    _panel = Color(0xff242428),
    _gold = Color(0xffffc16c);

enum _Page {
  board,
  health,
  pockets,
  calendar,
  report,
  market,
  flow,
  edit,
  news,
  distribution,
  goal,
  home,
  oneWallet,
  widgets,
  analysis,
  plan,
  transactions,
  review,
  backups,
  checkLog,
  place,
}

List<String> get _titles => [
  t.feature_registry.hodl_insights,
  t.hodl_board.metrics.wallet_health,
  t.hodl_board.pocket_title,
  t.hodl_board.calendar_title,
  t.hodl_board.panels.monthly_report,
  t.hodl_board.panels.market_deposits,
  t.hodl_board.month_flow,
  t.hodl_board.edit_board,
  t.hodl_board.news,
  t.hodl_board.distribution,
  t.hodl_board.goal_title,
  t.hodl_board.home,
  t.hodl_board.wallet_detail,
  t.hodl_board.widgets,
  t.hodl_board.panels.value_change,
  t.hodl_board.panels.savings_plan,
  t.hodl_board.transactions,
  t.hodl_board.detail.review_sent,
  t.hodl_board.health.backup,
  t.hodl_board.health.log,
  t.hodl_c.place,
];

// The app shell uses default English material delegates, even when Slang has a different locale.
Widget _localized(BuildContext context, Widget child) => Localizations.override(
  context: context,
  locale: LocaleSettings.currentLocale.flutterLocale,
  delegates: GlobalMaterialLocalizations.delegates,
  child: child,
);

class HodlBoard extends StatelessWidget {
  final VoidCallback settings;
  final VoidCallback classic;
  final bool directBoard;
  const HodlBoard({super.key, required this.settings, required this.classic}) : directBoard = false;
  const HodlBoard.c({super.key, required this.settings, required this.classic}) : directBoard = true;
  @override
  Widget build(BuildContext context) {
    if (directBoard) {
      final base = Theme.of(context);
      final palette = _CColors(base.brightness == Brightness.dark);
      final cursor = base.extension<CoconutThemeExtension>()?.colors.primaryText ?? palette.ink;
      return _localized(
        context,
        Theme(
          data: base.copyWith(
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            colorScheme: base.colorScheme.copyWith(primary: palette.accent),
            textSelectionTheme: TextSelectionThemeData(
              cursorColor: cursor,
              selectionColor: cursor.withValues(alpha: .24),
              selectionHandleColor: cursor,
            ),
            cupertinoOverrideTheme: CupertinoThemeData(selectionHandleColor: cursor),
          ),
          child: _BoardContent(settings: settings, classic: classic, directBoard: true),
        ),
      );
    }
    final theme = CoconutThemeExtension.dark();
    final cursor = theme.colors.primaryText;
    return _localized(
      context,
      Theme(
        data: ThemeData.dark().copyWith(
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          extensions: [theme],
          textSelectionTheme: TextSelectionThemeData(selectionHandleColor: cursor),
          cupertinoOverrideTheme: CupertinoThemeData(selectionHandleColor: cursor),
          colorScheme: const ColorScheme.dark(primary: _lime),
          textTheme: Theme.of(context).textTheme.apply(bodyColor: Colors.white, displayColor: Colors.white),
        ),
        child: DefaultSelectionStyle(
          cursorColor: cursor,
          selectionColor: cursor.withValues(alpha: .28),
          child: _BoardContent(settings: settings, classic: classic),
        ),
      ),
    );
  }
}

class _BoardContent extends StatefulWidget {
  const _BoardContent({required this.settings, required this.classic, this.directBoard = false});
  final bool directBoard;
  final VoidCallback settings;
  final VoidCallback classic;
  @override
  State<_BoardContent> createState() => _BoardState();
}

class _BoardState extends State<_BoardContent> {
  NumberFormat get fmt => NumberFormat.decimalPattern(LocaleSettings.currentLocale.languageCode);
  static const _flushTop = {
    _Page.report,
    _Page.flow,
    _Page.market,
    _Page.goal,
    _Page.transactions,
    _Page.pockets,
    _Page.health,
    _Page.distribution,
    _Page.calendar,
  };
  late final pages = [widget.directBoard ? _Page.board : _Page.home];
  final cHealthKey = GlobalKey();
  int cPeriod = 1;
  bool cOldestFirst = false, cScoreFirst = false;
  final cSelfChecks = <int>{};
  int cOrder = 0;
  int cFilter = 0;
  int cLimit = 30;
  void cUpdate(VoidCallback change) => setState(change);
  void cPockets() => go(_Page.pockets);
  final scrollBuckets = [PageStorageBucket()];
  int homeWidget = 0;
  bool chartExpanded = false, plusPreview = false, byType = false;
  List<int>? previousSelection;
  late String draftName;
  late int draftLayout, draftWidget;
  late List<int> draftQuick;
  _Page get page => pages.last;
  late HodlInsightsViewModel vm;
  late List<WalletItemBase> wallets;
  List<ActivityEntry> history = [];
  Set<String> external = {};
  List<ActivityEntry> allEntries = [];
  String selection = '';
  Map<int, Object> _sources = {};
  Map<int, String> _names = {};
  late DateTime today, month;
  late HodlLedger ledger;
  late int closing, days;
  late List<int> prices;
  SharedPreferences? prefs;
  bool hidden = true, fiat = false;
  bool displayBtc = false;
  bool _printingReport = false;

  Future<void> setDisplayUnit(bool btc) async {
    if (displayBtc == btc) return;
    final saved = await prefs?.setBool('${key}displayBtc', btc);
    if (mounted && saved == true) setState(() => displayBtc = btc);
  }

  static const _defaultLayout = 1; // 꾸준히 모으기
  int layout = _defaultLayout, period = 1, offset = 0;
  int marketMode = 0;
  bool marketUsd = false;
  DateTime? marketSelected;
  void updateMarket(VoidCallback change) => setState(change);

  final _pocketFilters = _PocketFilters();
  void changePockets(VoidCallback mutate) => setState(mutate);
  String? reviewKey;
  void openReview(ActivityEntry e) {
    reviewKey = id(e);
    go(_Page.review);
  }

  int? day;
  void selectCalendar({int? selectedDay, int? monthOffset}) => setState(() {
    day = selectedDay;
    offset = monthOffset ?? offset;
  });
  int lastVisit = 0;
  final flags = <String, String>{};
  List<String> get layouts => [t.hodl_board.overview, t.hodl_board.steady, t.hodl_board.hold];
  static const key = 'hodl.board.v1.';
  String hash(String id) => sha256.convert(utf8.encode(id)).toString();
  String id(ActivityEntry e) => hash('${e.walletId}:${e.tx.transactionHash}');
  @override
  void initState() {
    super.initState();
    final pref = context.read<PreferenceProvider?>();
    hidden = pref?.isBalanceHidden == true || pref?.isFakeBalanceActive == true;
    load();
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      prefs = p;
      displayBtc = widget.directBoard || (p.getBool('${key}displayBtc') ?? false);
      if (widget.directBoard) {
        cOrder = (p.getInt('${key}c.order') ?? 0).clamp(0, 2);
        cScoreFirst = p.getBool('${key}c.scoreFirst') ?? false;
      }
      layout = (p.getInt('${key}layout') ?? _defaultLayout).clamp(0, 2);
      homeWidget = (p.getInt('${key}homeWidget') ?? 0).clamp(0, 3);
      nickname = p.getString('${key}nickname') ?? '';
      final saved =
          p
              .getStringList('${key}shortcuts')
              ?.map(int.tryParse)
              .whereType<int>()
              .where((i) => i >= 0 && i < choices.length)
              .toSet();
      if (saved != null && saved.length == 4) selected = saved.toList();
      lastVisit = p.getInt('${key}visit') ?? 0;
      hidden = hidden || (p.getBool('${key}hidden') ?? false);
      for (final s in p.getStringList('${key}marks') ?? <String>[]) {
        final pair = s.split(':');
        if (pair.length == 2) flags[pair.first] = pair.last;
      }
    });
    await p.setInt('${key}visit', DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> reviewTransfer(String k, String next) async {
    if (flags[k] == next) return;
    if (flags[k] == 'unknown') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder:
            (ctx) => AlertDialog(
              title: Text(t.hodl_board.detail.confirm_sent),
              content: Text(t.hodl_board.detail.remove_warning),
              actions: [
                action(t.hodl_board.cancel, () => Navigator.pop(ctx, false)),
                action(t.hodl_board.detail.i_sent_it, () => Navigator.pop(ctx, true)),
              ],
            ),
      );
      if (!mounted || confirmed != true) return;
    }
    mark(k, next);
  }

  void selfCheck() {
    final items = [
      t.hodl_board.detail.address_reuse,
      t.hodl_board.detail.device_lost,
      t.hodl_board.detail.phrase_online,
    ];
    final selected = <int>{};
    showDialog<void>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, refresh) => AlertDialog(
                  title: Text(t.hodl_board.self_check),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(t.hodl_board.detail.self_note),
                        for (int i = 0; i < items.length; i++)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(items[i]),
                            value: selected.contains(i),
                            onChanged:
                                (v) => refresh(() {
                                  if (v == true) {
                                    selected.add(i);
                                  } else {
                                    selected.remove(i);
                                  }
                                }),
                          ),
                        if (selected.contains(0)) Text(t.hodl_board.detail.address_note),
                        if (selected.contains(1) || selected.contains(2)) Text(t.hodl_board.detail.recovery_note),
                      ],
                    ),
                  ),
                  actions: [action(t.hodl_board.panels.close, () => Navigator.pop(ctx))],
                ),
          ),
    );
  }

  void mark(String k, String v) {
    setState(() {
      if (flags[k] == v) {
        flags.remove(k);
      } else {
        flags[k] = v;
      }
    });
    prefs?.setStringList('${key}marks', flags.entries.map((e) => '${e.key}:${e.value}').toList());
  }

  void openBoard() {
    if (vm.walletIds != null) vm.setWalletIds(null);
    go(_Page.board);
  }

  void openWallet(WalletItemBase wallet) {
    vm.setWalletIds([wallet.id]);
    period = 1;
    go(_Page.board);
  }

  void inspectWallet(WalletItemBase wallet) {
    previousSelection = vm.walletIds;
    vm.setWalletIds([wallet.id]);
    go(_Page.oneWallet);
  }

  void applyWallets(List<int> ids) {
    final valid = vm.data.wallets.map((w) => w.id).where(ids.contains).toList();
    if (valid.isEmpty) return;
    if (page == _Page.oneWallet && valid.length != 1) back();
    vm.setWalletIds(valid.length == vm.data.wallets.length ? null : valid);
    setState(() {
      day = null;
      marketSelected = null;
    });
  }

  void selectDistribution(int value) => setState(() => byType = value == 1);
  void togglePreview() => setState(() => plusPreview = !plusPreview);
  void returnToBoard() {
    if (!pages.contains(_Page.board)) {
      returnHome();
      openBoard();
      return;
    }
    while (page != _Page.board) {
      back();
    }
  }

  void returnHome() {
    if (vm.walletIds != null) vm.setWalletIds(null);
    setState(() {
      pages.removeRange(1, pages.length);
      scrollBuckets.removeRange(1, scrollBuckets.length);
      previousSelection = null;
      day = null;
      offset = 0;
    });
  }

  void openTransactions() => go(_Page.transactions);
  void selectPeriod(int index) => setState(() {
    period = index;
    marketSelected = null;
  });

  Future<void> openPlus(_Page dest) async {
    if (await allowPreview(_titles[dest.index]) && mounted) go(dest);
  }

  void go(_Page p) {
    if (p == page) return;
    if (page == _Page.home && p != _Page.board && vm.walletIds != null) vm.setWalletIds(null);
    if (p == _Page.edit) {
      draftLayout = widget.directBoard ? cOrder : layout;
      draftWidget = widget.directBoard ? (cScoreFirst ? 1 : 0) : homeWidget;
      draftQuick = [...selected];
      draftName = nickname;
    }
    setState(() {
      if (p == _Page.market) marketSelected = null;
      if (p == _Page.pockets) _pocketFilters.reset();
      if (widget.directBoard && p == _Page.calendar) {
        cFilter = 0;
        cLimit = 30;
      }
      if (p == _Page.distribution) byType = false;
      if (p == _Page.board) chartExpanded = false;
      if (p == _Page.news) dismissed = true;
      final keepOffset = widget.directBoard && page == _Page.report && p == _Page.calendar;
      pages.add(p);
      scrollBuckets.add(PageStorageBucket());
      day = null;
      if (!keepOffset) offset = 0;
    });
  }

  void back() {
    if (pages.length < 2) return;
    setState(() {
      if (page == _Page.oneWallet) {
        final restored = previousSelection?.where((id) => vm.data.wallets.any((w) => w.id == id)).toList();
        vm.setWalletIds(restored?.isEmpty == true ? null : restored);
        previousSelection = null;
      }
      pages.removeLast();
      scrollBuckets.removeLast();
      if (page == _Page.home && vm.walletIds != null) vm.setWalletIds(null);
      day = null;
      if (!widget.directBoard || page != _Page.report) offset = 0;
    });
  }

  void saveBoard() {
    final p = prefs!;
    layout = draftLayout;
    nickname = draftName.trim();
    homeWidget = draftWidget;
    selected = [...draftQuick];
    chartExpanded = false;
    p.setString('${key}nickname', nickname);
    p.setInt('${key}layout', layout);
    p.setInt('${key}homeWidget', homeWidget);
    p.setStringList('${key}shortcuts', selected.map((i) => '$i').toList());
    // A new layout should open at the top even if editing started in the footer.
    scrollBuckets[scrollBuckets.length - 2] = PageStorageBucket();
    back();
  }

  void prepare() {
    final data = vm.data;
    final ids = page == _Page.home || page == _Page.widgets ? null : vm.walletIds;
    wallets = data.wallets.where((w) => ids?.contains(w.id) ?? true).toList();
    if (wallets.isEmpty) wallets = data.wallets;
    final now = data.now.toLocal();
    today = DateUtils.dateOnly(now);
    month = DateTime(now.year, now.month - offset);
    final end = offset == 0 ? DateTime(now.year, now.month, now.day + 1) : DateTime(month.year, month.month + 1);
    final range = const {_Page.board, _Page.market, _Page.analysis, _Page.oneWallet, _Page.transactions}.contains(page);
    final start =
        range && period != 1 ? DateTime(today.year, today.month, today.day + 1 - [7, 0, 90, 365][period]) : month;
    days =
        DateTime.utc(end.year, end.month, end.day).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
    closing = wallets.fold<int>(0, (n, w) => n + data.confirmedBalanceOf(w.id));
    final selectedIds = wallets.map((w) => w.id).join(',');
    final records = {for (final w in data.wallets) w.id: data.transactionRecordsOf(w.id)};
    if (selection != selectedIds ||
        _sources.length != records.length ||
        data.wallets.any((w) => !identical(_sources[w.id], records[w.id]) || _names[w.id] != w.name)) {
      selection = selectedIds;
      allEntries = ActivityDetailMath.entries(
        wallets: [for (final w in data.wallets) (id: w.id, name: w.name)],
        records: records,
        start: DateTime(2009),
        end: now,
      );
      external =
          allEntries
              .where((e) => e.kind == ActivityKind.received && !e.isPending)
              .map((e) => e.tx.transactionHash)
              .toSet();
      _sources = records;
      _names = {for (final w in data.wallets) w.id: w.name};
      history =
          wallets.length == data.wallets.length
              ? allEntries
              : ActivityDetailMath.entries(
                wallets: [for (final w in wallets) (id: w.id, name: w.name)],
                records: records,
                start: DateTime(2009),
                end: now,
              );
    }
    ledger = HodlLedger(history, start, end, closing);
    prices =
        !fiat &&
                page != _Page.market &&
                page != _Page.report &&
                page != _Page.analysis &&
                page != _Page.transactions &&
                page != _Page.calendar &&
                page != _Page.board
            ? []
            : data.dailyPrices(FiatCode.KRW, days: 800) ?? [];
  }

  int? price(DateTime date) {
    final d =
        DateTime.utc(
          today.year,
          today.month,
          today.day,
        ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
    if (d == 0) return vm.data.priceOf(FiatCode.KRW);
    return d < 0 || d >= prices.length ? null : prices[prices.length - 1 - d];
  }

  String get coinUnit => displayBtc ? 'BTC' : 'sats';

  String coinNumber(int sats) {
    if (!displayBtc) return fmt.format(sats);
    // Keep the last satoshi exact even near the supply limit.
    final whole = sats.abs() ~/ 100000000;
    final digits = (sats.abs() % 100000000).toString().padLeft(8, '0').replaceFirst(RegExp(r'0+$'), '');
    final fraction = digits.isEmpty ? '' : '${fmt.symbols.DECIMAL_SEP}$digits';
    return '${sats < 0 ? '-' : ''}$whole$fraction';
  }

  String amount(int n, {String? unit}) {
    if (hidden) return '••••••';
    return unit == null ? '${coinNumber(n)} $coinUnit' : '${fmt.format(n)}$unit';
  }

  Widget text(String value, {double size = 14, Color color = Colors.white, bool bold = false}) => Text(
    value,
    style: CoconutTypography.body2_14.copyWith(
      fontSize: size,
      color: color,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
      height: 1.35,
    ),
  );
  Widget count(int n, {double size = 28, String? unit, Color color = Colors.white}) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child:
        hidden
            ? text('••••••', size: size)
            : HodlCount(value: n, builder: (v) => text(amount(v, unit: unit), size: size, color: color, bold: true)),
  );
  Widget row(String label, String value, {Color color = Colors.white, VoidCallback? tap}) => HodlPress(
    onTap: tap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: text(label, color: _muted)),
          if (value.isNotEmpty) ...[
            const SizedBox(width: 8),
            Expanded(child: Align(alignment: Alignment.centerRight, child: text(value, bold: true, color: color))),
          ],
          if (tap != null) const Icon(Icons.chevron_right, color: _muted, size: 18),
        ],
      ),
    ),
  );
  Widget card(List<Widget> children, {VoidCallback? tap, Color color = _panel}) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: HodlPress(
      onTap: tap,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ),
    ),
  );
  Widget title(String s) => Padding(padding: const EdgeInsets.only(bottom: 8), child: text(s, size: 18, bold: true));
  Widget bar(double value) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0.0, end: value.clamp(0.0, 1.0)),
    duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 900),
    curve: Curves.easeOutCubic,
    builder:
        (_, v, _) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: LinearProgressIndicator(
            value: v,
            minHeight: 8,
            color: _lime,
            backgroundColor: Colors.white12,
            borderRadius: BorderRadius.circular(8),
          ),
        ),
  );
  final palette = CoconutThemeExtension.dark().colors;
  bool dismissed = false;

  Widget editButton({String? label}) => HodlPress(
    onTap: () => go(_Page.edit),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(color: const Color(0xff2a2b2e), borderRadius: BorderRadius.circular(40)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.tune_rounded, size: 16, color: Color(0xffc2c2c8)),
          const SizedBox(width: 4),
          Flexible(child: text(label ?? t.hodl_board.edit_board, size: 12, color: const Color(0xffc2c2c8), bold: true)),
        ],
      ),
    ),
  );

  Widget boardSegments(String id, List<String> names, int selected, ValueChanged<int> choose, {double? firstFraction}) {
    assert(firstFraction == null || (names.length == 2 && firstFraction > 0 && firstFraction < 1));
    final widths =
        firstFraction == null ? List.filled(names.length, 1 / names.length) : [firstFraction, 1 - firstFraction];
    final duration = Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 220);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0xff141318), borderRadius: BorderRadius.circular(13)),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              duration: duration,
              curve: Curves.easeInOutCubic,
              alignment: AlignmentDirectional(2 * selected / (names.length - 1) - 1, 0),
              child: FractionallySizedBox(
                widthFactor: widths[selected],
                heightFactor: 1,
                child: DecoratedBox(
                  key: ValueKey('$id-thumb'),
                  decoration: BoxDecoration(color: const Color(0xfff9f9fc), borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (int i = 0; i < names.length; i++)
                Expanded(
                  flex: (1000 * widths[i]).round(),
                  child: Semantics(
                    selected: i == selected,
                    child: HodlPress(
                      onTap: () => choose(i),
                      child: Container(
                        key: ValueKey('$id-${names[i]}'),
                        constraints: const BoxConstraints(minHeight: 35),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: AnimatedDefaultTextStyle(
                          duration: duration,
                          style: CoconutTypography.body2_14_Bold.copyWith(
                            fontSize: 13,
                            color: selected == i ? const Color(0xff141318) : const Color(0xffa7a7af),
                          ),
                          child: FittedBox(fit: BoxFit.scaleDown, child: Text(names[i])),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget layoutIcon(int index) {
    const grey = Color(0xff66676d), dark = Color(0xff54545a);
    Widget tile(Color color) =>
        Expanded(child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))));
    return Container(
      width: 44,
      height: 50,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: const Color(0xff151518), borderRadius: BorderRadius.circular(10)),
      child: Column(
        spacing: 3,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tile(const [Color(0xffcdea64), dark, grey][index]),
          Expanded(
            child: Row(
              spacing: 3,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tile(index == 2 ? const Color(0xff89caec) : grey),
                tile(index == 2 ? const Color(0xffbf93ff) : grey),
              ],
            ),
          ),
          tile(const [grey, Color(0xffebb178), dark][index]),
        ],
      ),
    );
  }

  Widget editAction(String label, VoidCallback? tap, {bool primary = false}) => HodlPress(
    onTap: tap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 52),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: primary ? (tap == null ? Colors.white12 : _lime) : Colors.transparent,
        borderRadius: BorderRadius.circular(15),
      ),
      child: text(label, bold: true, color: primary && tap != null ? const Color(0xff151515) : _muted),
    ),
  );

  Widget action(String label, VoidCallback? tap) => HodlPress(
    onTap: tap,
    child: IgnorePointer(
      child: CoconutButton(
        text: label,
        isActive: tap != null,
        onPressed: tap ?? () {},
        brightness: Brightness.dark,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        textStyle: CoconutTypography.body3_12_Bold,
        backgroundColor: palette.homeSurface,
        foregroundColor: palette.primaryText,
      ),
    ),
  );
  Widget tabs(List<String> names, int current, ValueChanged<int> choose) => CoconutSegmentedControl(
    selectedColor: palette.segmentedControlSelected,
    segmentedControlContainerColor: palette.segmentedControlBackground,
    selectedTextColor: palette.segmentedControlSelectedText,
    unselectedTextColor: palette.segmentedControlUnselectedText,
    isSelected: [for (int i = 0; i < names.length; i++) i == current],
    onPressed: choose,
    showAnimation: !MediaQuery.disableAnimationsOf(context),
    labelPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
    children: [for (final name in names) FittedBox(fit: BoxFit.scaleDown, child: Text(name))],
  );
  String get scope =>
      wallets.length == vm.data.wallets.length
          ? t.hodl_board.metrics.all_wallets
          : wallets.length == 1
          ? wallets.first.name
          : t.hodl_board.metrics.wallet_count(count: wallets.length);
  List<String> get periods => [
    t.hodl_board.metrics.week,
    t.hodl_board.metrics.this_month,
    t.hodl_board.metrics.three_months,
    t.hodl_board.metrics.year,
  ];
  Widget periodButtons({bool compact = false}) {
    final names = periods;
    final active = compact ? const Color(0xff393a3e) : const Color(0xff313135);
    return Row(
      spacing: 4,
      children: [
        for (final (index, name) in names.indexed)
          Expanded(
            child: Semantics(
              selected: period == index,
              child: HodlPress(
                key: ValueKey('hodl-period-$index'),
                onTap: () => selectPeriod(index),
                child: Container(
                  constraints: BoxConstraints(minHeight: compact ? 32 : 34),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: period == index ? active : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: text(
                      name,
                      size: compact ? 12 : 13,
                      bold: period == index,
                      color: period == index ? Colors.white : const Color(0xffa7a7af),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget balance() {
    final p = fiat ? price(today) : null;
    final compact = page == _Page.board && layout != 0 && !chartExpanded && !fiat;
    final startPrice = fiat ? price(ledger.start.subtract(const Duration(hours: 1))) : null;
    final diff =
        fiat
            ? (startPrice == null || p == null ? null : ((closing * p - ledger.opening * startPrice) / 1e8).round())
            : ledger.net;
    final points = compact ? <int>[] : ledger.series(days);
    final chart = <int>[];
    for (int i = 0; i < points.length; i++) {
      final rate = fiat ? price(DateTime(ledger.start.year, ledger.start.month, ledger.start.day + i)) : null;
      if (fiat && rate == null) {
        chart.clear();
        break;
      }
      chart.add(fiat ? (points[i] * rate! / 1e8).round() : points[i]);
    }
    return card([
      Row(
        children: [
          Expanded(child: walletPickerButton()),
          SizedBox(
            width: 128,
            child: tabs(
              [t.hodl_board.metrics.amount, t.hodl_board.metrics.krw],
              fiat ? 1 : 0,
              (i) => setState(() => fiat = i == 1),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (fiat && p == null)
        text(t.hodl_board.metrics.price_error)
      else
        HodlCount(
          value: fiat ? (closing * p! / 1e8).round() : closing,
          builder:
              (value) => FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      fiat ? fmt.format(value) : coinNumber(value),
                      style: CoconutTypography.heading3_21_NumberBold.copyWith(fontSize: 32, color: Colors.white),
                    ),
                    const SizedBox(width: 8),
                    text(fiat ? t.hodl_board.metrics.currency : coinUnit, color: _muted, bold: true),
                  ],
                ),
              ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    text(periods[period], color: _muted, size: 12),
                    const SizedBox(width: 8),
                    text(
                      diff == null
                          ? t.hodl_board.metrics.no_price
                          : '${diff > 0 ? "+" : ""}${amount(diff, unit: fiat ? t.hodl_board.metrics.krw_suffix : null)}',
                      color: diff != null && diff < 0 ? const Color(0xff88cfff) : _lime,
                      bold: true,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .34),
              child: HodlPress(
                onTap: fiat ? () => openPlus(_Page.analysis) : openTransactions,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      text(
                        fiat ? t.hodl_board.metrics.analysis : t.hodl_board.transactions,
                        size: 12,
                        color: _muted,
                        bold: true,
                      ),
                      const Icon(Icons.chevron_right, size: 16, color: _muted),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      if (compact)
        HodlPress(
          onTap: () => setState(() => chartExpanded = true),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.show_chart, size: 16),
                const SizedBox(width: 8),
                Flexible(child: text(t.hodl_board.metrics.show_chart, size: 12, color: _muted)),
                const Icon(Icons.expand_more, size: 16),
              ],
            ),
          ),
        )
      else ...[
        if (chart.isNotEmpty)
          HodlPlot(key: ValueKey(selection), values: chart, start: ledger.start, fiat: fiat, formatCoin: amount)
        else
          text(t.hodl_board.metrics.incomplete_prices, color: _muted),
        periodButtons(compact: true),
      ],
      if (vm.walletIds == null && wallets.length == vm.data.wallets.length && vm.balance != closing)
        row(t.hodl_board.metrics.pending_change, amount(vm.balance - closing)),
    ]);
  }

  Iterable<ActivityEntry> get outgoing => allEntries.where((e) => e.kind == ActivityKind.sent);
  bool get locked => context.watch<AuthProvider?>()?.isAuthEnabled ?? false;
  bool verified(WalletItemBase w) =>
      w.hotWalletMetadata?.backupVerified ??
      (flags[hash(w.descriptor)] == 'checked' &&
          (w.walletType != WalletType.multiSignature || flags[hash('config:${w.descriptor}')] == 'checked'));
  ({int ok, int flagged, bool reviewed, int done, int total}) get healthStatus {
    final ok = vm.data.wallets.where(verified).length;
    final flagged = outgoing.where((e) => flags[id(e)] == 'unknown').length;
    final reviewed =
        outgoing.isNotEmpty && flags[id(outgoing.first)] == 'known' && !outgoing.any((e) => flags[id(e)] == 'unknown');
    final done = ok + (locked ? 1 : 0) + (reviewed ? 1 : 0);
    final total = vm.data.wallets.length + 1 + (outgoing.isEmpty ? 0 : 1);
    return (ok: ok, flagged: flagged, reviewed: reviewed, done: done, total: total);
  }

  Widget health() {
    final (:ok, :flagged, :reviewed, :done, :total) = healthStatus;
    Widget status(IconData icon, String name, int checked, int n) => Expanded(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          children: [
            Icon(icon, color: _gold, size: 14),
            const SizedBox(width: 4),
            text(name, size: 12),
            const SizedBox(width: 4),
            text('$checked/$n', size: 12, color: _gold, bold: true),
          ],
        ),
      ),
    );
    return card(
      [
        Row(
          children: [
            const Icon(Icons.shield_outlined, color: _gold, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: text(t.hodl_board.metrics.wallet_health, color: _gold, bold: true),
                ),
              ),
            ),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: text(t.hodl_board.metrics.all_count(count: vm.data.wallets.length), size: 12, color: _muted),
              ),
            ),
            const Icon(Icons.chevron_right, size: 16, color: _muted),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  text(
                    flagged > 0
                        ? t.hodl_board.metrics.flagged(count: flagged)
                        : done == total
                        ? t.hodl_board.metrics.checked
                        : t.hodl_board.metrics.to_review(count: total - done),
                    size: 20,
                    bold: true,
                  ),
                  text(t.hodl_board.metrics.completed(total: total, done: done), size: 12, color: _muted),
                ],
              ),
            ),
            SizedBox.square(
              dimension: 52,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.0, end: done / total),
                      duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 900),
                      curve: Curves.easeOutCubic,
                      builder:
                          (_, v, _) => CircularProgressIndicator(
                            value: v,
                            color: _gold,
                            backgroundColor: Colors.white12,
                            strokeWidth: 5,
                          ),
                    ),
                  ),
                  text('$done/$total', color: _gold, bold: true),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(24)),
          child: Row(
            children: [
              status(Icons.manage_search, t.hodl_board.metrics.tx, reviewed ? 1 : 0, outgoing.isEmpty ? 0 : 1),
              status(Icons.copy_outlined, t.hodl_board.metrics.backup, ok, vm.data.wallets.length),
              status(Icons.lock_outline, t.hodl_board.metrics.lock, locked ? 1 : 0, 1),
            ],
          ),
        ),
      ],
      color: flagged > 0 ? const Color(0xff582b33) : const Color(0xff2a2624),
      tap: () => go(_Page.health),
    );
  }

  Widget transaction(ActivityEntry e) {
    final kind = switch (e.kind) {
      ActivityKind.sent => t.hodl_board.metrics.send,
      ActivityKind.received => t.hodl_board.metrics.receive,
      ActivityKind.internalTransfer => t.hodl_board.metrics.transfer,
      ActivityKind.organized => t.hodl_board.metrics.consolidate,
    };
    return row(
      '${DateFormat(t.hodl_board.metrics.short_date_pattern, 'en_US').format(e.time)} · ${e.walletName}\n$kind${e.isPending ? " · ${t.hodl_board.metrics.pending}" : ""}',
      amount(HodlLedger.delta(e)),
      tap:
          () => Navigator.pushNamed(
            context,
            AppRouteNames.transactionDetail,
            arguments: TransactionDetailRouteArgs(id: e.walletId, txHash: e.tx.transactionHash),
          ),
    );
  }

  String scopeKeyFor(Iterable<WalletItemBase> selected) =>
      hash((selected.map((w) => hash(w.descriptor)).toList()..sort()).join(','));
  String get scopeKey => scopeKeyFor(wallets);
  void refreshGoal() => setState(() {});
  String get goalKey => '${key}target.$scopeKey';
  HomeSavingsGoal? get target {
    final n =
        prefs?.getInt(goalKey) ??
        (page == _Page.widgets && vm.walletIds != null ? vm.data.savingsGoal() : vm.goal)?.target;
    return n == null || n <= 0 ? null : HomeSavingsGoal(balance: closing, target: n);
  }

  Widget plan(HomeSavingsGoal g) {
    final storageKey = '${key}deadline.$scopeKey';
    final deadline = DateTime.fromMillisecondsSinceEpoch(
      prefs?.getInt(storageKey) ?? today.add(const Duration(days: 112)).millisecondsSinceEpoch,
    );
    final weeks = (deadline.difference(today).inDays / 7).ceil();
    final start = DateTime(today.year, today.month, today.day - today.weekday % 7);
    final week = HodlLedger(history, start, DateTime(start.year, start.month, start.day + 7), closing);
    final weekly = weeks <= 0 ? 0 : (math.max(0, g.target - g.balance) / weeks).ceil();
    return card([
      title(t.hodl_board.metrics.week_plan),
      row(
        t.hodl_board.metrics.deadline,
        DateFormat(t.hodl_board.metrics.full_date_pattern, 'en_US').format(deadline),
        tap: () async {
          final date = await showDatePicker(
            context: context,
            builder: (context, child) => _localized(context, child!),
            firstDate: today.add(const Duration(days: 1)),
            lastDate: DateTime(today.year + 2, today.month, today.day),
          );
          if (date != null && mounted) {
            await prefs?.setInt(storageKey, date.millisecondsSinceEpoch);
            if (mounted) setState(() {});
          }
        },
      ),
      Slider(
        min: 4,
        max: 104,
        divisions: 100,
        value: weeks.clamp(4, 104).toDouble(),
        label: t.hodl_board.metrics.weeks(weeks: weeks),
        activeColor: _lime,
        onChanged: (v) {
          prefs?.setInt(
            storageKey,
            DateTime(today.year, today.month, today.day + v.round() * 7).millisecondsSinceEpoch,
          );
          setState(() {});
        },
      ),
      if (weeks <= 0)
        text(t.hodl_board.metrics.expired)
      else
        row(t.hodl_board.metrics.per_week(weeks: weeks), amount(weekly)),
      row(t.hodl_board.metrics.this_week, amount(week.received)),
      if (weekly > 0) bar(week.received / weekly),
      text(t.hodl_board.metrics.plan_note, size: 12, color: _muted),
    ]);
  }

  Widget emptyGoal() => boardTile([
    Row(
      children: [
        Expanded(child: text(t.hodl_board.metrics.target, size: 17, bold: true)),
        const Icon(Icons.chevron_right, size: 17, color: _muted),
      ],
    ),
    Row(
      children: [
        Expanded(child: text(t.hodl_board.metrics.set_target, size: 18, color: _lime, bold: true)),
        const HodlCoconut(),
      ],
    ),
  ], tap: () => go(_Page.goal));

  Widget valuation() {
    final a = price(ledger.start.subtract(const Duration(hours: 1)));
    final b = price(offset == 0 ? today : DateTime(month.year, month.month + 1, 0));
    final complete = a != null && b != null && ledger.rows.every((e) => price(e.time) != null);
    if (!complete) {
      return card([title(t.hodl_board.metrics.value_change), text(t.hodl_board.metrics.missing_krw, color: _muted)]);
    }
    final total = ((ledger.closing * b - ledger.opening * a) / 1e8).round();
    final flows = (ledger.rows.fold<int>(0, (s, e) => s + HodlLedger.delta(e) * price(e.time)!) / 1e8).round();
    return card([
      title(t.hodl_board.metrics.change_causes),
      row(t.hodl_board.metrics.flow_and_fees, amount(flows, unit: t.hodl_board.metrics.krw_suffix), color: _lime),
      row(t.hodl_board.metrics.price_change, amount(total - flows, unit: t.hodl_board.metrics.krw_suffix)),
      const Divider(),
      row(t.hodl_board.metrics.value_change, amount(total, unit: t.hodl_board.metrics.krw_suffix)),
      text(t.hodl_board.metrics.value_note, size: 12, color: _muted),
    ]);
  }

  Widget flow() => card([
    title(t.hodl_board.metrics.holdings_change),
    row(t.hodl_board.metrics.opening, amount(ledger.opening)),
    row(t.hodl_board.metrics.received, amount(ledger.received), color: _lime),
    row(ledger.unknownFee ? t.hodl_board.metrics.sent_some_fees : t.hodl_board.metrics.sent, amount(-ledger.sent)),
    row(t.hodl_board.metrics.own_moves(count: ledger.transfers), '0 $coinUnit'),
    row(t.hodl_board.metrics.known_fees, amount(-ledger.fees)),
    const Divider(),
    row(t.hodl_board.metrics.net, amount(ledger.net)),
    row(t.hodl_board.metrics.ending, amount(ledger.closing)),
    text(t.hodl_board.metrics.flow_note, color: _muted, size: 12),
  ]);
  List<(_Page, IconData, String)> get choices => [
    (_Page.distribution, Icons.pie_chart_outline, t.hodl_board.distribution),
    (_Page.pockets, Icons.bubble_chart_outlined, t.hodl_board.pockets),
    (_Page.calendar, Icons.calendar_month, t.hodl_board.calendar),
    (_Page.report, Icons.description_outlined, t.hodl_board.report),
    (_Page.goal, Icons.flag_outlined, t.hodl_board.goal),
    (_Page.transactions, Icons.receipt_long_outlined, t.hodl_board.transactions),
    (_Page.market, Icons.trending_up, t.hodl_board.market),
    (_Page.health, Icons.health_and_safety_outlined, t.hodl_board.self_check),
    (_Page.flow, Icons.swap_vert, t.hodl_board.month_flow),
  ];
  List<int> selected = [0, 1, 2, 3];
  String nickname = '';
  Color shortcutColor(int i) =>
      const [
        Color(0xffc5adff),
        Color(0xff8acbff),
        Color(0xffecff8a),
        Color(0xffffb786),
        Color(0xffdbff56),
        Color(0xff9fe3c1),
        Color(0xffff9fb6),
        Color(0xff8adfff),
        Color(0xffffd27a),
      ][i];
  void shortcut(int index) {
    switch (index) {
      case 7:
        selfCheck();
      case 3:
      case 6:
        openPlus(choices[index].$1);
      default:
        go(choices[index].$1);
    }
  }

  Widget shortcuts() => Padding(
    padding: const EdgeInsets.only(top: 3, bottom: 6),
    child: Row(
      children: [
        for (final i in selected)
          Expanded(
            child: HodlPress(
              key: ValueKey('hodl-quick-$i'),
              onTap: () => shortcut(i),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 45,
                      height: 44,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: shortcutColor(i).withValues(alpha: .12),
                      ),
                      child: Icon(choices[i].$2, color: shortcutColor(i), size: 23),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 18,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        choices[i].$3,
                        style: CoconutTypography.body3_12.copyWith(color: const Color(0xffdddddf), height: 1.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
  void pickQuick(int i) {
    if (!draftQuick.contains(i) && draftQuick.length == 4) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(t.hodl_board.limit)));
      return;
    }
    setState(() {
      if (!draftQuick.remove(i)) draftQuick.add(i);
    });
  }

  Widget shortcutOption(int i) {
    final rank = draftQuick.indexOf(i);
    final active = rank >= 0;
    return Expanded(
      child: Semantics(
        selected: active,
        child: HodlPress(
          key: ValueKey('hodl-option-$i'),
          onTap: () => pickQuick(i),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: active ? const Color(0xff262b1e) : null,
              border: Border.all(color: active ? _lime.withValues(alpha: .55) : Colors.white12),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          height: 40,
                          width: 40,
                          decoration: BoxDecoration(
                            color: shortcutColor(i).withValues(alpha: .11),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(choices[i].$2, color: shortcutColor(i), size: 21),
                        ),
                      ),
                      const SizedBox(height: 6),
                      FittedBox(fit: BoxFit.scaleDown, child: text(choices[i].$3, size: 12, bold: true)),
                    ],
                  ),
                ),
                Positioned(
                  right: 7,
                  top: 7,
                  child: CircleAvatar(
                    radius: 10,
                    backgroundColor: active ? _lime : const Color(0xff3a3a40),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: text(active ? '${rank + 1}' : '+', size: 11, color: active ? _bg : _muted, bold: true),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget pressIcon(Widget icon, String tooltip, VoidCallback? tap, {double width = 38, double height = 42, Key? key}) =>
      Tooltip(
        message: tooltip,
        child: HodlPress(
          key: key,
          onTap: tap,
          child: SizedBox(
            width: width,
            height: height,
            child: Center(child: Opacity(opacity: tap == null ? .35 : 1, child: icon)),
          ),
        ),
      );

  Future<void> exportCsv() async {
    if (hidden) return;
    final fileDate = DateFormat('yyyy-MM-dd', 'en_US');
    final name = '${fileDate.format(ledger.start)}_${fileDate.format(today)}';
    try {
      await FilePicker.platform.saveFile(fileName: 'hodl-$name.csv', bytes: hodlCsv(ledger));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.hodl_board.detail.file_error)));
    }
  }

  Iterable<Widget> content({required bool maskAll}) sync* {
    late final unknown = outgoing.where((e) => flags[id(e)] == 'unknown');
    late final recent = history.where((e) => e.time.millisecondsSinceEpoch > lastVisit);
    if (page == _Page.report && !maskAll) {
      yield* reportScreen();
      return;
    }
    if (page == _Page.market && !maskAll) {
      yield* marketScreen();
      return;
    }
    if (page == _Page.goal && !maskAll) {
      yield* goalScreen();
      return;
    }
    if (page == _Page.pockets && !maskAll) {
      yield* pocketsScreen();
      return;
    }
    if (page == _Page.distribution && !maskAll) {
      yield* distributionScreen();
      return;
    }
    if (hidden) {
      yield card([
        title(t.hodl_board.balance_hidden),
        text(t.hodl_board.hidden_note),
        row(t.feature_registry.hodl_insights, t.hodl_board.show, tap: toggle),
      ]);
      return;
    }
    if (page == _Page.home) {
      yield* widgetHome();
      return;
    }
    if (page == _Page.board) {
      yield Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            const HodlCoconut(interactive: true),
            const SizedBox(width: 8),
            Expanded(
              child: HodlPress(
                onTap: () => go(_Page.edit),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.hodl_board.user_board(name: nickname.isEmpty ? t.hodl_board.coconut : nickname),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CoconutTypography.body2_14_Bold.copyWith(color: Colors.white),
                    ),
                    text(
                      '${layouts[layout]} · ${t.hodl_board.as_of(date: DateFormat(t.hodl_board.metrics.short_date_pattern, 'en_US').format(today))}',
                      size: 11,
                      color: _muted,
                    ),
                  ],
                ),
              ),
            ),
            editButton(),
          ],
        ),
      );
      if (!dismissed && (lastVisit == 0 || recent.isNotEmpty)) {
        yield Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Material(
            color: _panel,
            borderRadius: BorderRadius.circular(15),
            child: Row(
              children: [
                const SizedBox(width: 13),
                Expanded(
                  child: HodlPress(
                    onTap: () => go(_Page.news),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 42),
                      child: Row(
                        children: [
                          const Icon(Icons.notifications_none, size: 17, color: _lime),
                          const SizedBox(width: 8),
                          Expanded(
                            child: text(
                              lastVisit == 0 ? t.hodl_board.welcome : t.hodl_board.news_count(n: recent.length),
                              size: 13,
                              bold: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                pressIcon(
                  const Icon(Icons.close, size: 16, color: _muted),
                  t.hodl_board.dismiss,
                  () => setState(() => dismissed = true),
                  width: 36,
                  height: 36,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        );
      }
      if (unknown.isNotEmpty) yield health();
      yield balance();
      if (unknown.isEmpty) yield health();
      yield shortcuts();
      yield const SizedBox(height: 12);
      yield* boardCards();
      return;
    }
    if (page == _Page.edit) {
      final labels = t.hodl_board;
      final fieldBorder = OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: Color(0xff343437)),
      );
      yield card([
        Row(
          children: [
            Expanded(child: title(labels.nickname)),
            const SizedBox.square(dimension: 44, child: FittedBox(child: HodlCoconut())),
          ],
        ),
        const SizedBox(height: 9),
        TextFormField(
          style: CoconutTypography.body2_14.copyWith(fontSize: 16, color: palette.primaryText),
          cursorColor: palette.primaryText,
          textInputAction: TextInputAction.done,
          initialValue: draftName,
          maxLength: 10,
          decoration: InputDecoration(
            hintText: labels.coconut,
            filled: true,
            fillColor: const Color(0xff141318),
            counterText: '',
            hintStyle: const TextStyle(color: Color(0xff808086)),
            enabledBorder: fieldBorder,
            focusedBorder: fieldBorder.copyWith(borderSide: BorderSide(color: palette.inputBorderFocused)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            constraints: const BoxConstraints(minHeight: 48),
          ),
          onChanged: (v) => draftName = v,
        ),
        const SizedBox(height: 6),
        text(labels.nickname_hint, color: _muted, size: 12),
      ]);
      yield card([
        title(labels.layout),
        text(labels.layout_hint, color: _muted, size: 13),
        const SizedBox(height: 8),
        for (int i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: HodlPress(
              key: ValueKey('hodl-layout-$i'),
              onTap: () {
                if (draftLayout != i) setState(() => draftLayout = i);
              },
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(17),
                  color: draftLayout == i ? const Color(0xff2e3324) : Colors.transparent,
                  border: Border.all(color: draftLayout == i ? const Color(0x88dbff56) : const Color(0xff343437)),
                ),
                child: Row(
                  children: [
                    layoutIcon(i),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          text(layouts[i], bold: true, color: draftLayout == i ? _lime : Colors.white),
                          const SizedBox(height: 3),
                          text([labels.by_wallet, labels.by_goal, labels.by_age][i], size: 12, color: _muted),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    HodlLayoutCheck(selected: draftLayout == i, color: _lime),
                  ],
                ),
              ),
            ),
          ),
      ]);
      yield card([
        Row(children: [Expanded(child: title(labels.quick)), text('${draftQuick.length} / 4', color: _muted)]),
        text(labels.quick_hint, color: _muted, size: 13),
        for (int i = 0; i < choices.length; i += 3) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              shortcutOption(i),
              const SizedBox(width: 8),
              shortcutOption(i + 1),
              const SizedBox(width: 8),
              shortcutOption(i + 2),
            ],
          ),
        ],
      ]);
      yield card([
        title(labels.home_widget),
        const SizedBox(height: 5),
        boardSegments(
          'hodl-home',
          [labels.summary, labels.saving, labels.pockets, labels.check],
          draftWidget,
          (i) => setState(() => draftWidget = i),
        ),
        const SizedBox(height: 8),
        text(labels.widget_descriptions[draftWidget], size: 13, color: _muted),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: HodlPress(
            onTap: () => go(_Page.widgets),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                labels.preview,
                style: CoconutTypography.body2_14_Bold.copyWith(
                  fontSize: 13,
                  color: _muted,
                  decoration: TextDecoration.underline,
                  decorationColor: _muted,
                ),
              ),
            ),
          ),
        ),
      ]);
      yield editAction(labels.save, draftQuick.length == 4 ? saveBoard : null, primary: true);
      yield const SizedBox(height: 8);
      yield editAction(labels.cancel, back);
      return;
    }
    if (page == _Page.widgets) {
      yield* phonePreview();
      return;
    }
    if (page == _Page.transactions) {
      yield* transactionHistory();
      return;
    }
    if (page == _Page.oneWallet) {
      yield title(scope);
      yield balance();
      yield _calendarGoal();
      yield pocketCard();
      yield recentCard();
      return;
    }
    if (page == _Page.health) {
      yield* healthScreen();
      return;
    }
    if (page == _Page.review) {
      yield* reviewScreen();
      return;
    }
    if (page == _Page.backups) {
      yield* backupScreen();
      return;
    }
    if (page == _Page.checkLog) {
      yield* checkLog();
      return;
    }
    if (page == _Page.flow) {
      yield* flowScreen();
      return;
    }
    if (page == _Page.calendar) {
      yield* calendarScreen();
      return;
    }
    yield row(t.hodl_board.detail.wallet_scope, scope, tap: pickWallets);
    if (page == _Page.plan) {
      if (target != null) yield plan(target!);
      return;
    }
    if (page == _Page.news) {
      if (recent.isEmpty) yield text(t.hodl_board.detail.no_news, color: _muted);
      for (final e in recent) {
        yield transaction(e);
      }
      return;
    }
    if (page == _Page.analysis) {
      yield periodButtons();
      yield valuation();
      yield flow();
      return;
    }
  }

  bool previewVisible = false;
  int previewSize = 0;
  void selectPreviewSize(int size) => setState(() => previewSize = size);
  void togglePreviewAmount() => setState(() => previewVisible = !previewVisible);

  void showFlow(WalletItemBase wallet, UtxoState u) {
    final records = vm.data.transactionRecordsOf(wallet.id);
    final tx = records.where((t) => t.transactionHash == u.transactionHash).firstOrNull;
    if (tx == null) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _bg,
      isScrollControlled: true,
      useSafeArea: true,
      builder:
          (ctx) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  title(t.hodl_board.detail.origin_transaction),
                  text(t.hodl_board.detail.input_count(count: tx.inputAddressList.length), color: _muted),
                  for (final a in tx.inputAddressList) row(a.address, amount(a.amount)),
                  const Icon(Icons.arrow_downward, color: _lime),
                  row(t.hodl_board.detail.fee, tx.fee > 0 ? amount(tx.fee) : t.hodl_board.detail.unknown),
                  text(t.hodl_board.detail.output_count(count: tx.outputAddressList.length), color: _muted),
                  for (final (i, a) in tx.outputAddressList.indexed)
                    row(
                      i == u.index ? t.hodl_board.detail.selected_pocket : a.address,
                      amount(a.amount),
                      color: i == u.index ? _lime : Colors.white,
                    ),
                  row(
                    t.hodl_board.detail.memo,
                    tx.memo?.isNotEmpty == true ? tx.memo! : t.hodl_board.detail.add_note,
                    tap: () {
                      Navigator.pop(ctx);
                      Navigator.pushNamed(
                        context,
                        AppRouteNames.transactionDetail,
                        arguments: TransactionDetailRouteArgs(id: wallet.id, txHash: tx.transactionHash),
                      );
                    },
                  ),
                  text(t.hodl_board.detail.memo_note, size: 12, color: _muted),
                ],
              ),
            ),
          ),
    );
  }

  void toggle() {
    setState(() {
      hidden = !hidden;
      previewVisible = false;
    });
    prefs?.setBool('${key}hidden', hidden);
  }

  @override
  Widget build(BuildContext context) {
    vm = context.watch<HodlInsightsViewModel>();
    if (prefs == null) {
      return Scaffold(
        backgroundColor: widget.directBoard ? c.bg : _bg,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final maskAll = context.watch<PreferenceProvider?>()?.isFakeBalanceActive == true;
    if (widget.directBoard && (isCPage || maskAll)) {
      if (!maskAll) prepare();
      return cScreen(maskAll: maskAll);
    }
    if (!hidden ||
        (!maskAll &&
            (page == _Page.pockets ||
                page == _Page.distribution ||
                page == _Page.goal ||
                page == _Page.market ||
                page == _Page.report))) {
      prepare();
    }
    final items = content(maskAll: maskAll).toList();
    return PopScope(
      canPop: pages.length == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && pages.length > 1) back();
      },
      child: Scaffold(
        backgroundColor: _bg,
        appBar: CoconutAppBar.build(
          context: context,
          backgroundColor: _bg,
          title: _titles[page.index],
          customLeading: Center(
            child: pressIcon(
              Icon(pages.length > 1 ? Icons.arrow_back_ios_new : Icons.close, size: 22),
              pages.length > 1
                  ? MaterialLocalizations.of(context).backButtonTooltip
                  : MaterialLocalizations.of(context).closeButtonTooltip,
              () => pages.length > 1 ? back() : Navigator.of(context).pop(),
              width: 42,
              key: const Key('hodl-back'),
            ),
          ),
          actionButtonList: [
            pressIcon(
              Icon(hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined),
              t.hodl_board.visibility,
              toggle,
            ),
            if (!hidden) pressIcon(const Icon(Icons.more_horiz), t.hodl_board.settings, more),
          ],
        ),
        body: SafeArea(
          child: PageStorage(
            key: ObjectKey(scrollBuckets.last),
            bucket: scrollBuckets.last,
            child: ListView.builder(
              key: PageStorageKey((page, hidden)),
              padding:
                  _flushTop.contains(page)
                      ? const EdgeInsets.fromLTRB(15, 0, 15, 32)
                      : const EdgeInsets.fromLTRB(16, 8, 16, 32),
              itemCount: items.length,
              itemBuilder: (_, i) => HodlEntrance(index: math.min(5, i), child: items[i]),
            ),
          ),
        ),
      ),
    );
  }
}
