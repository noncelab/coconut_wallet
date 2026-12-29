import 'dart:math';

import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/consensus_constants.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/extensions/int_extensions.dart';
import 'package:coconut_wallet/extensions/string_extensions.dart';
import 'package:decimal/decimal.dart';

class UnitUtil {
  static int? satsInRange(int? value) => value != null && value >= 0 && value <= kMaxSupplySats ? value : null;

  static double convertSatoshiToBitcoin(int satoshi) {
    return double.parse(convertSatoshiToBitcoinString(satoshi));
  }

  static String convertSatoshiToBitcoinString(int satoshi) {
    return (satoshi / 100000000.0).toStringAsFixed(8);
  }

  /// 부동 소숫점 연산 시 오차가 발생할 수 있으므로 Decimal 사용
  static int convertBitcoinToSatoshi(double bitcoin) {
    return (Decimal.parse(bitcoin.toString()) * Decimal.parse('100000000')).toDouble().toInt();
  }

  /// double 변환 없이 BTC 문자열을 직접 satoshi(int)로 변환
  /// 부동소수점 오차 없이 정확한 변환을 보장합니다.
  static int? convertBitcoinStringToSatoshi(String bitcoinText) {
    try {
      return (Decimal.parse(bitcoinText) * Decimal.parse('100000000')).toDouble().toInt();
    } catch (_) {
      return null;
    }
  }
}

class BalanceFormatUtil {
  /// 사용자 친화적 형식의 비트코인 잔액 보이기
  /// 예) 1 satoshi -> 0.0000 0001
  static String formatSatoshiToReadableBitcoin(int satoshi, {bool forceEightDecimals = false}) {
    double toBitcoin = UnitUtil.convertSatoshiToBitcoin(satoshi);

    String bitcoinString;
    if (toBitcoin % 1 == 0) {
      bitcoinString = forceEightDecimals ? toBitcoin.toStringAsFixed(8) : toBitcoin.toInt().toString();
    } else {
      bitcoinString = toBitcoin.toStringAsFixed(8);
      if (!forceEightDecimals) {
        bitcoinString = bitcoinString.replaceFirst(RegExp(r'0+$'), '');
      }
    }

    if (bitcoinString == '0') return '0';

    // 소수부가 4자리 초과인 경우 8자리로 패딩 후 포맷
    final parts = bitcoinString.split('.');
    final decimalPart = parts.length > 1 ? parts[1] : '';
    if (decimalPart.length > 4) {
      bitcoinString = '${parts[0]}.${decimalPart.padRight(8, '0')}';
    }

    return bitcoinString.toBtcDisplayString();
  }

  /// BIP21/입력용 BTC 텍스트 포맷팅
  ///
  /// - 항상 소수부는 최대 8자리까지 표현
  /// - 소수부: trailing zero 제거
  /// - 정수부: locale 천단위 구분자
  static String formatSatoshiToBtcInputText(int satoshi) {
    final rawBtcText = UnitUtil.convertSatoshiToBitcoinString(satoshi); // 8자리 고정 문자열
    final normalizedBtcText = rawBtcText.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');

    final parts = normalizedBtcText.split('.');
    final integerPart = parts[0].isEmpty ? '0' : parts[0];
    final formattedIntegerPart = int.parse(integerPart).toThousandsSeparatedString();

    if (parts.length == 1) {
      return formattedIntegerPart;
    }

    return '$formattedIntegerPart${NumberFormatConfig.instance.decimalSeparator}${parts[1]}';
  }

  /// BIP21에서 사용되는 초기 입력 텍스트(표시 형식 포함)
  static String formatSatsToBip21InputText({required BitcoinUnit currentUnit, required int? initialAmountSats}) {
    if (initialAmountSats == null) return '';

    if (currentUnit.isBtcUnit) {
      return formatSatoshiToBtcInputText(initialAmountSats);
    }

    return initialAmountSats.toThousandsSeparatedString();
  }

