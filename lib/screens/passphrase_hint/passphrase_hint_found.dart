part of 'passphrase_hint_flows.dart';

Future<String?> _lookup(
  BuildContext context,
  PassphraseHintService service,
  PassphraseHintKeys keys, {
  String? mnemonic,
  String? storageKey,
  WalletImportSource? source,
  bool Function()? stillValid,
  VoidCallback? onSettled,
}) async {
  final result = await service.lookup(keys);
  onSettled?.call();
  if (!context.mounted || !_current(context) || stillValid?.call() == false) return null;
  final notice = t.passphrase_hint.notice;
  switch (result) {
    case HintAbsent():
      await _popup(
        context,
        source == null ? notice.not_found_title : t.passphrase_hint.scan.not_found_title,
        source == null ? notice.not_found_body : t.passphrase_hint.scan.not_found_body,
      );
    case HintNeedsUpdate():
      await _updateNotice(context);
    case HintUnavailable():
      await _unavailable(context);
    case HintFound(:final record):
      if (_care(context) == _Care.off) {
        final copy = t.passphrase_hint.find;
        final view = await _popup(
          context,
          copy.found_locked_title,
          copy.found_locked_body,
          action: copy.care_view,
          cancel: copy.close,
        );
        if (!view || !context.mounted || !await _requireCare(context)) return null;
      }
      if (!context.mounted || !_current(context) || stillValid?.call() == false) return null;
      return _push<String>(
        context,
        _Found(record: record, keys: keys, mnemonic: mnemonic, storageKey: storageKey, source: source),
      );
  }
  return null;
}

class _Found extends StatefulWidget {
  const _Found({required this.record, required this.keys, this.mnemonic, this.storageKey, this.source})
    : assert((mnemonic == null ? 0 : 1) + (storageKey == null ? 0 : 1) + (source == null ? 0 : 1) == 1);
  final PassphraseHintRecord record;
  final PassphraseHintKeys keys;
  final String? mnemonic;
  final String? storageKey;

  /// 보기 전용 지갑이면 답을 치지 않고 이 기기에서 지갑을 읽어 확인한다
  final WalletImportSource? source;

  @override
  State<_Found> createState() => _FoundState();
}

class _FoundState extends State<_Found> {
  final _guess = TextEditingController();
  final _focus = FocusNode();
  bool _visible = false;
  bool _checking = false;
  bool? _match;
  WatchOnlyWallet? _read;

