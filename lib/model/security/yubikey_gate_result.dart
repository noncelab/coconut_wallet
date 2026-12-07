enum YubikeyGateOutcome { passed, cancelled, failed }

/// 보호 동작 하나에 대한 한 번의 답. 저장하거나 다른 동작에 넘기지 않는다.
class YubikeyGateResult {
  const YubikeyGateResult.passed({this.lockOn = false}) : outcome = YubikeyGateOutcome.passed, message = null;
  const YubikeyGateResult.cancelled({this.lockOn = true}) : outcome = YubikeyGateOutcome.cancelled, message = null;
  const YubikeyGateResult.failed({this.message, this.lockOn = false}) : outcome = YubikeyGateOutcome.failed;

  final YubikeyGateOutcome outcome;

  /// 유비키·저장 오류의 사유. 생체/PIN 실패에는 없다.
  final String? message;

  /// 잠금이 켜져 있어 유비키를 물었는지
  final bool lockOn;

  bool get isPassed => outcome == YubikeyGateOutcome.passed;
}