  /// 포맷된 금액 문자열(회계 표기 포함)을 sats(int)로 변환
  static int? parseAmountTextToSats({required BitcoinUnit currentUnit, required String inputText}) {
    if (currentUnit.isBtcUnit) {
      final amount = inputText.toDoubleSafe();
      if (amount == null) return null;
      return currentUnit.toSatoshi(amount);
    }

    return inputText.toIntSafe();
  }
}

class FakeBalanceUtil {
  /// 가짜 잔액을 지갑 개수만큼 랜덤하게 분배하는 유틸리티 함수
  ///
  /// [fakeBalance] 총 가짜 잔액 (BitcoinUnit에 따라 단위 결정)
  /// [walletCount] 지갑 개수
  /// [unit] 비트코인 단위 (btc 또는 sats)
  ///
  /// Returns: 각 지갑에 할당될 사토시 배열 (0도 허용)
  static List<int> distributeFakeBalance(double fakeBalance, int walletCount, BitcoinUnit unit) {
    if (fakeBalance <= 0 || walletCount <= 0) {
      return List.filled(walletCount, 0);
    }

    int fakeBalanceSats = unit.toSatoshi(fakeBalance);

    final random = Random();

    // 랜덤 가중치 생성
    final List<int> weights = _generateRandomWeights(walletCount, random);
    final int weightSum = weights.reduce((a, b) => a + b);

    final List<int> splits = [];

    // 최소 1사토시씩 보장을 못하는 경우(지갑에 각가 1사토시씩 배분되어있는 상황에서 지갑이 새로 추가된 경우)
    final isInsufficientToSplit = fakeBalance < walletCount;

    // 가중치에 비례하여 분배
    for (int i = 0; i < walletCount; i++) {
      if (isInsufficientToSplit && i == walletCount - 1) {
        splits.add(0);
        break;
      }
      final int share = (fakeBalanceSats * weights[i] / weightSum).floor();
      splits.add(share);
    }

    // 보정: 분할의 총합이 fakeBalanceSats와 다를 수 있으므로 차이분 추가
    final int currentSum = splits.reduce((a, b) => a + b);
    final int diff = fakeBalanceSats - currentSum;

    if (isInsufficientToSplit) {
      // isInsufficientToSplit인 경우 마지막 지갑에는 0을 할당했으므로,
      // 차이분을 마지막 지갑을 제외한 지갑들에 가중치에 비례하여 분배
      if (splits.length > 1 && diff > 0) {
        // 마지막 지갑을 제외한 지갑들의 가중치 합 계산
        final int activeWeightsSum = weights.sublist(0, splits.length - 1).reduce((a, b) => a + b);

        // 가중치에 비례하여 차이분 분배
        int remainingDiff = diff;
        for (int i = 0; i < splits.length - 1; i++) {
          final int share = (diff * weights[i] / activeWeightsSum).floor();
          splits[i] += share;
          remainingDiff -= share;
        }
        // 반올림으로 인한 오차를 랜덤하게 분배
        if (remainingDiff > 0) {
          final randomIndex = random.nextInt(splits.length - 1);
          splits[randomIndex] += remainingDiff;
        }
      } else if (splits.length == 1 && diff > 0) {
        // 지갑이 1개인 경우 해당 지갑에 추가
        splits[0] += diff;
      }
    } else {
      // 일반적인 경우 마지막 지갑에 차이분 추가
      splits[splits.length - 1] += diff;
    }

    return splits;
  }

  static List<int> _generateRandomWeights(int walletCount, Random random) {
    // 1. 균등 분배 (20% 확률)
    if (random.nextDouble() < 0.2) {
      return List.filled(walletCount, 100);
    }

    // 2. 지수 분포 (30% 확률)
    if (random.nextDouble() < 0.5) {
      return List.generate(walletCount, (_) {
        // 지수 분포로 가중치 생성 (1~1000)
        final exponential = -log(random.nextDouble()) * 50;
        return (exponential + 1).toInt().clamp(1, 1000);
      });
    }

    // 3. 균등 분포 (50% 확률)
    return List.generate(walletCount, (_) => random.nextInt(200) + 1);
  }
}
