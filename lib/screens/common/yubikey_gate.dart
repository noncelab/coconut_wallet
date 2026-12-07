import 'dart:async';

import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_gate_result.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/common/yubikey_connection.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/widgets/common/dialogs/dialog.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

export 'package:coconut_wallet/model/security/yubikey_gate_result.dart';

/// 게이트가 생체/PIN 단계에 넘기는 것.
///
/// - [isCurrent]: 생체 인증의 답을 받은 뒤 PIN을 띄우기 전에 묻는다. 이미 끝난 시도라면 아무것도 띄우지 않는다.
/// - [openedSheet]: 자기 화면(PIN 시트)을 올린 바로 그 자리에서 부른다. 취소되면 게이트는 이렇게 알린 화면만 닫는다.
typedef YubikeyLocalStep = ({bool Function() isCurrent, VoidCallback openedSheet});

/// 유비키 잠금이 켜져 있으면 기존 생체/PIN 앞에서 등록한 유비키를 묻는다.
///
/// 통과는 그 호출의 반환값일 뿐이다. 저장하지 않고 다른 동작에 넘기지 않는다.
class YubikeyGate {
  YubikeyGate._();

  static YubikeyLockService _service = YubikeyLockService.instance;
  static YubikeyLockService get service => _service;

  @visibleForTesting
  static set service(YubikeyLockService value) => _service = value;

  /// 애플 NFC 시트가 내려가 앱이 돌아오기를 기다리는 상한 (실기기에서 조정)
  @visibleForTesting
  static Duration closeLimit = const Duration(seconds: 5);

  static _GateAttempt? _active;

  /// 앱 시작, 핫월렛 서명, 보기 전용 전송용.
  ///
  /// [local]은 기존 생체/PIN이고, 넘기지 않으면 공통 인증기를 쓴다.
  /// 잠금이 꺼져 있거나 만료로 멈췄으면 지금처럼 [local]만 실행한다. [localWhenOff]가 false면 인증 없이 통과한다.
  /// 호출 화면이 살아 있고 맨 위에 있는지는 게이트가 본다. [isCurrent]는 같은 지갑·거래 같은 추가 조건이다.
  /// [beforeKey]는 유비키 창이 뜨기 전에 호출 화면이 입력을 가릴 기회이고, [cancelled]는 호출자의 취소 신호다.
  static Future<YubikeyGateResult> run(
    BuildContext context, {
    Future<bool> Function(YubikeyLocalStep step)? local,
    bool Function()? isCurrent,
    bool localWhenOff = true,
    Future<void> Function()? beforeKey,
    bool retryingKey = false,
    Future<void>? cancelled,
    VoidCallback? onConnectionSheetOpened,
  }) async {
    final authenticate = local ?? _appAuthentication(context);
    // 읽는 동안 앱을 나갔다 온 것도 놓치지 않도록 첫 await 전부터 기록한다.
    final attempt = _GateAttempt(context, isCurrent, cancelled);
    final YubikeyLockState state;
    try {
      state = await service.read();
    } on YubikeyStorageException {
      attempt.end();
      return YubikeyGateResult.failed(message: t.yubikey_lock.errors.storage_error);
    }
    if (!state.isEnabled) {
      // 지금 동작 그대로: 한 번에 하나·백그라운드 무효화·맨 위 확인을 걸지 않는다.
      attempt.end();
      if (!localWhenOff) return const YubikeyGateResult.passed();
      // 잠금을 읽는 동안 호출 화면이 사라졌으면 생체/PIN을 띄울 곳이 없다.
      if (!context.mounted) return const YubikeyGateResult.cancelled(lockOn: false);
      final passed = await AppGuard.runWithoutPrivacyScreen(() => authenticate(_unguardedStep));
      return passed ? const YubikeyGateResult.passed() : const YubikeyGateResult.failed();
    }
    return _guarded(attempt, () async {
      await beforeKey?.call();
      await attempt.untilResumed();
      if (!context.mounted || !attempt.atCheckpoint()) return const YubikeyGateResult.cancelled();
      final bool verified;
      try {
        verified = await runYubikeyConnection<bool>(
          context,
          platform: service.platform,
          isCurrent: attempt.alive,
          slowEntrance: retryingKey,
          onSheetOpened: onConnectionSheetOpened,
          run: (connection) async {
            attempt.connection = connection;
            await attempt.untilResumed();
            final verified = await service.authenticateKey(
              ios: connection.ios,
              isCurrent: connection.isCurrent,
              onStarted: connection.onStarted,
            );
            // 통과했을 때만 창이 다 내려가기를 기다려 생체/PIN으로 넘어간다.
            // 아니면 실행부가 닫으면서 닫기 버튼으로 끝난 것인지 확인한다.
            if (verified) await attempt.closeConnection(connection);
            return verified;
          },
        );
      } finally {
        attempt.connection = null;
      }
      if (!attempt.atCheckpoint()) return const YubikeyGateResult.cancelled();
      if (!verified) return YubikeyGateResult.failed(message: t.yubikey_lock.errors.wrong_key, lockOn: true);
      if (await attempt.runLocal(authenticate)) return const YubikeyGateResult.passed(lockOn: true);
      // 앱을 나갔거나 호출 화면이 덮였으면 조용히 끝낸다. 실패 안내는 사용자가 보고 있는 인증 실패에만 쓴다.
      return attempt.atCheckpoint()
          ? const YubikeyGateResult.failed(lockOn: true)
          : const YubikeyGateResult.cancelled();
    });
  }

