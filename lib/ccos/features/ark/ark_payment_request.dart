import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/utils/address_util.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';

/// 아크 지갑에서 보낼 경로
enum ArkPaymentRail { ark, lightningInvoice, lightningAddress, onchain }

enum ArkPaymentRequestKind {
  bitcoinAddress,
  arkAddress,
  lightningInvoice,
  lightningAddress,

  /// A `bitcoin:` URI (BIP21/BIP321), which may carry `ark=` and `lightning=` alongside (or
  /// instead of) an on-chain address.
  bip321,

  /// Recognized but not payable here (BOLT12 offers, LNURL, another network).
  unsupported,
  unknown,
}

/// Why a request can't be paid.
enum ArkPaymentRequestProblem {
  nothingEntered,
  unknown,
  bolt12,
  lnurl,

  /// `name@domain`. Coconut doesn't pay Lightning addresses; ask for an Ark address or a Lightning invoice.
  lightningAddress,
  invoiceNetwork,
  invoiceExpired,
  arkNetwork,

  /// A BIP21 `req-` parameter Coconut doesn't understand; [ArkPaymentRequest.problemDetail] names it.
  requiredParameter,
  invalidBitcoinAddress,
  invalidAmount,
  noMethod,
}

/// One way to pay a request from the Ark balance.
class ArkPaymentOption {
  const ArkPaymentOption(this.rail, this.destination);

  final ArkPaymentRail rail;
  final String destination;
}

/// What a pasted, scanned or typed payment string asks for. bark-ffi doesn't expose bark's own
/// `parse_payment_request`, so Coconut parses it here.
class ArkPaymentRequest {
  const ArkPaymentRequest._({
    required this.kind,
    required this.raw,
    this.bitcoinAddress,
    this.arkAddress,
    this.lightningInvoice,
    this.lightningAddress,
    this.amountSats,
    this.invoiceAmountSats,
    this.invoiceExpiresAt,
    this.problem,
    this.problemDetail,
    this.message,
  });

  final ArkPaymentRequestKind kind;
  final String raw;
  final String? bitcoinAddress;
  final String? arkAddress;
  final String? lightningInvoice;
  final String? lightningAddress;

  /// The amount the request asks for (a BIP321 `amount`, or the invoice's), if any.
  final int? amountSats;

  /// The amount encoded in [lightningInvoice]; null for an amountless invoice.
  final int? invoiceAmountSats;

  /// [lightningInvoice] 만료 시각. 읽지 못하면 null
  final DateTime? invoiceExpiresAt;

  /// Why it can't be paid, for [ArkPaymentRequestKind.unsupported] and [ArkPaymentRequestKind.unknown].
  final ArkPaymentRequestProblem? problem;

  /// What the problem is about, when it names something (a `req-` parameter).
  final String? problemDetail;

  /// BIP21 `message`, 없으면 `label`
  final String? message;

  /// 받는 쪽이 붙인 메모. BIP21 메모가 없으면 인보이스 설명
  String? get memo => message ?? invoiceDescription;

  bool get hasArkOrLightning => arkAddress != null || lightningInvoice != null || lightningAddress != null;

  /// 온체인 주소만 있음(아크 지갑에서 아직 보낼 수 없음)
  bool get isOnchainOnly => bitcoinAddress != null && !hasArkOrLightning;

  /// Whether it can be paid at all (not unsupported or unknown).
  bool get isPayable => kind != ArkPaymentRequestKind.unsupported && kind != ArkPaymentRequestKind.unknown;

  /// The ways to pay it from Ark, cheapest first: an Ark payment, then Lightning, then on-chain.
  List<ArkPaymentOption> get arkOptions => [
    if (arkAddress != null) ArkPaymentOption(ArkPaymentRail.ark, arkAddress!),
    if (lightningInvoice != null) ArkPaymentOption(ArkPaymentRail.lightningInvoice, lightningInvoice!),
    if (lightningAddress != null) ArkPaymentOption(ArkPaymentRail.lightningAddress, lightningAddress!),
    if (bitcoinAddress != null) ArkPaymentOption(ArkPaymentRail.onchain, bitcoinAddress!),
  ];

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static DateTime now() => clock();

  static bool isExpired(DateTime? expiresAt) => expiresAt != null && !clock().isBefore(expiresAt);

