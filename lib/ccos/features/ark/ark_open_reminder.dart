import 'dart:math';

import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';

/// 이때까지 앱이 열리지 않으면 다음 갱신 예약이 끊기는 때. 확정 대기 중인 채우기와 잡혀 있는 VTXO는 아직 예약 전이라 짧게 잡음
DateTime? arkOpenReminderAt({
  required List<ArkVtxo> vtxos,
  required int tipHeight,
  required int lifetimeBlocks,
  required int windowBlocks,
  required DateTime now,
  bool fillPending = false,
}) {
  int? soonest = fillPending ? windowBlocks : null;
  for (final vtxo in vtxos) {
    final left = vtxo.expiryHeight - tipHeight;
    final blocks =
        vtxo.isLocked ? left - 2 * windowBlocks : max(left - windowBlocks, 0) + lifetimeBlocks - 2 * windowBlocks;
    soonest = soonest == null ? blocks : min(soonest, blocks);
  }
  if (soonest == null) return null;
  if (_testDelaySeconds > 0) return now.add(const Duration(seconds: _testDelaySeconds));
  return now.add(_blockTime * max(soonest, _minBlocks));
}

const _testBlockSeconds = int.fromEnvironment('ARK_TEST_BLOCK_SECONDS');

/// 실기기에서 알림이 울리는지만 보려면 `--dart-define=ARK_TEST_OPEN_REMINDER_SECONDS=60`
const _testDelaySeconds = int.fromEnvironment('ARK_TEST_OPEN_REMINDER_SECONDS');

/// 로컬 regtest처럼 블록이 빨리 쌓이는 환경에서 알림을 확인하려면 `--dart-define=ARK_TEST_BLOCK_SECONDS=5`
const _blockTime = _testBlockSeconds > 0 ? Duration(seconds: _testBlockSeconds) : Duration(minutes: 10);
const _minBlocks = 6;
