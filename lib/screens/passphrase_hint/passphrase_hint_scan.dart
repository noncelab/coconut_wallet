part of 'passphrase_hint_flows.dart';

const _hardened = 0x80000000;

bool _connected(WalletImportSource source) =>
    source == WalletImportSource.trezor || source == WalletImportSource.bitbox02;

/// v1.2.0 전에 UR crypto-account로 가져와 저장한 지갑일 수 있는 출처(스캐너가 createWalletFromUrCryptoAccount로 보내는 기기)
bool _legacyUr(WalletItemBase wallet) => const {
  WalletImportSource.keystone,
  WalletImportSource.jade,
  WalletImportSource.seedSigner,
}.contains(wallet.walletImportSource);

/// 계정 키로 볼 수 있는 싱글시그 지갑의 경로(강화 인덱스 셋).
/// 앱이 쓰는 경로와 키에 남은 깊이·자식 번호가 어긋나면(다른 계정의 xpub 등) null.
/// [legacyUr]: 저장된 예전 UR 지갑은 자식 번호가 0으로 남아 있다(wallet_add_service.dart:78의 보정 이전, 마이그레이션 없음).
/// 열쇠는 공개키와 체인코드만 쓰므로 그 지갑에 한해 받아들인다. 새로 읽은 지갑과 xpub, 디스크립터 지갑은 엄격하게 본다
List<int>? _accountPath(SingleSignatureWalletBase wallet, {bool legacyUr = false}) {
  final List<int> path;
  try {
    path = PassphraseHintService.pathOf(wallet.derivationPath);
  } catch (_) {
    return null;
  }
  if (path.length != 3 || path.any((index) => index < _hardened)) return null;
  final key = wallet.keyStore.extendedPublicKey;
  return key.depth == 3 && (key.index == path.last || (legacyUr && key.index == 0)) ? path : null;
}

/// 보관함 열쇠를 만들 수 있는 기본 지갑인지(규칙 9): 네이티브 세그윗 기본 계정
bool _isBase(SingleSignatureWalletBase wallet, {bool legacyUr = false}) =>
    wallet.addressType == AddressType.p2wpkh && listEquals(_accountPath(wallet, legacyUr: legacyUr), _basePath);

SingleSignatureWallet? _single(WatchOnlyWallet wallet) {
  if (wallet.walletType != WalletType.singleSignature) return null;
  try {
    return SingleSignatureWallet.fromDescriptor(wallet.descriptor);
  } catch (_) {
    return null;
  }
}

/// 기기마다 쓰던 지갑 추가 화면을 읽기 전용으로 연다. 읽은 지갑은 목록에 넣지 않는다.
/// 연결형 기기는 이전 세션을 이어 쓰지 않고 새로 연결해 xpub을 다시 읽는다
Future<WatchOnlyWallet?> _readFromDevice(BuildContext context, WalletImportSource source, {required bool base}) async {
  final Widget page;
  switch (source) {
    case WalletImportSource.bitbox02:
      page = BitBox02ConnectScreen(importSource: source, readOnly: true);
    case WalletImportSource.trezor:
      final transport =
          defaultTargetPlatform == TargetPlatform.android
              ? await TrezorTransportSelectScreen.showSelectionSheet(context, screenName: PassphraseHintFlows.routeName)
              : TrezorTransport.ble;
      if (transport == null || !context.mounted) return null;
      page =
          transport == TrezorTransport.usb
              ? const TrezorUsbConnectScreen(readOnly: true)
              : const TrezorBleConnectScreen(readOnly: true);
    default:
      // 디스크립터를 붙여 넣어 만든 지갑은 카메라로 읽을 QR이 없다. 붙여넣기는 확장 공개키 화면에만 있다
      final scanSource = source == WalletImportSource.descriptor ? WalletImportSource.extendedPublicKey : source;
      page = CustomLoadingOverlay(
        child: WalletAddScannerScreen(importSource: scanSource, readOnly: true, askFingerprint: !base),
      );
  }
  final result = await _push<Object>(context, page);
  return result is WatchOnlyWallet ? result : null;
}

List<Widget> _steps(BuildContext context, String open, WalletImportSource source) {
  final copy = t.passphrase_hint.read;
  final steps = _connected(source) ? [open, copy.step_connect] : [open, copy.step_export, copy.step_scan];
  return [
    for (final step in steps.indexed) ...[
      SafetyNumberedRow(number: step.$1 + 1, title: step.$2),
      CoconutLayout.spacing_400h,
    ],
  ];
}

/// 보기 전용 지갑의 첫 저장: 패스프레이즈 없는 지갑을 기기에서 읽고(needBase) 확인한 뒤(baseCheck) 보관함을 연다.
/// 읽은 지갑은 열쇠를 만드는 데만 쓰고 어디에도 남기지 않는다
class _BaseLink extends StatefulWidget {
  const _BaseLink({required this.account});
  final _Account account;