  static ArkPaymentRequest parse(String input, NetworkType network) {
    final raw = input.trim();
    final lower = raw.toLowerCase();
    if (raw.isEmpty) {
      return ArkPaymentRequest._(
        kind: ArkPaymentRequestKind.unknown,
        raw: raw,
        problem: ArkPaymentRequestProblem.nothingEntered,
      );
    }
    if (lower.startsWith('bitcoin:')) return _parseBip321(raw, network);

    final withoutScheme = lower.startsWith('lightning:') ? raw.substring('lightning:'.length) : raw;
    final candidate = withoutScheme.trim();
    final candidateLower = candidate.toLowerCase();

    if (candidateLower.startsWith('lno1')) return _unsupported(raw, ArkPaymentRequestProblem.bolt12);
    if (candidateLower.startsWith('lnurl1')) return _unsupported(raw, ArkPaymentRequestProblem.lnurl);
    if (_looksLikeBolt11(candidateLower)) return _parseInvoice(raw, candidateLower, network);
    if (_lightningAddress.hasMatch(candidate)) return _unsupported(raw, ArkPaymentRequestProblem.lightningAddress);
    if (_arkAddress.hasMatch(candidateLower)) return _parseArkAddress(raw, candidateLower, network);
    if (AddressValidator.validateAddress(candidate, network) == null) {
      return ArkPaymentRequest._(
        kind: ArkPaymentRequestKind.bitcoinAddress,
        raw: raw,
        bitcoinAddress: normalizeAddress(candidate),
      );
    }
    return ArkPaymentRequest._(
      kind: ArkPaymentRequestKind.unknown,
      raw: raw,
      problem: ArkPaymentRequestProblem.unknown,
    );
  }

  /// [lightningInvoice]에 담긴 메모(BOLT11 `d` 필드)
  String? get invoiceDescription => lightningInvoice == null ? null : bolt11Description(lightningInvoice!);

  static const _bech32Charset = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';

  /// BOLT11 인보이스의 메모(`d` 필드), 없거나 형식이 틀리면 null. 체크섬·서명은 검사하지 않음
  static String? bolt11Description(String invoice) {
    final bytes = _bolt11Field(invoice, 13);
    if (bytes == null) return null;
    try {
      final text = utf8.decode(bytes).trim();
      return text.isEmpty ? null : text;
    } on FormatException {
      return null;
    }
  }

