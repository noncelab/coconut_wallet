import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const receiveAmountTestAddress = 'bcrt1qh22yl57ys0vaaln9nfp4zczj2fshjnl6gnsh66';

class _Wallet extends Fake implements WalletItemBase {
  @override
  int get id => 1;
  @override
  String get name => '코코넛 지갑';
}

class ReceiveAmountWalletProvider extends Fake with ChangeNotifier implements WalletProvider {
  @override
  List<WalletItemBase> get walletItemList => [_Wallet()];
  @override
  WalletAddress getReceiveAddress(int walletId) =>
      WalletAddress(receiveAmountTestAddress, "m/84'/1'/0'/0/0", 0, false, false, 0, 0, 0);
}
