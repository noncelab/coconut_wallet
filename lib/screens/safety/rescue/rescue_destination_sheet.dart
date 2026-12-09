part of 'rescue_ready_screen.dart';

/// [assist]가 null인 항목은 저장한 목적지를 지운다.
class _DestinationOption {
  const _DestinationOption(this.assist);

  final AssistDestination? assist;

  String get id => switch (assist) {
    null => 'off',
    AssistDestination(:final wallet?) => 'wallet:${wallet.id}',
    AssistDestination(kind: AssistDestinationKind.newHotWallet) => 'hot:new',
    AssistDestination(kind: AssistDestinationKind.vaultNewWallet) => 'vault:new',
    AssistDestination(address: _?) => 'address:current',
    _ => 'address:new',
  };

  String get title {
    final copy = t.premium.destination;
    // 주소에는 단어 이음 문자를 넣지 않는다(R1)
    return switch (assist) {
      null => safetyKoText(t.premium.rescue.picker_clear),
      AssistDestination(:final wallet?) => safetyKoText(wallet.name),
      AssistDestination(kind: AssistDestinationKind.newHotWallet) => safetyKoText(copy.new_hot_wallet),
      AssistDestination(kind: AssistDestinationKind.vaultNewWallet) => safetyKoText(t.premium.rescue.picker_signer),
      AssistDestination(:final address?) => shortenAddress(address),
      _ => safetyKoText(copy.enter_address),
    };
  }

  String confirmLabel({bool shortenName = false}) => switch (assist) {
    null => t.premium.rescue.picker_clear,
    AssistDestination(:final wallet?) => t.premium.rescue.picker_set(
      name: shortenName ? TextUtils.ellipsisIfLonger(wallet.name.replaceAll(RegExp(r'\s+'), ' ')) : wallet.name,
    ),
    AssistDestination(kind: AssistDestinationKind.vaultNewWallet) => t.wallet_home_screen.add_wallet_action,
    AssistDestination(kind: AssistDestinationKind.newHotWallet) => t.premium.destination.new_hot_wallet,
    AssistDestination(:final address?) => t.premium.rescue.picker_set(name: shortenAddress(address)),
    _ => t.premium.destination.enter_address,
  };

  /// MFP 없는 지갑·이 기기 지갑은 미리 고르지 않는다
  bool get canPreselect => assist?.canPreselect ?? false;

  bool isCurrent(RescueDestination? current) => switch (assist) {
    _ when current == null => false,
    AssistDestination(:final wallet?) => wallet.id == current.walletId,
    AssistDestination(:final address?) => address == current.address,
    _ => false,
  };
}

class _DestinationSheet extends StatefulWidget {
  const _DestinationSheet({
    required this.controller,
    required this.sourceId,
    required this.current,
    required this.excluded,
    required this.options,
    required this.initial,
    required this.changeRestriction,
  });

  final ScrollController controller;
  final int sourceId;
  final RescueDestination? current;
  final Map<WalletItemBase, DestinationExclusion> excluded;
  final List<_DestinationOption> options;
  final _DestinationOption? initial;
  final String? changeRestriction;
  bool get canChange => changeRestriction == null;

  @override
  State<_DestinationSheet> createState() => _DestinationSheetState();
}

class _DestinationSheetState extends State<_DestinationSheet> {
  late _DestinationOption? selected = widget.initial;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final copy = t.premium.rescue;
    final canConfirm = selected != null && selected != widget.initial;
    final empty = widget.canChange && !widget.options.any((o) => o.assist?.wallet != null || o.assist?.address != null);
    final current = widget.options.firstWhereOrNull((o) => o.isCurrent(widget.current));
    final blockedCurrent = widget.excluded.entries.firstWhereOrNull((e) => e.key.id == widget.current?.walletId);
    final clear = widget.options.firstWhereOrNull((o) => o.assist == null);
    final expired = !widget.canChange;
    final options = widget.options.where((o) => !expired || (o != current && o != clear)).toList();
    final split = options.indexWhere((o) => o.assist?.kind == AssistDestinationKind.vaultNewWallet);
    final excluded = widget.excluded.entries.where(
      (e) => !(empty && e.key.id == widget.sourceId) && !(expired && e.key.id == widget.current?.walletId),
    );

