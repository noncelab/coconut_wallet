import 'dart:convert';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';

/// 핫월렛 온체인 잔액을 아크로 채울 때(보딩) 보낼 주소. 주소가 [expiryHeight]와 [userPubkey]를 담고 있어 보딩 등록 때 같이 넘김
class ArkBoardFunding {
  const ArkBoardFunding({required this.address, required this.expiryHeight, required this.userPubkey, this.barkInfo});

  final String address;
  final int expiryHeight;
  final String userPubkey;

  /// bark가 준 원본. 서버 공동 서명 세션이 들어 있어 보딩 등록 때 그대로 넘김
  final bark.BoardFundingInfo? barkInfo;
}

/// 아크 서버의 보딩 한도
class ArkBoardTerms {
  const ArkBoardTerms({
    required this.minAmountSats,
    required this.maxAmountSats,
    required this.requiredConfirmations,
    this.vtxoLifetimeBlocks,
  });

  /// P2TR 출력의 더스트 한도, 이보다 작으면 보딩 자체가 안 됨
  static const int dustLimitSats = 330;

  final int minAmountSats;
  final int? maxAmountSats;

  /// 아크 잔액이 되기까지 필요한 블록 확정 수
  final int requiredConfirmations;

  /// 갱신한 VTXO가 만료되기까지의 블록 수
  final int? vtxoLifetimeBlocks;

  int get minimumSats => minAmountSats > dustLimitSats ? minAmountSats : dustLimitSats;

  bool allows(int amountSats) => amountSats >= minimumSats && (maxAmountSats == null || amountSats <= maxAmountSats!);
}

/// 아크가 만든 핫월렛 거래 ID 목록. 거래 상세 안내 카드에 씀
class ArkTxids {
  ArkTxids(this._key, [SharedPrefsRepository? prefs]) : _prefs = prefs ?? SharedPrefsRepository();

  final String _key;
  final SharedPrefsRepository _prefs;
  static const _keep = 50;

  List<String> _read() {
    final encoded = _prefs.getStringOrNull(_key);
    if (encoded == null || encoded.isEmpty) return const [];
    return (jsonDecode(encoded) as List).cast<String>();
  }

  bool contains(String txid) => _read().contains(txid);

  Future<void> add(String txid) async {
    final txids = [..._read().where((known) => known != txid), txid];
    final kept = txids.length > _keep ? txids.sublist(txids.length - _keep) : txids;
    await _prefs.setString(_key, jsonEncode(kept));
  }
}

/// 채우기 거래 ID. RBF로 바뀐 거래는 bark가 보딩으로 알아보지 못해 수수료 올리기를 막음
class ArkBoardFundingTxids extends ArkTxids {
  ArkBoardFundingTxids([SharedPrefsRepository? prefs]) : super(SharedPrefKeys.kArkBoardFundingTxids, prefs);
}

/// 서버 없이 출금 수수료를 bark 내장 지갑으로 옮긴 거래 ID
class ArkExitFeeTxids extends ArkTxids {
  ArkExitFeeTxids([SharedPrefsRepository? prefs]) : super(SharedPrefKeys.kArkExitFeeTxids, prefs);
}

/// 서버 없이 출금 뒤 남은 수수료를 돌려준 거래 ID
class ArkExitFeeReturnTxids extends ArkTxids {
  ArkExitFeeReturnTxids([SharedPrefsRepository? prefs]) : super(SharedPrefKeys.kArkExitFeeReturnTxids, prefs);
}

/// 서버 없이 출금으로 꺼낸 비트코인을 받는 지갑으로 옮긴 거래 ID
class ArkExitClaimTxids extends ArkTxids {
  ArkExitClaimTxids([SharedPrefsRepository? prefs]) : super(SharedPrefKeys.kArkExitClaimTxids, prefs);
}
