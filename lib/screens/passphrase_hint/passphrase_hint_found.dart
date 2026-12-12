part of 'passphrase_hint_flows.dart';

Future<String?> _lookup(
  BuildContext context,
  PassphraseHintService service,
  PassphraseHintKeys keys, {
  String? mnemonic,
  String? storageKey,
  bool Function()? stillValid,
  VoidCallback? onSettled,
}) async {
  final result = await service.lookup(keys);
  onSettled?.call();
  if (!context.mounted || !_current(context) || stillValid?.call() == false) return null;
  final notice = t.passphrase_hint.notice;
  switch (result) {
    case HintAbsent():
      await _popup(context, notice.not_found_title, notice.not_found_body);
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
      return _push<String>(context, _Found(record: record, keys: keys, mnemonic: mnemonic, storageKey: storageKey));
  }
  return null;
}

class _Found extends StatefulWidget {
  const _Found({required this.record, required this.keys, this.mnemonic, this.storageKey})
    : assert((mnemonic == null) != (storageKey == null));
  final PassphraseHintRecord record;
  final PassphraseHintKeys keys;
  final String? mnemonic;
  final String? storageKey;

  @override
  State<_Found> createState() => _FoundState();
}

class _FoundState extends State<_Found> {
  final _guess = TextEditingController();
  final _focus = FocusNode();
  bool _visible = false;
  bool _checking = false;
  bool? _match;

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

  Widget _result(String path) {
    final copy = t.passphrase_hint.find;
    if (_match == null) return const SizedBox.shrink();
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
    return _HintPage(
      title: t.passphrase_hint.row_find,
      button: active && _match == true ? (_canRestore ? copy.restore_with : t.confirm) : copy.check,
      onPressed: active && !_checking && _guess.text.isNotEmpty ? _check : null,
      progress: _checking && active ? copy.checking : null,
      children: [
        if (!active)
          _locked(context, care, busy: _checking)
        else ...[
          _HintCard(widget.record),
          CoconutLayout.spacing_300h,
          _line(context, copy.path(path: path)),
          CoconutLayout.spacing_600h,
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
    );
  });
}