  /// 공통 인증기로 하는 기존 생체/PIN. 유비키를 물은 시도에서는 끝난 시도가 PIN을 띄우지 않고, 띄운 PIN 시트를 게이트가 안다.
  static Future<bool> Function(YubikeyLocalStep step) _appAuthentication(BuildContext context) =>
      (step) =>
          FlutterHotWalletAuthenticator(
            context,
            isCurrent: step.isCurrent,
            onPinSheetOpened: step.openedSheet,
          ).authenticate();

  /// 잠금이 꺼져 있을 때의 생체/PIN: 게이트가 끼어들지 않는다.
  static final YubikeyLocalStep _unguardedStep = (isCurrent: () => true, openedSheet: () {});

  /// 잠금 레코드를 바꾸는 동작(끄기, 키 삭제, 만료 멈춤 확인, 복구 코드 교체, 키 추가)용.
  ///
  /// 유비키(또는 [recoveryCode]) 확인, 생체/PIN, 최신 레코드 대조, 저장은 [change]가 부르는 서비스가 한 시도로 한다.
  /// 게이트의 취소는 생체/PIN이 끝날 때까지만 걸린다. 그 뒤(새 코드 재입력, 새 키 등록)는 호출 화면의 규칙을 따른다.
  /// 복구 코드가 틀렸거나 대기 중이면 [YubikeyRecoveryException]을 그대로 던진다.
  static Future<YubikeyGateResult> confirm(
    BuildContext context, {
    required Future<bool> Function(YubikeyLockConfirmation confirmation) change,
    Future<bool> Function(YubikeyLocalStep step)? local,
    String? recoveryCode,
    bool Function()? isCurrent,
    Future<void>? cancelled,
    VoidCallback? onConnectionSheetOpened,
  }) {
    final authenticate = local ?? _appAuthentication(context);
    final attempt = _GateAttempt(context, isCurrent, cancelled);
    return _guarded(attempt, () async {
      Future<bool> authenticateLocal() async {
        final passed = await attempt.runLocal(authenticate);
        attempt.stopWatching();
        return passed;
      }

      final bool changed;
      if (recoveryCode != null) {
        changed = await change(
          YubikeyLockConfirmation.recovery(
            code: recoveryCode,
            authenticateLocal: authenticateLocal,
            isCurrent: attempt.alive,
          ),
        );
      } else {
        await attempt.untilResumed();
        if (!context.mounted || !attempt.atCheckpoint()) return const YubikeyGateResult.cancelled();
        try {
          changed = await runYubikeyConnection<bool>(
            context,
            platform: service.platform,
            isCurrent: attempt.alive,
            onSheetOpened: onConnectionSheetOpened,
            run: (connection) async {
              attempt.connection = connection;
              await attempt.untilResumed();
              return change(
                YubikeyLockConfirmation.key(
                  ios: connection.ios,
                  onStarted: connection.onStarted,
                  // 키 단계에서는 연결 창의 닫기 버튼도 본다. 창을 닫은 뒤에는 이 시도의 조건만 본다.
                  isCurrent: () => attempt.alive() && (attempt.connection == null || connection.isCurrent()),
                  authenticateLocal: () async {
                    await attempt.closeConnection(connection);
                    attempt.connection = null;
                    return authenticateLocal();
                  },
                ),
              );
            },
          );
        } finally {
          attempt.connection = null;
        }
      }
      if (changed) return const YubikeyGateResult.passed(lockOn: true);
      return attempt.cancelled ? const YubikeyGateResult.cancelled() : const YubikeyGateResult.failed(lockOn: true);
    });
  }

