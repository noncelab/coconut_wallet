part of 'passphrase_hint_flows.dart';

/// 소개와 관리, 다른 소유자는 같은 경로에서 교체한다. 지갑 정보는 마지막 화면이 닫힌 뒤 사본을 다시 읽는다.
class _Vault extends StatefulWidget {
  const _Vault({required this.account, this.copy, this.carriedKeys, this.other});
  final _Account account;
  final HintCache? copy;
  final PassphraseHintKeys? carriedKeys;
  final PassphraseHintRecord? other;

  @override
  State<_Vault> createState() => _VaultState();
}

enum _VaultTask { checking, saving, deleting }

class _VaultState extends State<_Vault> {
  _Account get account => widget.account;
  late HintCache? _copy = widget.copy;
  late PassphraseHintRecord? _other = widget.other;
  HintSetup? _check;
  _VaultTask? _task;

  String? get _progress => switch (_task) {
    _VaultTask.checking || _VaultTask.deleting => t.passphrase_hint.intro.checking,
    _VaultTask.saving => t.passphrase_hint.editor.saving,
    null => null,
  };

  @override
  void initState() {
    super.initState();
    if (_copy != null) _prepare();
  }

  Future<T?> _run<T>(_VaultTask task, Future<T?> Function() job) async {
    if (_task != null) return null;
    setState(() => _task = task);
    try {
      return await job();
    } catch (_) {
      if (mounted && _current(context)) _unavailable(context);
      return null;
    } finally {
      if (mounted) setState(() => _task = null);
    }
  }

  Future<void> _prepare() async {
    final managing = _copy != null;
    final setup = await _run(_VaultTask.checking, () async {
      final keys =
          _copy?.keys ??
          widget.carriedKeys ??
          await HotWalletSecretView.open(
            context,
            authScreenName: PassphraseHintFlows.routeName,
            storageKey: account.storageKey!,
            show: (plain) => _baseKeys(account.service, Uint8List.fromList(plain.mnemonic)),
          );
      if (!mounted || keys == null || (!managing && !_current(context))) return null;
      final result = await account.service.prepare(
        walletId: account.id,
        keys: keys,
        protectedKey: account.protectedKey,
      );
      return (keys, result);
    });
    if (setup == null || !mounted || !_current(context)) return;
    final (keys, result) = setup;
    if (managing) _check = result;
    switch (result) {
      case HintSetupNew():
        if (!managing && await _requireCare(context) && mounted) await _edit(keys);
      case HintSetupMine(:final cache):
        if (!managing) CoconutToast.showToast(context: context, text: t.passphrase_hint.intro.found_mine_toast);
        _adopt(cache);
      case HintSetupOtherOwner(:final record):
        setState(() => _other = record);
      case HintSetupNeedsUpdate():
        await _updateNotice(context);
      case HintSetupUnavailable():
        if (!managing) await _unavailable(context);
    }
  }

  void _adopt(HintCache cache) {
    setState(() {
      _copy = cache;
      _check = HintSetupMine(cache);
    });
  }

  Future<void> _edit(PassphraseHintKeys keys, {String? draft}) async {
    if (_care(context) != _Care.active) return;
    await _push<void>(
      context,
      _Editor(
        account: account,
        keys: keys,
        copy: _copy,
        draft: draft,
        onAdopt: _adopt,
        onOther: (record) => setState(() => _other = record),
      ),
    );
  }

  Future<void> _manage(HintCache copy, _Care displayedCare) async {
    if (_task != null || !_current(context)) return;
    // 'Care+ 보기'에서 구독해도 사본을 자동으로 다시 저장하지 않는다.
    if (displayedCare != _Care.active || _care(context) != _Care.active) {
      await _requireCare(context);
      return;
    }
    if (_check is! HintSetupNew) return _edit(copy.keys);
    final result = await _run(_VaultTask.saving, () => account.create(copy.keys, copy.record.hint));
    if (result == null || !mounted || !_current(context)) return;
    final notice = t.passphrase_hint.notice;
    switch (result) {
      case HintSaved(:final cache):
        _adopt(cache);
        CoconutToast.showToast(context: context, text: t.passphrase_hint.editor.saved_toast);
      case HintSavedElsewhere(:final cache):
        _adopt(cache);
        await _edit(cache.keys, draft: copy.record.hint);
      case HintSaveOtherOwner(:final record):
        setState(() => _other = record);
      case HintSaveNeedsUpdate():
        await _updateNotice(context);
      case HintSaveFailed():
        await _popup(context, notice.save_failed_title, notice.save_failed_body);
    }
  }