    Widget optionTile(_DestinationOption option) {
      final enabled = widget.canChange || option.assist == null;
      final isCurrent = option == current;
      return _DestinationTile(
        key: Key('rescue-destination-${option.id}'),
        selected: enabled && option == selected,
        onTap:
            !enabled
                ? null
                : () {
                  if (selected == option) return;
                  vibrateExtraLight();
                  setState(() => selected = option);
                },
        leading: _optionIcon(context, option.assist),
        title: option.title,
        current: isCurrent,
        compactCurrent: expired && isCurrent,
        detail: enabled ? _DestinationDetails(option.assist) : null,
      );
    }

    Widget unavailableTile(MapEntry<WalletItemBase, DestinationExclusion> entry) {
      final wallet = entry.key;
      final isCurrent = wallet.id == widget.current?.walletId;
      final reason = switch (entry.value) {
        DestinationExclusion.source => copy.picker_source,
        DestinationExclusion.sharedSourceKey => copy.picker_shared_key,
        DestinationExclusion.caution => copy.picker_caution,
        DestinationExclusion.openIncident => copy.picker_incident,
        DestinationExclusion.sharedUnsafeKey => copy.picker_unsafe_key,
        DestinationExclusion.addressMismatch => t.wallet_health.check.watch_only_verify.issue_mismatch,
        DestinationExclusion.bsmsMismatch => t.wallet_health.check.bsms_backup.issue_mismatch,
        DestinationExclusion.unavailable => copy.picker_unavailable,
      };
      return _DestinationTile(
        key: Key('rescue-excluded-${wallet.id}'),
        leading: _walletIcon(wallet),
        title: wallet.name,
        current: isCurrent,
        compactCurrent: expired && isCurrent,
        detail: Text(safetyKoText(reason), style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
      );
    }

    final label =
        canConfirm
            ? selected!.confirmLabel(shortenName: true)
            : expired
            ? copy.picker_clear
            : copy.picker_confirm;
    final fullLabel = canConfirm ? selected!.confirmLabel() : label;
    return SafeArea(
      top: false,
      child: Column(
        children: [
          _DestinationHeader(key: const Key('rescue-destination-header'), title: copy.picker_question),
          Expanded(
            child: ListView(
              key: const Key('rescue-destination-list'),
              controller: widget.controller,
              padding: EdgeInsets.fromLTRB(20, expired ? 4 : 8, 20, 12),
              children: [
                if (expired) ...[
                  if (current != null) optionTile(current),
                  if (blockedCurrent != null) unavailableTile(blockedCurrent),
                  if (clear != null) optionTile(clear),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      safetyKoText(widget.changeRestriction!),
                      key: const Key('rescue-destination-premium-note'),
                      style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                    ),
                  ),
                ],
                if (empty)
                  Text(
                    safetyKoText(copy.picker_empty),
                    style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText),
                  ),
                ...options.take(split < 0 ? options.length : split).map(optionTile),
                if (!empty) ...excluded.map(unavailableTile),
                if (split >= 0) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 8),
                    child: Text(
                      copy.picker_more,
                      style: CoconutTypography.body3_12_Bold.setColor(colors.secondaryTextStrong),
                    ),
                  ),
                  ...options.skip(split).map(optionTile),
                ],
                if (empty) ...excluded.map(unavailableTile),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: InlineActionButton(
              key: const Key('rescue-destination-confirm'),
              isActive: canConfirm,
              text: label,
              child:
                  label == fullLabel
                      ? null
                      : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Text(
                          label,
                          semanticsLabel: fullLabel,
                          textAlign: TextAlign.center,
                          style: CoconutTypography.body2_14_Bold
                              .setColor(colors.buttonPrimaryForeground)
                              .copyWith(height: 1),
                        ),
                      ),
              onPressed: () => Navigator.pop(context, selected),
            ),
          ),
        ],
      ),
    );
  }

  Widget _walletIcon(WalletItemBase wallet) => WalletIconSmall(
    walletImportSource: wallet.walletImportSource,
    colorIndex: wallet.colorIndex,
    iconIndex: wallet.iconIndex,
    isHotWallet: wallet.hasLocalKey,
  );

  Widget _optionIcon(BuildContext context, AssistDestination? destination) {
    if (destination?.wallet case final wallet?) return _walletIcon(wallet);
    final asset = switch (destination?.kind) {
      null => CommonFormIconPath.circleMinus,
      AssistDestinationKind.vaultNewWallet => FeatureWalletIconPath.vault,
      AssistDestinationKind.newHotWallet => FeatureWalletIconPath.hotWalletFire,
      _ => CommonActionIconPath.editOutlined,
    };
    return SizedBox(
      width: 36,
      height: 36,
      child: Center(
        child: SvgPicture.asset(
          asset,
          width: 22,
          height: 22,
          colorFilter: ColorFilter.mode(context.coconutColors.iconSecondary, BlendMode.srcIn),
        ),
      ),
    );
  }
}