  @override
  void dispose() {
    _guess.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _defaultPath => listEquals(widget.record.path, _basePath);
  bool get _canRestore => widget.mnemonic != null && _defaultPath;

  Future<bool> _matches(Uint8List words, String guess) async {
    final candidate = await _derive(words, guess, widget.record.path);
    try {
      return PassphraseHintService.matches(widget.record, widget.keys, candidate);
    } finally {
      _wipe(candidate);
    }
  }

  Future<void> _check() async {
    if (_checking || !_current(context) || _care(context) != _Care.active || _guess.text.isEmpty) return;
    final guess = _guess.text;
    if (_match == true) {
      Navigator.pop<String>(context, _canRestore ? guess : null);
      return;
    }

    _focus.unfocus();
    setState(() => _checking = true);
    var failed = false;
    try {
      final mnemonic = widget.mnemonic;
      final match =
          await (mnemonic != null
              ? _matches(NfkdUtil.encodeNfkd(mnemonic), guess)
              : HotWalletSecretView.open<bool>(
                context,
                authScreenName: PassphraseHintFlows.routeName,
                storageKey: widget.storageKey!,
                show: (plain) async {
                  if (!mounted || _care(context) != _Care.active) return null;
                  return _matches(Uint8List.fromList(plain.mnemonic), guess);
                },
              ));
      if (!mounted || match == null || _guess.text != guess || _care(context) != _Care.active) return;
      setState(() => _match = match);
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
    // 진행 상태를 먼저 풀고 알린다. 팝업 뒤 화면이 "확인하는 중"으로 남지 않게 한다
    if (failed && mounted && _current(context)) await _unavailable(context);
  }

  static Uint8List? _keyOf(WatchOnlyWallet wallet) {
    final single = _single(wallet);
    return single == null ? null : PassphraseHintCrypto.accountKey(single.keyStore.extendedPublicKey);
  }

  Future<void> _readCheck() async {
    if (_checking || !_current(context) || _care(context) != _Care.active) return;
    final wallet = await PassphraseHintFlows.readWallet(context, widget.source!, base: false);
    if (!mounted || wallet == null || _care(context) != _Care.active) return;
    final key = _keyOf(wallet);
    final match = key != null && PassphraseHintService.matches(widget.record, widget.keys, key);
    setState(() {
      _match = match;
      _read = match ? wallet : null;
    });
  }

  /// 같은 키의 보기 전용 지갑이 이미 있으면 그 지갑에 사본만 붙이고, 없으면 앱의 지갑 추가 경로로 넣는다.
  /// 지갑 추가와 사본 붙이기는 따로 본다. 사본이 안 붙어도 지갑은 추가된 것이다
  Future<void> _add() async {
    final wallet = _read;
    final key = wallet == null ? null : _keyOf(wallet);
    if (wallet == null || key == null || _checking || !_current(context) || _care(context) != _Care.active) return;
    setState(() => _checking = true);
    try {
      final provider = context.read<WalletProvider>();
      final service = context.read<PassphraseHintService?>()!;
      var id = provider.findSameSinglesigWallet(wallet.descriptor, hasLocalKey: false)?.id;
      final existed = id != null;
      if (id == null) {
        final first =
            wallet.walletImportSource == WalletImportSource.coconutVault
                ? await provider.syncFromCoconutVault(wallet)
                : await provider.syncFromThirdParty(wallet);
        if (!mounted) return;
        // 같은 키의 핫월렛만 있으면 앱의 기존 팝업(둘 다 두기, 핫월렛 바꾸기)이 뜬다
        final result = await confirmConnectedWatchOnlyWalletAddition(
          context,
          first,
          authScreenName: PassphraseHintFlows.routeName,
        );
        if (!mounted || result == null) return;
        id = result.walletId;
        if (result.result != WalletSyncResult.newWalletAdded || id == null) {
          showWalletSyncResultErrorDialog(context, result, provider);
          return;
        }
      }
      var attached = false;
      try {
        await service.prepare(walletId: id, keys: widget.keys, protectedKey: key);
        attached = await service.load(id, protectedKey: key) != null;
      } catch (_) {}
      if (!mounted) return;
      if (!existed) {
        final copy = t.passphrase_hint.scan;
        CoconutToast.showToast(context: context, text: attached ? copy.added_toast : copy.added_only_toast);
      }
      WalletAddActions.finishWithWalletDetail(context, WalletDetailRouteArgs(id: id));
    } catch (_) {
      if (mounted && _current(context)) {
        await _popup(context, t.alert.wallet_add.add_failed, t.passphrase_hint.notice.unconfirmed_body);
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Widget _result(String path) {
    final copy = t.passphrase_hint.find;
    if (_match == null) return const SizedBox.shrink();
    if (widget.source case final source?) {
      final scan = t.passphrase_hint.scan;
      final connected = _connected(source);
      return _match == true
          ? _banner(
            context,
            connected ? scan.match_connect : scan.match_scan,
            success: true,
            body: connected ? scan.match_note_connect : scan.match_note_scan,
          )
          : _banner(context, connected ? scan.miss_connect : scan.miss_scan);
    }
    if (_match == false) return _banner(context, copy.miss);
    final wallet = widget.mnemonic == null;
    return _banner(
      context,
      wallet ? copy.match_wallet : copy.match_restore,
      success: true,
      body:
          !_defaultPath
              ? copy.other_account_note(path: path)
              : wallet
              ? copy.match_note_wallet
              : '',
    );
  }

  @override
  Widget build(BuildContext context) => _listen(context, (care) {
    final copy = t.passphrase_hint.find;
    final field = t.wallet_home_screen.hot_wallet_create;
    final colors = context.coconutColors;
    final path = PassphraseHintService.pathText(widget.record.path);
    final active = care == _Care.active;
    final source = widget.source;
    final scan = t.passphrase_hint.scan;
    // 지갑을 추가하는 동안 나가면 사본 없이 지갑만 남는다
    return PopScope(
      canPop: !_checking,
      child: _HintPage(
        title: t.passphrase_hint.row_find,
        button:
            source != null
                ? (active && _match == true
                    ? scan.add_wallet
                    : (_connected(source) ? scan.check_connect : scan.check_scan))
                : active && _match == true
                ? (_canRestore ? copy.restore_with : t.confirm)
                : copy.check,
        onPressed:
            !active || _checking
                ? null
                : source != null
                ? (_match == true ? _add : _readCheck)
                : (_guess.text.isNotEmpty ? _check : null),
        progress: _checking && active ? copy.checking : null,
        children: [
          if (!active)
            _locked(context, care, busy: _checking)
          else ...[
            _HintCard(widget.record),
            CoconutLayout.spacing_300h,
            _line(context, copy.path(path: path)),
            CoconutLayout.spacing_600h,
            if (source != null) ...[
              ..._steps(context, scan.step_open, source),
              _switch(context, _result(path)),
            ] else ...[
              Text(safetyKoText(copy.guess_label), style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText)),
              CoconutLayout.spacing_200h,
              CoconutTextField(
                controller: _guess,
                focusNode: _focus,
                enabled: !_checking,
                maxLines: 1,
                maxLength: 100,
                textInputFormatter: [LengthLimitingTextInputFormatter(100)],
                obscureText: !_visible,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                placeholderText: field.passphrase_placeholder,
                backgroundColor: colors.inputSurface,
                activeColor: colors.primaryText,
                suffixIconAsset: _visible ? CommonVisibilityIconPath.eye : CommonVisibilityIconPath.eyeCrossed,
                suffixSemanticLabel: _visible ? field.hide_passphrase : field.show_passphrase,
                onSuffixPressed: _checking ? null : () => setState(() => _visible = !_visible),
                onChanged: (_) => setState(() => _match = null),
              ),
              CoconutLayout.spacing_400h,
              _switch(context, _result(path)),
            ],
          ],
        ],
      ),
    );
  });
}