  /// BOLT11 인보이스의 결제 해시(`p` 필드, hex), 없거나 형식이 틀리면 null
  static String? bolt11PaymentHash(String invoice) {
    final bytes = _bolt11Field(invoice, 1);
    if (bytes == null || bytes.length != 32) return null;
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  /// BOLT11 태그 필드 [type]의 값을 바이트로
  static List<int>? _bolt11Field(String invoice, int type) {
    final lower = invoice.toLowerCase().replaceFirst(RegExp(r'^lightning:'), '');
    final separator = lower.lastIndexOf('1');
    if (separator < 0) return null;
    final data = <int>[];
    for (final char in lower.substring(separator + 1).split('')) {
      final value = _bech32Charset.indexOf(char);
      if (value < 0) return null;
      data.add(value);
    }
    // 타임스탬프 7자, 서명 104자, 체크섬 6자
    final end = data.length - 104 - 6;
    var i = 7;
    while (i + 3 <= end) {
      final fieldType = data[i];
      final length = data[i + 1] * 32 + data[i + 2];
      i += 3;
      if (i + length > end) return null;
      if (fieldType == type) {
        final bytes = <int>[];
        var accumulator = 0;
        var bits = 0;
        for (final value in data.sublist(i, i + length)) {
          accumulator = ((accumulator << 5) | value) & 0xfff;
          bits += 5;
          if (bits >= 8) {
            bits -= 8;
            bytes.add((accumulator >> bits) & 0xff);
          }
        }
        return bytes;
      }
      i += length;
    }
    return null;
  }

  /// The amount of a BOLT11 invoice in sats (rounded up from msat), or null when amountless or
  /// malformed. Only the human-readable part is read; bark checks the rest when paying.
  static const _bech32 = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';

  /// BOLT11 만든 시각 + 만료 시간(`x`, 없으면 3600초). 읽지 못하면 null
  static DateTime? bolt11ExpiresAt(String invoice) {
    final lower = invoice.toLowerCase();
    final data = lower.substring(lower.lastIndexOf('1') + 1);
    final values = [for (final char in data.split('')) _bech32.indexOf(char)];
    const timestampLength = 7;
    const signatureAndChecksumLength = 104 + 6;
    if (values.contains(-1) || values.length < timestampLength + signatureAndChecksumLength) return null;
    int number(Iterable<int> words) => words.fold(0, (sum, word) => sum * 32 + word);
    final created = number(values.take(timestampLength));
    var expirySeconds = 3600;
    var index = timestampLength;
    final end = values.length - signatureAndChecksumLength;
    while (index + 3 <= end) {
      final type = values[index];
      final length = values[index + 1] * 32 + values[index + 2];
      final start = index + 3;
      if (start + length > end) return null;
      if (_bech32[type] == 'x') expirySeconds = number(values.sublist(start, start + length));
      index = start + length;
    }
    return DateTime.fromMillisecondsSinceEpoch((created + expirySeconds) * 1000, isUtc: true);
  }

  static int? bolt11AmountSats(String invoice) {
    final lower = invoice.toLowerCase();
    final prefix = _invoicePrefixes.where(lower.startsWith).firstOrNull;
    final separator = lower.lastIndexOf('1');
    if (prefix == null || separator < prefix.length) return null;
    final amountPart = lower.substring(prefix.length, separator);
    if (amountPart.isEmpty) return null;
    final match = RegExp(r'^([1-9][0-9]*)([munp]?)$').firstMatch(amountPart);
    if (match == null) return null;
    final value = BigInt.parse(match.group(1)!);
    final BigInt msat;
    switch (match.group(2)) {
      case 'm':
        msat = value * BigInt.from(100000000);
      case 'u':
        msat = value * BigInt.from(100000);
      case 'n':
        msat = value * BigInt.from(100);
      case 'p':
        // 1 msat = 10 pico-BTC; a pico amount that isn't a whole msat is invalid.
        if (value % BigInt.from(10) != BigInt.zero) return null;
        msat = value ~/ BigInt.from(10);
      default:
        msat = value * BigInt.from(100000000000);
    }
    return ((msat + BigInt.from(999)) ~/ BigInt.from(1000)).toInt();
  }

  /// The BOLT11 prefix for [network]; Coconut has no signet flavor.
  static String invoicePrefixFor(NetworkType network) {
    if (network == NetworkType.mainnet) return 'lnbc';
    if (network == NetworkType.testnet) return 'lntb';
    return 'lnbcrt';
  }

  // Longest first, so "lnbcrt" isn't read as "lnbc" and "lntbs" as "lntb".
  static const _invoicePrefixes = ['lnbcrt', 'lntbs', 'lnbc', 'lntb'];
  static final _lightningAddress = RegExp(r'^[a-zA-Z0-9._+-]+@[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$');
  static final _arkAddress = RegExp(r'^t?ark1[02-9ac-hj-np-z]{20,}$');

  static bool _looksLikeBolt11(String lower) => _invoicePrefixes.any(lower.startsWith) && lower.contains('1');

  static ArkPaymentRequest _unsupported(String raw, ArkPaymentRequestProblem problem, {String? detail}) =>
      ArkPaymentRequest._(kind: ArkPaymentRequestKind.unsupported, raw: raw, problem: problem, problemDetail: detail);

  static ArkPaymentRequest _parseInvoice(String raw, String invoice, NetworkType network) {
    final prefix = _invoicePrefixes.firstWhere(invoice.startsWith);
    if (prefix != invoicePrefixFor(network)) return _unsupported(raw, ArkPaymentRequestProblem.invoiceNetwork);
    final expiresAt = bolt11ExpiresAt(invoice);
    if (isExpired(expiresAt)) return _unsupported(raw, ArkPaymentRequestProblem.invoiceExpired);
    final amount = bolt11AmountSats(invoice);
    return ArkPaymentRequest._(
      kind: ArkPaymentRequestKind.lightningInvoice,
      raw: raw,
      lightningInvoice: invoice,
      amountSats: amount,
      invoiceAmountSats: amount,
      invoiceExpiresAt: expiresAt,
    );
  }

  static ArkPaymentRequest _parseArkAddress(String raw, String address, NetworkType network) {
    final isMainnetAddress = address.startsWith('ark1');
    if (isMainnetAddress != (network == NetworkType.mainnet)) {
      return _unsupported(raw, ArkPaymentRequestProblem.arkNetwork);
    }
    return ArkPaymentRequest._(kind: ArkPaymentRequestKind.arkAddress, raw: raw, arkAddress: address);
  }

  static ArkPaymentRequest _parseBip321(String raw, NetworkType network) {
    final body = raw.substring('bitcoin:'.length);
    final queryStart = body.indexOf('?');
    final addressPart = Uri.decodeComponent(queryStart == -1 ? body : body.substring(0, queryStart)).trim();
    final params = <String, String>{};
    if (queryStart != -1) {
      for (final pair in body.substring(queryStart + 1).split('&')) {
        if (pair.isEmpty) continue;
        final separator = pair.indexOf('=');
        final key = Uri.decodeQueryComponent(separator == -1 ? pair : pair.substring(0, separator)).toLowerCase();
        final value = separator == -1 ? '' : Uri.decodeQueryComponent(pair.substring(separator + 1));
        params.putIfAbsent(key, () => value);
      }
    }
    // BIP21: a required parameter we don't understand means we can't pay it correctly.
    final unknownRequired = params.keys.where((key) => key.startsWith('req-')).firstOrNull;
    if (unknownRequired != null) {
      return _unsupported(raw, ArkPaymentRequestProblem.requiredParameter, detail: unknownRequired);
    }

    String? bitcoinAddress;
    if (addressPart.isNotEmpty) {
      if (AddressValidator.validateAddress(addressPart, network) != null) {
        return _unsupported(raw, ArkPaymentRequestProblem.invalidBitcoinAddress);
      }
      bitcoinAddress = normalizeAddress(addressPart);
    } else {
      // BIP321 also allows the on-chain address as a parameter named after its human-readable
      // part. bark keys regtest addresses as `tb=`, so accept any of them that is valid here.
      for (final key in const ['bc', 'tb', 'bcrt']) {
        final candidate = params[key]?.trim();
        if (candidate != null && AddressValidator.validateAddress(candidate, network) == null) {
          bitcoinAddress = normalizeAddress(candidate);
          break;
        }
      }
    }

    String? arkAddress;
    final ark = params['ark']?.trim().toLowerCase();
    if (ark != null && _arkAddress.hasMatch(ark) && ark.startsWith('ark1') == (network == NetworkType.mainnet)) {
      arkAddress = ark;
    }

    String? invoice;
    int? invoiceAmount;
    DateTime? invoiceExpiresAt;
    var invoiceExpired = false;
    final lightning = params['lightning']?.trim().toLowerCase();
    if (lightning != null && _looksLikeBolt11(lightning) && lightning.startsWith(invoicePrefixFor(network))) {
      invoiceExpiresAt = bolt11ExpiresAt(lightning);
      invoiceExpired = isExpired(invoiceExpiresAt);
      if (!invoiceExpired) {
        invoice = lightning;
        invoiceAmount = bolt11AmountSats(lightning);
      }
    }

    int? amount;
    final amountText = params['amount'];
    if (amountText != null && amountText.isNotEmpty) {
      final btc = double.tryParse(amountText);
      if (btc == null || btc <= 0) return _unsupported(raw, ArkPaymentRequestProblem.invalidAmount);
      amount = UnitUtil.convertBitcoinToSatoshi(btc);
    }

    if (bitcoinAddress == null && arkAddress == null && invoice == null) {
      return _unsupported(
        raw,
        invoiceExpired ? ArkPaymentRequestProblem.invoiceExpired : ArkPaymentRequestProblem.noMethod,
      );
    }
    return ArkPaymentRequest._(
      kind: ArkPaymentRequestKind.bip321,
      raw: raw,
      bitcoinAddress: bitcoinAddress,
      arkAddress: arkAddress,
      lightningInvoice: invoice,
      amountSats: amount ?? invoiceAmount,
      invoiceAmountSats: invoiceAmount,
      invoiceExpiresAt: invoice == null ? null : invoiceExpiresAt,
      message:
          [
            params['message'],
            params['label'],
          ].map((text) => text?.trim()).where((text) => text?.isNotEmpty == true).firstOrNull,
    );
  }
}