class _DestinationHeader extends StatelessWidget {
  const _DestinationHeader({super.key, required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final color = context.coconutColors.primaryText;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        children: [
          CoconutAppBarActionButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: () => Navigator.pop(context),
            icon: SvgPicture.asset(
              CommonActionIconPath.close,
              width: 24,
              height: 24,
              colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Semantics(
                header: true,
                namesRoute: true,
                child: Text(title, textAlign: TextAlign.center, style: CoconutTypography.body2_14_Bold.setColor(color)),
              ),
            ),
          ),
          const SizedBox(width: CoconutAppBarActionButton.minimumSize),
        ],
      ),
    );
  }
}

class _DestinationTile extends StatelessWidget {
  const _DestinationTile({
    super.key,
    required this.leading,
    required this.title,
    this.detail,
    this.current = false,
    this.compactCurrent = false,
    this.selected = false,
    this.onTap,
  });

  final Widget leading;
  final String title;
  final Widget? detail;
  final bool current;
  final bool compactCurrent;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final enabled = onTap != null;
    final titleText = Text(
      compactCurrent ? title.replaceAll(RegExp(r'\s+'), ' ') : title,
      maxLines: compactCurrent ? 1 : null,
      overflow: compactCurrent ? TextOverflow.ellipsis : null,
      semanticsLabel: compactCurrent ? title : null,
      style: CoconutTypography.body2_14_Bold.setColor(enabled ? colors.primaryText : colors.secondaryText),
    );
    final currentLabel = Text(
      t.premium.rescue.destination,
      style: CoconutTypography.caption_10_Bold.setColor(enabled ? colors.premiumText : colors.secondaryText),
    );
    final label =
        compactCurrent
            ? titleText
            : Wrap(
              spacing: Sizes.size8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [titleText, if (current) currentLabel],
            );
    final selectionColor = colors.primaryText;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: selected ? selectionColor : colors.border, width: selected ? 2 : 1),
    );
    return MergeSemantics(
      child: Semantics(
        checked: enabled ? selected : null,
        inMutuallyExclusiveGroup: enabled,
        enabled: enabled,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: colors.surfaceBottomSheetElevated,
            shape: shape,
            child: InkWell(
              customBorder: shape,
              onTap: onTap,
              excludeFromSemantics: true,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: compactCurrent ? 6 : 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (compactCurrent) currentLabel,
                    Row(
                      children: [
                        ExcludeSemantics(child: Opacity(opacity: enabled ? 1 : 0.6, child: leading)),
                        CoconutLayout.spacing_300w,
                        Expanded(child: label),
                        if (enabled) ...[
                          CoconutLayout.spacing_200w,
                          ExcludeSemantics(
                            child: Icon(
                              selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                              size: 22,
                              color: selected ? selectionColor : colors.iconSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (detail != null) ...[if (!compactCurrent) CoconutLayout.spacing_100h, detail!],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DestinationDetails extends StatelessWidget {
  const _DestinationDetails(this.destination);

  final AssistDestination? destination;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final copy = t.premium.destination;
    final subtitle = switch (destination) {
      AssistDestination(cannotVerifySeed: true) => null, // 아래 정보 줄
      AssistDestination(kind: AssistDestinationKind.watchOnlyWallet) => copy.watch_only_wallets_body,
      AssistDestination(kind: AssistDestinationKind.newHotWallet) => copy.new_hot_wallet_body,
      AssistDestination(kind: AssistDestinationKind.vaultNewWallet) => copy.vault_new_wallet_body,
      AssistDestination(kind: AssistDestinationKind.otherWallet) => t.premium.rescue.picker_local_key,
      AssistDestination(address: _?) => copy.enter_address,
      AssistDestination(kind: AssistDestinationKind.manualAddress) => t.premium.rescue.picker_address_hint,
      null => t.premium.rescue.picker_clear_hint,
    };
    final wallet = destination?.wallet;
    final checkable = wallet != null && !wallet.hasLocalKey;
    final verification = checkable ? SafetyAssist.verification(context.watch<SafetyProvider?>()?.state, wallet) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (subtitle != null) ...[
          CoconutLayout.spacing_50h,
          Text(safetyKoText(subtitle), style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
        ],
        if (destination?.cannotVerifySeed ?? false)
          _NoteLine(
            iconPath: CommonStateIconPath.circleInfo,
            iconColor: colors.iconSecondary,
            text: copy.unknown_seed,
            textColor: colors.secondaryText,
          ),
        // 이 기기 지갑 경고. 이미 있는 핫월렛은 "이 지갑도", 새로 만들 핫월렛은 "여기 만든 지갑도"(POLISH I9). 막지는 않는다
        if (destination?.onThisDevice ?? false)
          _NoteLine(
            iconPath: CommonStateIconPath.triangleWarning,
            iconColor: colors.warningText,
            text: destination?.wallet != null ? copy.existing_hot_wallet_warning : copy.new_hot_wallet_warning,
            textColor: colors.warningText,
          ),
        // 서명 기기 검증 표시(POLISH H8, Assist와 같은 공용 줄). 미확인은 경보가 아니라 안내
        if (checkable)
          Padding(
            padding: const EdgeInsets.only(top: Sizes.size4),
            child: SafetyVerificationLine(verification: verification),
          ),
      ],
    );
  }
}

class _NoteLine extends StatelessWidget {
  const _NoteLine({required this.iconPath, required this.iconColor, required this.text, required this.textColor});

  static const _iconSize = 12.0;

  final String iconPath;
  final Color iconColor;
  final String text;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    const style = CoconutTypography.body3_12;
    // 아이콘을 첫 줄 가운데에 맞춘다(글자 배율 반영, POLISH R3·SafetyNumberedRow와 같은 계산)
    final lineHeight = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    return Padding(
      padding: const EdgeInsets.only(top: Sizes.size4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: (lineHeight - _iconSize) / 2),
            child: SvgPicture.asset(
              iconPath,
              width: _iconSize,
              height: _iconSize,
              colorFilter: ColorFilter.mode(iconColor, BlendMode.srcIn),
            ),
          ),
          CoconutLayout.spacing_100w,
          Expanded(child: Text(safetyKoText(text), style: style.setColor(textColor))),
        ],
      ),
    );
  }
}
