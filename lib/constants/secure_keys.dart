const kSecureStoragePinKey = 'pin';
//const kSecureStorageSignedTransactionDraftPrefix = 'signed_transaction_draft_';

class SecureStorageKeys {
  static const String kSignedTransactionDraftPrefix = 'signed_transaction_draft_';
  static const String yubikeyLock = 'yubikey_lock_v1';
  static const String yubikeyExpiryInvalidated = 'yubikey_expiry_invalidated_v1';
  static const String yubikeyRenewalInvalidated = 'yubikey_renewal_invalidated_v1';

  /// 뒤에 지갑 번호를 붙인다. 휴대폰에 둔 패스프레이즈 힌트 사본
  static const String passphraseHintPrefix = 'passphrase_hint_v1:';
}
