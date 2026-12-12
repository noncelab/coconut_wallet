import 'dart:async';

import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_secret.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:flutter/material.dart';

/// 저장된 니모닉·패스프레이즈를 보여 주는 화면으로 들어가는 길은 이것 하나다.
///
/// 유비키 잠금이 켜져 있으면 유비키 → 기존 생체/PIN을 묻고, 이렇게 연 비밀 화면은 앱이 실제로 백그라운드로 가면
/// 닫는다. 다시 보려면 다시 인증한다. 잠금이 꺼져 있거나 만료로 멈췄으면 지금처럼 생체/PIN만 묻고 화면도 닫지 않는다.
/// 인증을 통과하지 못하면 평문을 읽지 않고 [show]도 부르지 않는다. 평문은 [show]가 끝나면 지운다.
class HotWalletSecretView {
  HotWalletSecretView._();

  @visibleForTesting
  static HotWalletSecretRepository? repository;

  /// 유비키를 묻고 연 보기들. 읽기와 표시가 끝나면 빠진다.
  static final _views = <_ProtectedView>[];

  /// [show]는 비밀 화면을 올리고(동기), 그 화면이 닫힐 때의 답을 돌려준다.
  static Future<T?> open<T>(
    BuildContext context, {
    required String storageKey,
    required Future<T?> Function(HotWalletPlaintext plaintext) show,
    String authScreenName = AnalyticsScreenNames.hotWalletAuthSheet,
  }) async {
    final caller = ModalRoute.of(context);
    // 유비키를 묻고 연 보기가 읽거나 보여 주는 동안 같은 화면에서 다시 누른 것은 받지 않는다.
    // 백그라운드로 끝난 시도는 막지 않는다: 그 시도의 늦은 응답은 그 시도가 버린다.
    if (_views.any((view) => view.caller == caller && view.busy)) return null;
    Route<dynamic>? pinSheet;
    final gate = await YubikeyGate.run(
      context,
      // 게이트의 기본 생체/PIN과 같다. 올라온 PIN 시트만 적어 둔다.
      local:
          (step) =>
              FlutterHotWalletAuthenticator(
                context,
                screenName: authScreenName,
                isCurrent: step.isCurrent,
                onPinSheetOpened: () {
                  step.openedSheet();
                  pinSheet = _topRoute(caller?.navigator);
                },
              ).authenticate(),
    );
    if (!context.mounted) return null;
    if (!gate.isPassed) {
      // 생체/PIN을 통과하지 못한 것은 지금처럼 조용히 끝낸다. 유비키·보호 오류만 사유를 한 번 알린다.
      if (gate.message != null) await showYubikeyGateFailure(context, gate);
      return null;
    }
    // 호출 화면이 닫히면 그 화면의 읽기도 끝난 것이다.
    final closed = caller?.popped;
    if (!gate.lockOn) {
      final plaintext = await _read(storageKey, [if (closed != null) closed]);
      if (plaintext == null) return null;
      try {
        // 읽기가 끝난 바로 그때 호출 화면이 닫히고 있으면 열지 않는다. 덮였거나 앱을 나갔다 온 것은 지금처럼 이어 간다.
        return context.mounted && (caller?.isActive ?? true) ? await show(plaintext) : null;
      } finally {
        plaintext.wipe();
      }
    }

    final view = _ProtectedView(caller);
    _views.add(view);
    try {
      // PIN 시트가 다 내려간 뒤에 다음 화면을 올린다.
      final sheet = pinSheet;
      if (sheet is TransitionRoute) await sheet.completed;
      if (!context.mounted || !view.canShow) return null;
      final HotWalletPlaintext plaintext;
      try {
        final read = await _read(storageKey, [if (closed != null) closed, view.whenLeft]);
        if (read == null) return null;
        plaintext = view.plaintext = read;
      } catch (_) {
        // 이미 끝난 시도의 늦은 실패는 알리지 않는다.
        if (!context.mounted || !view.canShow) return null;
        rethrow;
      }
      try {
        if (!context.mounted || !view.canShow) return null;
        final shown = show(plaintext);
        view.own(_topRoute(caller?.navigator));
        final result = await shown;
        if (!view.left) return result;
        // 비밀 화면은 닫혔다. 남아 있는 백업 완료 화면의 답만 호출 화면에 잇는다.
        final complete = view.complete;
        return complete != null && complete.isActive ? await complete.popped as T? : null;
      } finally {
        plaintext.wipe();
      }
    } finally {
      view.busy = false;
      // 닫히는 비밀 화면이 다 나갈 때까지는 지켜본다: 그 사이에 앱을 나가면 돌아와서 다시 그려지지 않게 걷는다.
      unawaited(view.exited().whenComplete(() => _views.remove(view)));
    }
  }

