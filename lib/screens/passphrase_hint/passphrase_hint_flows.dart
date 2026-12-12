import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutAppBar, CoconutPopup, CoconutTextField, CoconutToast, CoconutUnderlinedButton;
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/app_info.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/screens/common/hot_wallet_secret_view.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/utils/nfkd_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

part 'passphrase_hint_save.dart';
part 'passphrase_hint_found.dart';
part 'passphrase_hint_widgets.dart';

/// 지갑 정보와 복구 화면은 이 진입점만 부른다. 테스트에서는 [instance]를 바꿔 끼울 수 있다.
class PassphraseHintFlows {
  const PassphraseHintFlows();

  static PassphraseHintFlows instance = const PassphraseHintFlows();

  /// 조회 결과가 분석 기록에 남지 않도록 팝업까지 같은 이름을 쓴다.
  static const String routeName = '/passphrase-hint';

  // 인증이나 서버 응답을 기다리는 동안 같은 화면에서 연속으로 누른 요청은 한 번만 처리한다.
  static final _busy = Expando<bool>();

  Future<T?> _enter<T>(
    BuildContext context,
    Future<T?> Function(PassphraseHintService) run, {
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) async {
    final service = context.read<PassphraseHintService?>();
    if (service == null || _busy[context] == true || !_current(context)) return null;
    _busy[context] = true;
    try {
      return await run(service);
    } catch (_) {
      onSettled?.call();
      if (context.mounted && _current(context) && stillValid?.call() != false) await _unavailable(context);
      return null;
    } finally {
      _busy[context] = null;
    }
  }

  Future<void> openSave(BuildContext context, {required WalletItemBase wallet}) =>
      _enter<void>(context, (service) async {
        if (!wallet.hasLocalKey || wallet.walletBase is! SingleSignatureWalletBase) return;
        final account = _Account(wallet, service);
        final copy = await service.load(wallet.id, protectedKey: account.protectedKey);
        if (!context.mounted || !_current(context)) return;
        await _push<void>(context, _Vault(account: account, copy: copy));
      });

  /// [stillValid]가 false가 되면(지갑을 지우는 중 등) 늦게 온 결과로 화면이나 팝업을 띄우지 않는다.
  /// [onSettled]는 기다림이 끝나 팝업이나 화면을 띄우기 바로 전에 부른다. 부른 화면이 진행 문구를 먼저 내린다
  Future<void> openFind(
    BuildContext context, {
    required WalletItemBase wallet,
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) => _enter<void>(context, stillValid: stillValid, onSettled: onSettled, (service) async {
    if (!wallet.hasLocalKey || wallet.walletBase is! SingleSignatureWalletBase) return;
    final account = _Account(wallet, service);
    final result = await HotWalletSecretView.open(
      context,
      storageKey: account.storageKey,
      show: (plaintext) async {
        final save = plaintext.passphrase.isNotEmpty;
        final keys =
            !save && listEquals(account.path, _basePath)
                ? service.keysFor(account.protectedKey)
                : await _baseKeys(service, Uint8List.fromList(plaintext.mnemonic));
        return (save: save, keys: keys);
      },
    );
    if (result == null || !context.mounted || !_current(context) || stillValid?.call() == false) return;
    if (result.save) {
      onSettled?.call();
      await _push<void>(context, _Vault(account: account, carriedKeys: result.keys));
    } else {
      await _lookup(
        context,
        service,
        result.keys,
        storageKey: account.storageKey,
        stillValid: stillValid,
        onSettled: onSettled,
      );
    }
  });

  /// [stillValid]가 false가 되면(단어를 바꿈, 복구를 시작함 등) 늦게 온 결과로 화면이나 팝업을 띄우지 않는다.
  /// [onSettled]는 [openFind]와 같다
  Future<String?> findForRestore(
    BuildContext context, {
    required String mnemonic,
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) => _enter<String>(context, stillValid: stillValid, onSettled: onSettled, (service) async {
    final keys = await _baseKeys(service, NfkdUtil.encodeNfkd(mnemonic));
    if (!context.mounted || !_current(context) || stillValid?.call() == false) return null;
    return _lookup(context, service, keys, mnemonic: mnemonic, stillValid: stillValid, onSettled: onSettled);
  });
}

class _Account {
  _Account(WalletItemBase wallet, this.service)
    : id = wallet.id,
      storageKey = wallet.hotWalletMetadata!.secureStorageKey,
      path = PassphraseHintService.pathOf(wallet.hotWalletMetadata!.derivationPath),
      protectedKey = PassphraseHintCrypto.accountKey(
        (wallet.walletBase as SingleSignatureWalletBase).keyStore.extendedPublicKey,
      );

  final PassphraseHintService service;
  final int id;
  final String storageKey;
  final List<int> path;
  // 화면을 닫아도 대기열의 prepare가 지갑 xpub에서 복사한 이 값을 사용한다.
  final Uint8List protectedKey;

  Future<HintSaveResult> create(PassphraseHintKeys keys, String hint) async {
    try {
      return await service.create(walletId: id, keys: keys, protectedKey: protectedKey, hint: hint, path: path);
    } catch (_) {
      return const HintSaveFailed();
    }
  }
}

List<int> get _basePath => PassphraseHintService.pathOf(WalletUtility.getDerivationPath(AddressType.p2wpkh, 0));

Future<PassphraseHintKeys> _baseKeys(PassphraseHintService service, Uint8List words) async {
  final base = await _derive(words, '', _basePath);
  try {
    return service.keysFor(base);
  } finally {
    _wipe(base);
  }
}

void _wipe(Uint8List? bytes) => bytes?.fillRange(0, bytes.length, 0);

/// 호출자가 넘긴 니모닉 사본과 isolate에 복제된 바이트를 양쪽에서 지운다.
Future<Uint8List> _derive(Uint8List words, String guess, List<int> path) async {
  Uint8List? passphrase;
  try {
    passphrase = NfkdUtil.encodeNfkd(guess);
    final type = AddressType.p2wpkh;
    final version = NetworkType.currentNetworkType.isTestnet ? type.versionForTestnet : type.versionForMainnet;
    return await compute(_deriveAccount, (words: words, passphrase: passphrase, path: path, version: version));
  } finally {
    _wipe(words);
    _wipe(passphrase);
  }
}

Uint8List _deriveAccount(({Uint8List words, Uint8List passphrase, List<int> path, int version}) input) {
  Seed? seed;
  Uint8List? root;
  HDWallet? node;
  try {
    seed = Seed.fromMnemonic(input.words, passphrase: input.passphrase);
    root = seed.rootSeed;
    node = HDWallet.fromRootSeed(root);
    // 서버에 기록된 강화 인덱스 전체를 사용한다. 기기의 기본 계정으로 대체하지 않는다.
    for (final index in input.path) {
      final parent = node!;
      node = parent.derive(index);
      parent.wipePrivateKey();
    }
    final account = ExtendedPublicKey.fromHdWallet(node!, input.version, node.parentFingerprint);
    try {
      return PassphraseHintCrypto.accountKey(account);
    } finally {
      _wipe(account.chainCode);
      _wipe(account.publicKey);
    }
  } finally {
    node?.wipePrivateKey();
    _wipe(root);
    seed?.wipe();
    _wipe(input.words);
    _wipe(input.passphrase);
  }
}
