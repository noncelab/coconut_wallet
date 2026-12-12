import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/wallet_add_service.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/third_party_util.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/bb_qr_scan_data_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/composed_scan_data_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/extended_pub_key_qr_scan_data_handler.dart';
import 'package:flutter/material.dart';
import 'package:ur/ur.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/bc_ur_qr_scan_data_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/coconut_wallet_add_qr_scan_data_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/descriptor_qr_scan_data_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/i_qr_scan_data_handler.dart';

const String className = 'WalletAddScannerViewModel';

class WalletAddScannerViewModel extends ChangeNotifier {
  final WalletImportSource _walletImportSource;
  final WalletProvider _walletProvider;
  final WalletAddService _walletAddService = WalletAddService();
  final PreferenceProvider _preferenceProvider;
  late final IQrScanDataHandler<Object> _qrDataHandler;

  WalletAddScannerViewModel(this._walletImportSource, this._walletProvider, this._preferenceProvider) {
    switch (_walletImportSource) {
      case WalletImportSource.coconutVault:
        _qrDataHandler = CoconutWalletAddQrScanDataHandler();
        break;
      case WalletImportSource.keystone:
      case WalletImportSource.jade:
        _qrDataHandler = BcUrQrScanDataHandler(expectedUrType: [UrType.cryptoAccount, UrType.accountDescriptor]);
        break;
      case WalletImportSource.seedSigner:
        _qrDataHandler = ComposedScanDataHandler([
          DescriptorQrScanDataHandler(),
          BcUrQrScanDataHandler(expectedUrType: [UrType.cryptoAccount, UrType.accountDescriptor]),
        ]);
        break;
      case WalletImportSource.krux:
        _qrDataHandler = DescriptorQrScanDataHandler();
        break;
      case WalletImportSource.passport:
        // 패스포트는 지갑 정보(JSON)를 UR bytes 타입으로 인코딩하여 전달한다.
        _qrDataHandler = BcUrQrScanDataHandler(expectedUrType: [UrType.bytes]);
        break;
      case WalletImportSource.coldCard:
        // 지갑 추가에는 ColdCard의 지갑 export(BBQR JSON)만 받는다. P(PSBT)·T(transaction)은 지갑 정보가 아니다.
        _qrDataHandler = BbQrScanDataHandler(allowedDataTypes: const {'J'});
        break;
      case WalletImportSource.extendedPublicKey:
      // UI 진입 경로는 extendedPublicKey뿐이다. descriptor는 스캔 결과로만 결정되는 저장 출처 값이며,
      // 진입 소스로 오는 경로는 없지만 enum 호환을 위해 같은 구성을 유지한다.
      case WalletImportSource.descriptor:
        _qrDataHandler = ComposedScanDataHandler([DescriptorQrScanDataHandler(), ExtendedPublicKeyQrScanDataHandler()]);
        break;
      case WalletImportSource.bitbox02:
      case WalletImportSource.trezor:
        throw UnsupportedError('${_walletImportSource.displayName} does not support QR wallet import');
    }
  }

  IQrScanDataHandler<Object> get qrDataHandler => _qrDataHandler;

  bool get isExtendedPublicKeyScanned => switch (_qrDataHandler) {
    ComposedScanDataHandler(:final selectedHandler) => selectedHandler is ExtendedPublicKeyQrScanDataHandler,
    _ => false,
  };
  int? get fakeBalanceTotalAmount => _preferenceProvider.fakeBalanceTotalAmount;

  /// 스캔·붙여넣기 결과를 지갑으로 읽기만 한다. 지갑 목록은 건드리지 않는다
  WatchOnlyWallet buildWallet(Object additionInfo, {bool? isExtendedPublicKey, String? masterFingerPrint}) {
    if (additionInfo is WatchOnlyWallet) return additionInfo;
    final importSource =
        additionInfo is String &&
                isExtendedPublicKey != true &&
                _walletImportSource == WalletImportSource.extendedPublicKey
            ? WalletImportSource.descriptor
            : _walletImportSource;
    final name = getNextThirdPartyWalletName(importSource, _walletProvider.walletItemList.map((e) => e.name).toList());
    if (additionInfo is UR) {
      return additionInfo.type == UrType.bytes.value
          ? _walletAddService.createWalletFromUrBytes(walletImportSource: importSource, ur: additionInfo, name: name)
          : _walletAddService.createWalletFromUrCryptoAccount(
            walletImportSource: importSource,
            ur: additionInfo,
            name: name,
          );
    } else if (additionInfo is String) {
      return isExtendedPublicKey == true
          ? _walletAddService.createExtendedPublicKeyWallet(additionInfo, name, masterFingerPrint)
          : _walletAddService.createWalletFromDescriptor(
            descriptor: additionInfo,
            name: name,
            walletImportSource: importSource,
          );
    } else if (additionInfo is Map<String, dynamic>) {
      return _walletAddService.createBbQrWallet(walletImportSource: importSource, json: additionInfo, name: name);
    }
    throw 'Unknown additionInfo type: ${additionInfo.runtimeType}';
  }

  Future<ResultOfSyncFromVault> addWallet(
    Object additionInfo, {
    bool? isExtendedPublicKey,
    String? masterFingerPrint,
  }) async {
    const methodName = 'addWallet';

    try {
      final wallet = buildWallet(
        additionInfo,
        isExtendedPublicKey: isExtendedPublicKey,
        masterFingerPrint: masterFingerPrint,
      );
      return additionInfo is WatchOnlyWallet
          ? await _walletProvider.syncFromCoconutVault(wallet)
          : await _walletProvider.syncFromThirdParty(wallet);
    } catch (e) {
      Logger.error('$className.$methodName: addWallet failed: ${e.runtimeType}');
      rethrow;
    }
  }
}
