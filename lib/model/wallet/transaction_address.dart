typedef TransactionOutpoint = ({String txid, int vout});

class TransactionAddress {
  final String _address;
  final int _amount;

  /// The address string.
  String get address => _address;

  /// The amount of the address.
  int get amount => _amount;

  /// The previous output spent by this input. Older records only contain an address and amount.
  final TransactionOutpoint? outpoint;

  TransactionAddress(this._address, this._amount, {this.outpoint});

  static final _txidPattern = RegExp(r'^[0-9a-fA-F]{64}$');

  static TransactionOutpoint? readOutpoint(Object? txid, Object? vout) =>
      txid is String && _txidPattern.hasMatch(txid) && vout is int && vout >= 0 && vout <= 0xffffffff
          ? (txid: txid.toLowerCase(), vout: vout)
          : null;

  @override
  bool operator ==(Object other) {
    if (other is TransactionAddress) {
      return address == other.address && amount == other.amount && outpoint == other.outpoint;
    }
    return false;
  }

  @override
  int get hashCode => Object.hash(address, amount, outpoint);
}
