part of 'hodl_board.dart';

enum _CSection { where, report, goal, pockets, plus }

extension _CBoard on _BoardState {
  bool get isCPage => const {
    _Page.board,
    _Page.health,
    _Page.pockets,
    _Page.place,
    _Page.goal,
    _Page.edit,
    _Page.report,
    _Page.calendar,
    _Page.transactions,
    _Page.analysis,
    _Page.checkLog,
    _Page.review,
    _Page.market,
  }.contains(page);

  Widget cScreen({required bool maskAll}) {
    final b = t.hodl_c;
    final home = page == _Page.board;
    final title = switch (page) {
      _Page.board => b.title,
      _Page.health => b.check_title,
      _Page.pockets => b.bag_title,
      _Page.place => b.place,
      _Page.report => b.report,
      _Page.edit => t.hodl_board.edit_board,
      _Page.goal => t.hodl_board.goal,
      _Page.calendar || _Page.transactions => t.hodl_board.transactions,
      _Page.analysis => 'Coconut+',
      _ => _titles[page.index],
    };
    final items =
        maskAll || (hidden && !home && page != _Page.edit)
            ? [
              cCard(
                Column(
                  children: [
                    Icon(Icons.visibility_off_outlined, color: c.sub),
                    const SizedBox(height: 12),
                    cText(t.hodl_board.hidden_note, 16, align: TextAlign.center),
                    if (!maskAll) ...[const SizedBox(height: 16), cButton(t.hodl_board.show, toggle)],
                  ],
                ),
              ),
            ]
            : switch (page) {
              _Page.board => _cSections(),
              _Page.health => [cHealthDetail()],
              _Page.pockets => [cPocketDetail()],
              _Page.edit => [_cEdit()],
              _Page.place => [_cPlace()],
              _Page.goal => _cGoalDetail(),
              _Page.report => _cReport(),
              _Page.transactions || _Page.calendar => _cCalendar(),
              _Page.analysis => [_cPlusDetail()],
              _Page.checkLog => [cCheckLog()],
              _Page.review => [cReview()],
              _Page.market => [cMarket()],
              _ => <Widget>[],
            };
    return PopScope(
      canPop: pages.length == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && pages.length > 1) back();
      },
      child: Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          toolbarHeight: 52,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
          backgroundColor: c.bg,
          foregroundColor: c.ink,
          leading: Center(
            child: pressIcon(
              Icon(Icons.arrow_back_ios_new_rounded, color: c.ink, size: 20),
              MaterialLocalizations.of(context).backButtonTooltip,
              () => home ? Navigator.of(context).maybePop() : back(),
              key: const Key('hodl-back'),
              width: 44,
              height: 44,
            ),
          ),
          title: cText(title, 17, bold: true, lines: 1),
          actions: [
            if (home && !maskAll)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: pressIcon(
                  Icon(hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined, color: c.ink, size: 23),
                  t.hodl_board.visibility,
                  toggle,
                  key: const ValueKey('hodl-c-visibility'),
                  width: 44,
                  height: 44,
                ),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (home && !maskAll) _cScopes(),
              Expanded(
                child: PageStorage(
                  bucket: scrollBuckets.last,
                  key: ObjectKey(scrollBuckets.last),
                  child: SingleChildScrollView(
                    key: PageStorageKey(('hodl-c', page)),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(20, home ? 0 : 8, 20, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, item) in items.indexed) ...[
                          if (i > 0) const SizedBox(height: 12),
                          if (home && i >= 4 && !cReduced)
                            _CReveal(child: item)
                          else
                            HodlEntrance(index: math.min(i, 5), child: item),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cScopes() {
    final all = vm.data.wallets;
    final ids = wallets.length == all.length ? <int>{} : wallets.map((w) => w.id).toSet();
    Widget chip(int? id, String label) {
      final active = id == null ? ids.isEmpty : ids.contains(id);
      return Semantics(
        selected: active,
        child: HodlPress(
          key: ValueKey('hodl-c-wallet-${id ?? 'all'}'),
          onTap: () {
            final next = {...ids};
            if (id == null) {
              next.clear();
            } else if (!next.remove(id)) {
              next.add(id);
            }
            vm.setWalletIds(next.isEmpty || next.length == all.length ? null : next.toList());
          },
          child: AnimatedContainer(
            duration: Duration(milliseconds: cReduced ? 0 : 180),
            constraints: BoxConstraints(minHeight: 44, maxWidth: MediaQuery.sizeOf(context).width * .8),
            decoration: BoxDecoration(color: active ? c.btn : c.card, borderRadius: BorderRadius.circular(28)),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: cText(label, 15, bold: true, color: active ? c.btnInk : c.ink, lines: 1),
            ),
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            chip(null, t.hodl_board.metrics.all_wallets),
            for (final w in all) ...[const SizedBox(width: 8), chip(w.id, w.name)],
          ],
        ),
      ),
    );
  }

  void _cJump() {
    // A wallet outside the current filter may be the only one with work left.
    if (cIssues == 0 && cAllIssues > 0) {
      vm.setWalletIds(null);
      WidgetsBinding.instance.addPostFrameCallback((_) => _cScrollToHealth());
      return;
    }
    _cScrollToHealth();
  }

  void _cScrollToHealth() {
    final anchor = cHealthKey.currentContext;
    if (!mounted || anchor == null || page != _Page.board) return;
    Scrollable.ensureVisible(
      anchor,
      alignment: 0,
      duration: Duration(milliseconds: cReduced ? 0 : 560),
      curve: Curves.easeInOutCubic,
    );
  }

  List<Widget> _cSections() {
    const orders = [
      [_CSection.where, _CSection.report, _CSection.goal, _CSection.pockets, _CSection.plus],
      [_CSection.report, _CSection.goal, _CSection.where, _CSection.plus, _CSection.pockets],
      [_CSection.where, _CSection.pockets, _CSection.plus, _CSection.goal, _CSection.report],
    ];
    return [
      _cSummary(),
      _cRankBanner(),
      cBalance(),
      KeyedSubtree(key: cHealthKey, child: KeyedSubtree(key: const ValueKey('hodl-c-health'), child: cHealthCard())),
      if (!hidden)
        for (final section in orders[cOrder])
          if (section != _CSection.where || wallets.length > 1)
            switch (section) {
              _CSection.where => _cDistribution(),
              _CSection.report => _cMonthCard(),
              _CSection.goal => _cTreeCard(),
              _CSection.pockets => cPocketCard(),
              _CSection.plus => _cQuestions(),
            },
      HodlPress(
        key: const ValueKey('hodl-c-edit'),
        onTap: () => go(_Page.edit),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: cText(t.hodl_c.settings, 15, bold: true, color: c.sub, align: TextAlign.center),
        ),
      ),
    ];
  }

  Widget _cSummary() {
    final b = t.hodl_c;
    final delta = cDelta30;
    final alert = cAllIssues > 0;
    final style = cStyle(22, height: 1.35, weight: FontWeight.w700);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      child: Row(
        children: [
          KeyedSubtree(
            key: const ValueKey('hodl-c-coconut'),
            child: cCoconut(76, alert: alert, onTap: alert ? _cJump : null),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HodlPress(
                  onTap: () => cSheet<void>(t.hodl_board.nickname, cText(t.hodl_board.nickname_hint, 16, color: c.sub)),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 32),
                    child: Row(
                      children: [
                        Flexible(
                          child: cText(
                            b.board_name(name: nickname.isEmpty ? b.user : nickname),
                            15,
                            color: c.sub,
                            lines: 1,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Icon(Icons.info_outline, size: 17, color: c.sub),
                      ],
                    ),
                  ),
                ),
                Text(b.period, style: style),
                if (hidden || delta == 0)
                  Text(hidden ? '••••••' : b.bal_same, style: style)
                else
                  HodlCount(
                    key: ValueKey((selection, delta)),
                    value: delta.abs(),
                    builder: (n) {
                      final value = cBtc(n);
                      final parts = (delta > 0 ? b.bal_up(amount: value) : b.bal_down(amount: value)).split(value);
                      return FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text.rich(
                          TextSpan(
                            style: style,
                            children: [
                              TextSpan(text: parts.first),
                              TextSpan(text: value, style: style.copyWith(color: c.accent)),
                              TextSpan(text: parts.last),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cDistribution() {
    final b = t.hodl_c;
    final groups = <int, List<WalletItemBase>>{};
    for (final w in wallets) {
      final index =
          byType
              ? w.id
              : w.walletType == WalletType.multiSignature
              ? 0
              : w.hasLocalKey
              ? 1
              : 2;
      (groups[index] ??= []).add(w);
    }
    final keys = groups.keys.toList();
    if (!byType) keys.sort();
    final tones = [
      c.accent,
      const Color(0xff2fa8d5),
      const Color(0xfff0a03c),
      const Color(0xff35af88),
      const Color(0xffe5728c),
    ];
    final rows = [
      for (final k in keys)
        (
          title: byType ? groups[k]!.first.name : b.methods[k],
          note: byType ? walletType(groups[k]!.first) : b.method_info[k],
          value: groups[k]!.fold<int>(0, (sum, w) => sum + vm.data.confirmedBalanceOf(w.id)),
          color: tones[(byType ? vm.data.wallets.indexWhere((w) => w.id == k) : k) % tones.length],
        ),
    ];
    return cCard(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          cTitle(b.where),
          const SizedBox(height: 12),
          cSegments([b.by_method, t.hodl_board.panels.by_wallet], byType ? 1 : 0, selectDistribution),
          const SizedBox(height: 16),
          SizedBox(
            height: 18,
            child:
                closing <= 0
                    ? ColoredBox(color: c.line)
                    : cGrow(
                      (v) => Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: v,
                          child: Row(
                            children: [
                              for (final r in rows)
                                if (r.value > 0)
                                  Expanded(
                                    flex: r.value,
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 1),
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: r.color,
                                          borderRadius: BorderRadius.circular(5),
                                        ),
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      ),
                      key: ValueKey((byType, selection, closing)),
                    ),
          ),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  Icon(Icons.circle, color: r.color, size: 12),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [cText(r.title, 15, bold: true, lines: 2), cText(r.note, 13, color: c.sub, lines: 2)],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        HodlCount(
                          value: closing <= 0 ? 0 : (100 * r.value / closing).round(),
                          key: ValueKey((selection, r.title, r.value)),
                          builder: (n) => cText('$n%', 16, bold: true, number: true),
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: cText(cBtc(r.value, unit: false), 14, color: c.sub, number: true),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _cEdit() {
    final b = t.hodl_c;
    return StatefulBuilder(
      builder:
          (ctx, refresh) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [Expanded(child: cText(b.usage, 23, bold: true)), cCoconut(78)]),
              for (final i in [1, 2, 0])
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    selected: draftLayout == i,
                    child: HodlPress(
                      onTap: () => refresh(() => draftLayout = i),
                      child: Container(
                        decoration: BoxDecoration(
                          color: i == draftLayout ? c.soft : c.card,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: i == draftLayout ? c.accent : Colors.transparent),
                        ),
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  cText(b.styles[i], 17, bold: true),
                                  cText(b.style_notes[i], 14, color: c.sub),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 25,
                              height: 25,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: i == draftLayout ? c.accent : c.mute,
                              ),
                              child: HodlLayoutCheck(selected: i == draftLayout, color: c.card),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 22),
              cText(t.hodl_board.nickname, 16, bold: true),
              const SizedBox(height: 8),
              TextFormField(
                initialValue: draftName,
                maxLength: 10,
                onChanged: (s) => draftName = s,
                style: cStyle(17),
                decoration: _cInput(
                  b.user,
                ).copyWith(helperText: t.hodl_board.nickname_hint, helperMaxLines: 2, counterText: ''),
              ),
              const SizedBox(height: 12),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: cText(b.check_score_first, 16, bold: true),
                value: draftWidget == 1,
                onChanged: (v) => refresh(() => draftWidget = v ? 1 : 0),
                activeTrackColor: c.accent,
              ),
              const SizedBox(height: 20),
              cButton(t.hodl_board.save, () {
                cOrder = draftLayout;
                cScoreFirst = draftWidget == 1;
                nickname = draftName.trim();
                prefs?.setString('${_BoardState.key}nickname', nickname);
                prefs?.setInt('${_BoardState.key}c.order', cOrder);
                prefs?.setBool('${_BoardState.key}c.scoreFirst', cScoreFirst);
                scrollBuckets.first = PageStorageBucket();
                back();
              }, primary: true),
            ],
          ),
    );
  }

  InputDecoration _cInput(String hint) {
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none);
    final focus = Theme.of(context).extension<CoconutThemeExtension>()?.colors.inputBorderFocused ?? c.ink;
    return InputDecoration(
      filled: true,
      fillColor: c.card,
      hintText: hint,
      hintStyle: cStyle(16, color: c.sub),
      helperStyle: cStyle(13, color: c.sub),
      enabledBorder: border,
      focusedBorder: border.copyWith(borderSide: BorderSide(color: focus, width: 1.6)),
    );
  }

  Widget _cQuestions() {
    final copy = t.hodl_board;
    return cCard(
      Column(
        children: [
          Row(
            children: [
              Expanded(child: cText(t.hodl_c.curious, 18, bold: true)),
              cText('Coconut+', 15, bold: true, color: c.accent),
            ],
          ),
          const SizedBox(height: 8),
          for (final label in [copy.panels.krw_explanation, copy.panels.deposit_price, copy.plus.flow_hint])
            HodlPress(
              onTap: () => plusPreview ? go(_Page.analysis) : cPlus(openDetails: true),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 13),
                child: Row(
                  children: [Expanded(child: cText(label, 15)), Icon(Icons.chevron_right, color: c.sub, size: 20)],
                ),
              ),
            ),
        ],
      ),
    );
  }

  void cPlus({bool openDetails = false}) {
    final copy = t.hodl_board;
    cSheet<void>(
      'Coconut+',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          cText(copy.plus.market_note, 17, bold: true),
          const SizedBox(height: 12),
          cText(copy.plus.analysis_note, 15, color: c.sub),
          const SizedBox(height: 16),
          cText(copy.plus.no_charge, 14, color: c.sub),
          const SizedBox(height: 16),
          cButton(copy.panels.preview_plus, () {
            Navigator.pop(context);
            if (!plusPreview) togglePreview();
            if (openDetails) go(_Page.analysis);
          }, primary: true),
        ],
      ),
    );
  }

  Widget _cPlusDetail() {
    final copy = t.hodl_board;
    return cCard(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          cTitle(copy.panels.market_deposits),
          const SizedBox(height: 8),
          cText(copy.plus.market_note, 15, color: c.sub),
          const SizedBox(height: 16),
          cButton(copy.panels.deposit_price, () => go(_Page.market)),
          const SizedBox(height: 20),
          cTitle(copy.panels.pocket_flow),
          const SizedBox(height: 8),
          cText(copy.plus.flow_note, 15, color: c.sub),
          const SizedBox(height: 16),
          cButton(copy.pocket_title, cPockets),
          const SizedBox(height: 24),
          cButton(copy.panels.end_plus, () {
            togglePreview();
            back();
          }, primary: true),
        ],
      ),
    );
  }
}