  static Future<YubikeyGateResult> _guarded(_GateAttempt attempt, Future<YubikeyGateResult> Function() body) async {
    if (!attempt.begin()) {
      attempt.end();
      return const YubikeyGateResult.cancelled();
    }
    try {
      return await body();
    } on YubikeyRecoveryException {
      rethrow;
    } on YubikeyPlatformException catch (failure) {
      if (attempt.cancelled || failure.error == YubikeyError.cancelled) return const YubikeyGateResult.cancelled();
      // 연결 창은 이미 닫혔다. 그사이 호출 화면이 덮였으면 키 오류를 새 화면 위에 알리지 않는다.
      // 생체/PIN 뒤 단계(새 키 등록 등)는 자기 화면을 올리므로 묻지 않고 사유를 그대로 넘긴다.
      if (attempt.watching && !attempt.atCheckpoint()) return const YubikeyGateResult.cancelled();
      return YubikeyGateResult.failed(message: yubikeyErrorMessage(failure.error), lockOn: true);
    } on YubikeyStorageException {
      return YubikeyGateResult.failed(message: t.yubikey_lock.errors.storage_error, lockOn: true);
    } catch (error) {
      // 호출 화면의 catch가 다른 안내(서명 실패)로 빠지지 않게 여기서 끝낸다.
      Logger.error('YubikeyGate: $error');
      return YubikeyGateResult.failed(message: t.yubikey_lock.errors.internal, lockOn: true);
    } finally {
      attempt.end();
    }
  }
}

/// 게이트가 통과하지 못한 이유를 한 번 알린다. 취소는 알리지 않는다.
Future<void> showYubikeyGateFailure(BuildContext context, YubikeyGateResult result) async {
  if (result.outcome != YubikeyGateOutcome.failed) return;
  if (!context.mounted) return;
  // 유비키를 물었거나 유비키·보호 오류(사유가 있다)면, 그사이 호출 화면을 덮은 다른 화면 위에는 띄우지 않는다.
  // 잠금이 꺼져 있을 때의 생체/PIN 실패(사유 없음)는 지금 동작 그대로다.
  if ((result.lockOn || result.message != null) && ModalRoute.of(context)?.isCurrent == false) return;
  await showInfoDialog(
    context,
    context.read<PreferenceProvider>().language,
    t.send_confirm_screen.authentication_failed_title,
    result.message ?? t.send_confirm_screen.authentication_failed_description,
  );
}