  Future<void> _delete() async {
    if (_task != null || !_current(context)) return;
    final copy = t.passphrase_hint.manage;
    final confirmed = await _popup(
      context,
      copy.delete_confirm_title,
      copy.delete_confirm_body,
      cancel: t.cancel,
      action: copy.delete_action,
      destructive: true,
    );
    if (!confirmed || !mounted || !_current(context)) return;
    final result = await _run(
      _VaultTask.deleting,
      () => account.service.delete(walletId: account.id, protectedKey: account.protectedKey),
    );
    if (result == null || !mounted || !_current(context)) return;
    switch (result) {
      case HintDeleteResult.deleted || HintDeleteResult.alreadyGone:
        CoconutToast.showToast(context: context, text: copy.deleted_toast);
        Navigator.pop(context);
      case HintDeleteResult.kept:
        final notice = t.passphrase_hint.notice;
        await _popup(context, notice.delete_failed_title, notice.delete_failed_body);
    }
  }

  @override
  Widget build(BuildContext context) => _listen(context, (care) {
    final other = _other;
    final copy = _copy;
    // 구독이 끝나는 프레임에 이전 카드까지 걷는다. 전환 애니메이션에 남기지 않는다.
    return PopScope(
      canPop: _task == null || _task == _VaultTask.checking,
      child: AnimatedSwitcher(
        key: ValueKey(care),
        duration: safetyReduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300),
        child:
            other != null
                ? _otherOwner(other, care)
                : copy == null
                ? _intro(care)
                : _managePage(copy, care),
      ),
    );
  });

  Widget _intro(_Care care) {
    final copy = t.passphrase_hint.intro;
    final points = copy.points;
    return _HintPage(
      key: const ValueKey('intro'),
      title: copy.title,
      button: copy.write,
      onPressed: _task == null ? _prepare : null,
      progress: _progress,
      children: [
        PremiumChip.builder(
          (badge) =>
              badge == null
                  ? const SizedBox.shrink()
                  : Padding(padding: const EdgeInsets.only(bottom: 16), child: badge),
        ),
        _heading(context, copy.heading),
        CoconutLayout.spacing_600h,
        for (final point in [points.p1, points.p2, points.p3, points.p4].indexed) ...[
          SafetyNumberedRow(number: point.$1 + 1, title: point.$2),
          CoconutLayout.spacing_400h,
        ],
        if (care == _Care.verifying) _line(context, t.passphrase_hint.manage.care_verifying),
      ],
    );
  }

  Widget _managePage(HintCache cache, _Care care) {
    final copy = t.passphrase_hint.manage;
    final missing = _check is HintSetupNew;
    final status = switch (_check) {
      HintSetupMine() => copy.checked_line,
      HintSetupNew() => copy.server_missing_line,
      HintSetupUnavailable() => copy.unchecked_line,
      HintSetupNeedsUpdate() || HintSetupOtherOwner() || null => copy.copy_line,
    };
    return _HintPage(
      key: const ValueKey('manage'),
      title: copy.title,
      button: care == _Care.off ? copy.care_view : (missing ? copy.save_again : copy.edit),
      progress: _progress,
      onPressed: _task != null || care == _Care.verifying ? null : () => _manage(cache, care),
      secondary: CoconutUnderlinedButton(
        text: safetyKoText(copy.delete),
        wrapLabel: true,
        defaultColor: context.coconutColors.dangerText,
        isActive: _task == null,
        onTap: _delete,
      ),
      children: [
        if (care == _Care.active)
          _switch(context, _HintCard(cache.record, key: ValueKey(cache.etag)))
        else
          _locked(context, care, busy: _task != null, showCareLink: false),
        CoconutLayout.spacing_400h,
        _switch(context, missing ? _banner(context, status) : _line(context, status, key: ValueKey(status))),
      ],
    );
  }

  Widget _otherOwner(PassphraseHintRecord record, _Care care) {
    final copy = t.passphrase_hint.other_owner;
    return _HintPage(
      key: const ValueKey('other'),
      title: t.passphrase_hint.intro.title,
      button: t.confirm,
      onPressed: () => Navigator.pop(context),
      children: [
        _heading(context, copy.heading),
        CoconutLayout.spacing_300h,
        _line(context, copy.body),
        CoconutLayout.spacing_600h,
        if (care == _Care.active)
          _HintCard(record)
        else if (care == _Care.verifying)
          _line(context, t.passphrase_hint.manage.care_verifying)
        else ...[
          _line(context, copy.care_note),
          CoconutUnderlinedButton(
            text: safetyKoText(t.passphrase_hint.manage.care_view),
            padding: const EdgeInsets.symmetric(vertical: 4),
            flushStart: true,
            wrapLabel: true,
            onTap: () => _requireCare(context),
          ),
        ],
      ],
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor({
    required this.account,
    required this.keys,
    required this.copy,
    required this.draft,
    required this.onAdopt,
    required this.onOther,
  });
  final _Account account;
  final PassphraseHintKeys keys;
  final HintCache? copy;
  final String? draft;
  final ValueChanged<HintCache> onAdopt;
  final ValueChanged<PassphraseHintRecord> onOther;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late HintCache? _version = widget.copy;
  late final _text = TextEditingController(text: widget.draft ?? _version?.record.hint);
  final _focus = FocusNode();
  // JSON의 c는 항상 ASCII 64바이트다. 길이를 잴 때는 확인값과 수정 토큰을 만들지 않는다.
  static final _checkPlaceholder = '0' * 64;

  late String? _warning = widget.draft == null ? null : t.passphrase_hint.editor.saved_elsewhere_banner;
  bool _saving = false;
  bool _asking = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  int get _room {
    final old = _version?.record;
    final record = PassphraseHintRecord(
      hint: _text.text,
      path: old?.path ?? widget.account.path,
      checkHex: _checkPlaceholder,
      day: PassphraseHintRecord.today(),
      revision: (old?.revision ?? 0) + 1,
    );
    return PassphraseHintCrypto.recordRoom - PassphraseHintCrypto.recordBytes(record);
  }

  bool get _dirty => _text.text != (_version?.record.hint ?? '');

  Future<void> _back() async {
    if (_saving || _asking || !_current(context)) return;
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      _focus.unfocus();
      return;
    }
    if (_dirty) {
      _asking = true;
      final copy = t.passphrase_hint.editor;
      final discard = await _popup(
        context,
        copy.discard_title,
        copy.discard_body,
        action: copy.discard_action,
        destructive: true,
        cancel: copy.keep_writing,
      );
      _asking = false;
      if (!mounted || !discard || !_current(context)) return;
    }
    Navigator.pop(context);
  }

  void _conflict(HintCache cache, String warning) {
    widget.onAdopt(cache);
    setState(() {
      _version = cache;
      _warning = warning;
    });
  }

  void _saved(HintCache cache, String message) {
    widget.onAdopt(cache);
    CoconutToast.showToast(context: context, text: message);
    Navigator.pop(context);
  }

  Future<T> _write<T>(Future<T> Function() write) async {
    setState(() => _saving = true);
    try {
      return await write();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _create() async {
    if (_saving || !_current(context) || _care(context) != _Care.active) return;
    final result = await _write(() => widget.account.create(widget.keys, _text.text));
    if (!mounted || !_current(context)) return;
    final copy = t.passphrase_hint.editor;
    final notice = t.passphrase_hint.notice;
    switch (result) {
      case HintSaved(:final cache):
        _saved(cache, copy.saved_toast);
      case HintSavedElsewhere(:final cache):
        _conflict(cache, copy.saved_elsewhere_banner);
      case HintSaveOtherOwner(:final record):
        widget.onOther(record);
        Navigator.pop(context);
      case HintSaveNeedsUpdate():
        await _updateNotice(context);
      case HintSaveFailed():
        await _popup(context, notice.save_failed_title, notice.save_failed_body);
    }
  }

  Future<void> _save() async {
    if (_saving || _asking || !_current(context) || _care(context) != _Care.active) return;
    if (_text.text.trim().isEmpty || _room < 0) return;
    _focus.unfocus();
    final notice = t.passphrase_hint.notice;
    try {
      final version = _version;
      if (version == null) {
        await _create();
        return;
      }
      final account = widget.account;
      final result = await _write(
        () => account.service.update(
          walletId: account.id,
          protectedKey: account.protectedKey,
          hint: _text.text,
          expectedEtag: version.etag,
        ),
      );
      if (!mounted || !_current(context)) return;
      final copy = t.passphrase_hint.editor;
      switch (result) {
        case HintUpdated(:final cache):
          _saved(cache, copy.edited_toast);
        case HintUpdateConflict(:final cache):
          _conflict(cache, copy.conflict_banner);
        case HintUpdateGone():
          final retry = await _popup(
            context,
            notice.gone_title,
            notice.gone_body,
            action: notice.gone_retry,
            cancel: t.cancel,
          );
          if (mounted && retry && _current(context) && await _requireCare(context) && mounted) await _create();
        case HintUpdateForbidden():
          await _popup(context, notice.forbidden_title, notice.forbidden_body);
        case HintUpdateUnconfirmed():
          await _popup(context, notice.unconfirmed_title, notice.unconfirmed_body);
        case HintUpdateNeedsUpdate():
          await _updateNotice(context);
      }
    } catch (_) {
      if (mounted && _current(context)) await _popup(context, notice.unconfirmed_title, notice.unconfirmed_body);
    }
  }

  @override
  Widget build(BuildContext context) => _listen(context, (care) {
    final copy = t.passphrase_hint.editor;
    final colors = context.coconutColors;
    final active = care == _Care.active;
    final room = _room;
    final canPop = !_saving && !_dirty && MediaQuery.viewInsetsOf(context).bottom == 0;
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: _HintPage(
        title: _version == null ? copy.title_new : copy.title_edit,
        button: _saving ? copy.saving : copy.save,
        onBack: _back,
        onPressed: active && !_saving && room >= 0 && _text.text.trim().isNotEmpty ? _save : null,
        children: [
          if (!active)
            _locked(context, care, busy: _saving)
          else ...[
            _switch(
              context,
              _warning == null
                  ? const SizedBox.shrink()
                  : Column(
                    key: ValueKey(_version!.etag),
                    children: [
                      _banner(context, _warning!, body: copy.replace_body),
                      CoconutLayout.spacing_300h,
                      _HintCard(_version!.record),
                      CoconutLayout.spacing_400h,
                    ],
                  ),
            ),
            CoconutTextField(
              controller: _text,
              focusNode: _focus,
              onChanged: (_) => setState(() {}),
              enabled: !_saving,
              isError: room < 0,
              minLines: 4,
              maxLines: 8,
              textInputType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              enableIMEPersonalizedLearning: false,
              textOverflow: TextOverflow.visible,
              placeholderText: safetyKoText(copy.placeholder),
              backgroundColor: colors.inputSurface,
              activeColor: colors.primaryText,
            ),
            CoconutLayout.spacing_200h,
            Text(
              safetyKoText(room < 0 ? copy.over(n: -room) : copy.room(n: room, m: room ~/ 3)),
              style: CoconutTypography.body3_12.setColor(room < 0 ? colors.dangerText : colors.secondaryText),
            ),
            CoconutLayout.spacing_400h,
            Text(safetyKoText(copy.note), style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
          ],
        ],
      ),
    );
  });
}