  @override
  State<_BaseLink> createState() => _BaseLinkState();
}

class _BaseLinkState extends State<_BaseLink> {
  _Account get account => widget.account;
  SingleSignatureWallet? _base;
  String? _error;
  bool _busy = false;

  Future<void> _read() async {
    if (_busy || !_current(context)) return;
    final wallet = await PassphraseHintFlows.readWallet(context, account.source, base: true);
    if (!mounted || wallet == null) return;
    final copy = t.passphrase_hint.base;
    final single = _single(wallet);
    String? error;
    if (single != null &&
        listEquals(PassphraseHintCrypto.accountKey(single.keyStore.extendedPublicKey), account.protectedKey)) {
      error = copy.same_wallet;
    } else if (single == null || !_isBase(single)) {
      error = copy.unsupported(path: PassphraseHintService.pathText(_basePath));
    }
    setState(() {
      _error = error;
      _base = error == null ? single : null;
    });
  }

  Future<void> _confirm() async {
    final base = _base;
    if (base == null || _busy || !_current(context)) return;
    setState(() => _busy = true);
    try {
      final key = PassphraseHintCrypto.accountKey(base.keyStore.extendedPublicKey);
      final keys = account.service.keysFor(key);
      _wipe(key);
      final setup = await account.service.prepare(walletId: account.id, keys: keys, protectedKey: account.protectedKey);
      if (!mounted || !_current(context)) return;
      switch (setup) {
        case HintSetupNeedsUpdate():
          await _updateNotice(context);
        case HintSetupUnavailable():
          await _unavailable(context);
        case HintSetupNew() || HintSetupMine() || HintSetupOtherOwner():
          if (setup is HintSetupMine) {
            CoconutToast.showToast(context: context, text: t.passphrase_hint.intro.found_mine_toast);
          }
          final route = CupertinoPageRoute<void>(
            settings: _settings,
            builder:
                (_) => _Vault(
                  account: account,
                  copy: setup is HintSetupMine ? setup.cache : null,
                  carriedKeys: keys,
                  other: setup is HintSetupOtherOwner ? setup.record : null,
                ),
          );
          // 부른 화면은 보관함이 닫힐 때까지 기다렸다가 행을 다시 읽는다
          Navigator.of(context).pushReplacement<void, Future<void>>(route, result: route.popped);
      }
    } catch (_) {
      if (mounted && _current(context)) await _unavailable(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final base = _base;
    return PopScope(
      canPop: base == null && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) setState(() => _base = null);
      },
      child: _switch(context, base == null ? _need() : _check(base)),
    );
  }

  Widget _need() {
    final copy = t.passphrase_hint.base;
    final read = t.passphrase_hint.read;
    final error = _error;
    return _HintPage(
      key: const ValueKey('need'),
      title: copy.title,
      button: _connected(account.source) ? read.connect : read.scan,
      onPressed: _read,
      children: [
        Text(safetyKoText(copy.lead), style: CoconutTypography.body1_16.setColor(context.coconutColors.primaryText)),
        CoconutLayout.spacing_600h,
        ..._steps(context, copy.step_open, account.source),
        _line(context, copy.note),
        CoconutLayout.spacing_400h,
        _switch(context, error == null ? const SizedBox.shrink() : _banner(context, error)),
      ],
    );
  }

  Widget _check(SingleSignatureWallet base) {
    final copy = t.passphrase_hint.base;
    final colors = context.coconutColors;
    final small = CoconutTypography.body3_12.setColor(colors.secondaryText);
    final mfp = base.keyStore.masterFingerprint;
    return _HintPage(
      key: const ValueKey('check'),
      title: copy.check_title,
      button: copy.check_confirm,
      onPressed: _busy ? null : _confirm,
      progress: _busy ? t.passphrase_hint.intro.checking : null,
      secondary: CoconutUnderlinedButton(
        text: safetyKoText(copy.check_retry),
        wrapLabel: true,
        isActive: !_busy,
        onTap: () => setState(() => _base = null),
      ),
      children: [
        _panel(context, [
          Text(safetyKoText(copy.check_label), style: small),
          CoconutLayout.spacing_200h,
          Text(
            base.keyStore.extendedPublicKey.serialize(),
            style: CoconutTypography.body2_14_Number.setColor(colors.primaryText),
          ),
          if (mfp.isNotEmpty && mfp != WalletAddService.masterFingerprintPlaceholder) ...[
            CoconutLayout.spacing_200h,
            Text(safetyKoText(copy.check_fingerprint(mfp: formatMfp(mfp))), style: small),
          ],
        ]),
        CoconutLayout.spacing_400h,
        _banner(context, copy.check_differs, success: true, body: copy.check_note),
      ],
    );
  }
}