class _GateAttempt {
  _GateAttempt(this._context, this._isCurrent, Future<void>? cancelSignal)
    : _route = _context.mounted ? ModalRoute.of(_context) : null {
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (_isBackground(state)) {
          cancel();
        } else if (state == AppLifecycleState.resumed) {
          _resumed?.complete();
          _resumed = null;
        }
      },
    );
    if (_isBackground(WidgetsBinding.instance.lifecycleState)) cancelled = true;
    cancelSignal?.then((_) => cancel());
  }

  final BuildContext _context;
  final bool Function()? _isCurrent;
  final ModalRoute<dynamic>? _route;
  AppLifecycleListener? _lifecycle;
  final _cancelSignal = Completer<void>();
  Completer<void>? _resumed;

  /// 지금 열려 있는 연결. 실행부는 아이폰 USB → NFC [재시도] 뒤에 키 단계를 다시 부를 수 있어서,
  /// 그 안내를 기다리는 동안에도 취소가 닿도록 바깥 실행이 끝날 때까지 들고 있는다.
  YubikeyConnection? connection;

  /// 이 시도의 생체/PIN 단계가 올렸다고 알린 화면
  final _opened = <Route<dynamic>>[];
  bool cancelled = false;
  bool _ended = false;

  static bool _isBackground(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused || state == AppLifecycleState.detached;

  /// 유비키 창이나 PIN 시트가 떠 있는 동안에도 쓸 수 있는 조건
  bool alive() => !cancelled && _context.mounted && (_isCurrent?.call() ?? true);

  /// 게이트가 띄운 창이 모두 닫힌 시점에만 부른다: 호출 화면이 맨 위여야 한다.
  bool atCheckpoint() => alive() && (_route?.isCurrent ?? true);

  bool begin() {
    if (!atCheckpoint() || YubikeyGate._active != null) return false;
    YubikeyGate._active = this;
    return true;
  }

  void cancel() {
    if (cancelled || _ended) return;
    cancelled = true;
    if (!_cancelSignal.isCompleted) _cancelSignal.complete();
    _resumed?.complete();
    _resumed = null;
    connection?.cancel();
    // 자기 인증이 연 화면만 닫는다. PIN 화면의 초기화 팝업이나 다른 안내는 그 주인의 것이다.
    for (final route in _opened) {
      if (route.isActive) route.navigator?.removeRoute(route);
    }
    _opened.clear();
  }

  /// 새 유비키 요청은 앱이 앞에 있을 때만 시작한다. 잠깐 포커스를 잃은 것(inactive)이면 취소하지 않고 돌아오기를 기다린다.
  /// 연결을 열기 전에 한 번, 연결 방식을 알아본 뒤 요청을 보내기 전에 한 번 부른다.
  /// 이미 시작한 요청의 NFC·USB 권한·생체 창이 만드는 inactive는 여기와 무관하게 계속 허용된다.
  Future<void> untilResumed() async {
    while (!cancelled && WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive) {
      await (_resumed ??= Completer<void>()).future;
    }
  }

  Future<void> closeConnection(YubikeyConnection connection) =>
      connection.close().timeout(YubikeyGate.closeLimit, onTimeout: cancel);

  /// 취소되면 [local]을 더 기다리지 않는다. 늦게 온 생체·PIN 성공은 버린다.
  Future<bool> runLocal(Future<bool> Function(YubikeyLocalStep step) local) async {
    var passed = false;
    if (atCheckpoint()) {
      try {
        passed = await AppGuard.runWithoutPrivacyScreen(
          () => Future.any<bool>([
            local((isCurrent: atCheckpoint, openedSheet: _ownTopRoute)),
            _cancelSignal.future.then<bool>((_) => false),
          ]),
        );
      } catch (error) {
        // 생체/PIN 쪽 오류는 사유 없는 인증 실패다. 유비키 오류로 안내하지 않는다.
        Logger.error('YubikeyGate local: $error');
      } finally {
        _opened.clear();
      }
    }
    // 인증 전후에 호출 화면이 덮였거나 사라졌으면 인증 실패가 아니라 취소다.
    if (atCheckpoint()) return passed;
    cancel();
    return false;
  }

  /// 생체/PIN 단계가 방금 올린 화면(지금 맨 위)을 이 시도의 것으로 적어 둔다.
  void _ownTopRoute() {
    final navigator = _route?.navigator;
    if (cancelled || navigator == null) return;
    Route<dynamic>? top;
    navigator.popUntil((route) {
      top = route;
      return true;
    });
    final opened = top;
    if (opened != null && opened != _route) _opened.add(opened);
  }

  /// 인증 구간이 끝났다: 이후의 백그라운드는 이 시도를 취소하지 않는다.
  bool get watching => _lifecycle != null;

  void stopWatching() {
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  void end() {
    if (_ended) return;
    _ended = true;
    stopWatching();
    if (identical(YubikeyGate._active, this)) YubikeyGate._active = null;
  }
}
