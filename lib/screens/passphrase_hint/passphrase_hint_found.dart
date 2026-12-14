part of 'passphrase_hint_flows.dart';

Future<void> _lookup(
  BuildContext context,
  PassphraseHintService service,
  PassphraseHintKeys keys, {
  required WalletImportSource source,
  bool Function()? stillValid,
  VoidCallback? onSettled,
}) async {
  final result = await service.lookup(keys);
  onSettled?.call();
  if (!context.mounted || !_current(context) || stillValid?.call() == false) return;
  switch (result) {
    case HintAbsent():
      final scan = t.passphrase_hint.scan;
      await _popup(context, scan.not_found_title, scan.not_found_body);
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
        if (!view || !context.mounted || !await _requireCare(context)) return;
      }
      if (!context.mounted || !_current(context) || stillValid?.call() == false) return;
      await _push<void>(context, _Found(record: record, keys: keys, source: source));
  }
}

class _Found extends StatefulWidget {
  const _Found({required this.record, required this.keys, required this.source});
  final PassphraseHintRecord record;
  final PassphraseHintKeys keys;

  /// 답을 치지 않고 이 기기에서 지갑을 읽어 확인한다
  final WalletImportSource source;

  @override
  State<_Found> createState() => _FoundState();
}

class _FoundState extends State<_Found> {
  bool _checking = false;
  bool? _match;
  WatchOnlyWallet? _read;

  static Uint8List? _keyOf(WatchOnlyWallet wallet) {
    final single = _single(wallet);
    return single == null ? null : PassphraseHintCrypto.accountKey(single.keyStore.extendedPublicKey);
  }

  Future<void> _readCheck() async {
    if (_checking || !_current(context) || _care(context) != _Care.active) return;
    final wallet = await PassphraseHintFlows.readWallet(context, widget.source, base: false);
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

  Widget _result() {
    if (_match == null) return const SizedBox.shrink();
    final scan = t.passphrase_hint.scan;
    final connected = _connected(widget.source);
    return _match == true
        ? _banner(
          context,
          connected ? scan.match_connect : scan.match_scan,
          success: true,
          body: connected ? scan.match_note_connect : scan.match_note_scan,
        )
        : _banner(context, connected ? scan.miss_connect : scan.miss_scan);
  }

  @override
  Widget build(BuildContext context) => _listen(context, (care) {
    final copy = t.passphrase_hint.find;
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
            active && _match == true ? scan.add_wallet : (_connected(source) ? scan.check_connect : scan.check_scan),
        onPressed: !active || _checking ? null : (_match == true ? _add : _readCheck),
        progress: _checking && active ? copy.checking : null,
        children: [
          if (!active)
            _locked(context, care, busy: _checking)
          else ...[
            _HintCard(widget.record),
            CoconutLayout.spacing_300h,
            _line(context, copy.path(path: path)),
            CoconutLayout.spacing_600h,
            ..._steps(context, scan.step_open, source),
            _switch(context, _result()),
          ],
        ],
      ),
    );
  });
}