  /// 비밀 화면이 다음 화면을 올릴 때 쓴다. 유비키를 묻고 연 보기 안이면 새 화면을 올리는 그 자리에서 같은 보기에 묶는다.
  /// [showsSecret]이 false면 비밀이 없는 백업 완료 화면이다: 백그라운드에서 닫지 않고, 그 답을 호출 화면까지 잇는다.
  static Future<T?> pushNamed<T extends Object?>(
    BuildContext context,
    String routeName, {
    Object? arguments,
    bool showsSecret = true,
  }) {
    final view = _viewOf(context);
    if (view == null) return Navigator.pushNamed<T>(context, routeName, arguments: arguments);
    if (view.left) return Future.value();
    final pushed = Navigator.pushNamed<T>(context, routeName, arguments: arguments);
    final route = _topRoute(Navigator.of(context));
    showsSecret ? view.own(route) : view.complete = route;
    return pushed;
  }

  /// 비밀 화면이 화면 상태에 든 사본을 버릴 방법을 알린다. 실제 백그라운드 신호가 오면 바로 부른다.
  static void onLeave(BuildContext context, VoidCallback scrub) => _viewOf(context)?.scrubs.add(scrub);

  static _ProtectedView? _viewOf(BuildContext context) {
    final route = ModalRoute.of(context);
    return _views.where((view) => view.secrets.contains(route)).firstOrNull;
  }

  /// 평문을 읽는다. 읽는 동안에만 앱 가림을 풀어 둔다.
  /// [ended] 중 하나가 먼저 오면(호출 화면이 닫힘, 유비키를 물은 시도가 앱을 나감) 더 기다리지 않고 null을 돌려준다:
  /// 풀어 둔 가림을 그 자리에서 되돌리고, 늦게 온 평문은 오는 대로 지운다.
  static Future<HotWalletPlaintext?> _read(String storageKey, List<Future<void>> ended) async {
    final reading = (repository ?? HotWalletSecretRepository()).unlockAfterAuthentication(storageKey);
    final read = await AppGuard.runWithoutPrivacyScreen(
      () => Future.any<HotWalletPlaintext?>([reading, for (final end in ended) end.then((_) => null)]),
    );
    if (read == null) unawaited(reading.then((late) => late.wipe(), onError: (_) {}));
    return read;
  }

  static Route<dynamic>? _topRoute(NavigatorState? navigator) {
    Route<dynamic>? top;
    navigator?.popUntil((route) {
      top = route;
      return true;
    });
    return top;
  }
}

/// 유비키를 묻고 연 한 번의 보기. 앱이 실제로 백그라운드로 가면 자기가 올린 비밀 화면을 닫고 평문을 버린다.
/// NFC·USB 권한·생체 인증 창이 만드는 inactive에는 닫지 않는다.
class _ProtectedView {
  _ProtectedView(this.caller) {
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.inactive && state != AppLifecycleState.resumed) _leave();
      },
    );
  }

  final ModalRoute<dynamic>? caller;
  late final AppLifecycleListener _lifecycle;

  /// 이 보기가 올린 비밀 화면들 (니모닉 단어, 단어 확인, 패스프레이즈 확인)
  final secrets = <Route<dynamic>>{};
  final scrubs = <VoidCallback>{};
  HotWalletPlaintext? plaintext;

  /// 단어 확인을 통과해 올라온 백업 완료 화면
  Route<dynamic>? complete;
  bool left = false;
  final _leftSignal = Completer<void>();
  Future<void> get whenLeft => _leftSignal.future;

  /// 읽거나 보여 주는 중인가
  bool busy = true;

  /// 앱을 나갔거나 호출 화면이 덮였으면 비밀 화면을 올리지 않는다.
  bool get canShow => !left && (caller?.isCurrent ?? true);

  void own(Route<dynamic>? route) {
    if (route != null && route != caller) secrets.add(route);
  }

  /// 애니메이션 없이 걷는다: 백그라운드에서는 프레임이 그려지지 않아서, 돌아왔을 때의 첫 프레임에 비밀이 없어야 한다.
  /// 걷힌 화면의 State도 다음 프레임까지 살아 있으므로 평문과 사본을 여기서 바로 버린다.
  void _leave() {
    if (left) return;
    left = true;
    busy = false;
    _leftSignal.complete();
    plaintext?.wipe();
    for (final scrub in scrubs) {
      scrub();
    }
    for (final route in secrets) {
      // 뒤로 닫히는 중인 화면은 Flutter가 끝내게 둔다: 사본을 버린 화면이 남은 퇴장 동안 빈 내용을 그린다.
      if (route.isActive) route.navigator?.removeRoute(route);
    }
  }

  /// 이 보기의 비밀 화면이 모두 화면에서 사라지면 감시를 끝낸다.
  Future<void> exited() async {
    await Future.wait([
      for (final route in secrets)
        if (route is TransitionRoute) route.completed,
    ]);
    _lifecycle.dispose();
  }
}
