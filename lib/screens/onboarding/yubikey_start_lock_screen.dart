import 'dart:async';
import 'dart:math';

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/view_model/onboarding/start_view_model.dart';
import 'package:coconut_wallet/providers/visibility_provider.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/widgets/common/overlays/custom_loading_overlay.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

/// 유비키 잠금이 켜진 앱의 시작 화면.
///
/// 유비키부터 기존 생체/시작 PIN까지가 한 시도다. 그 사이에 앱을 실제로 나가면 유비키부터 다시 한다.
class YubikeyStartLockScreen extends StatefulWidget {
  const YubikeyStartLockScreen({super.key, required this.onUnlocked, this.onResetFailed});

  final VoidCallback onUnlocked;

  /// 시작 PIN 화면의 지갑 초기화가 끝까지 가지 못했다. 앱이 정리 재시도 화면으로 보낸다.
  final VoidCallback? onResetFailed;

  @override
  State<YubikeyStartLockScreen> createState() => _YubikeyStartLockScreenState();
}

class _YubikeyStartLockScreenState extends State<YubikeyStartLockScreen> {
  /// 장면(잠금 안내, 시작 PIN)이 나타나고 사라질 때의 페이드
  static const _fade = yubikeyRetryNoticeFade;
  static const _noticeKey = ValueKey('yubikey-lock-notice');

  /// 시작 PIN은 잠금 안내가 옅어진 뒤에 나타나기 시작한다(약 0.15초 뒤). 두 화면이 겹쳐 보이는 순간을 줄인다.
  static const _pinFade = Duration(milliseconds: 510);
  static const _pinCurve = Interval(0.3, 1, curve: Curves.easeOutCubic);
  static const _iconSize = 72.0;
  static const _iconGap = 24.0;
  static const _sidePadding = 20.0;
  static const _maxWidth = 460.0;

  /// 연결 시트 위에서 아이콘·제목의 위아래에 남겨야 하는 최소 여백
  static const _headerMargin = 24.0;
  static final _titleStyle = CoconutTypography.heading3_21_Bold;

  /// 처음 뜨면 누르지 않아도 바로 시도한다. 첫 화면부터 시도 중이라 [다시 시도]가 켜졌다 꺼지지 않는다.
  bool _unlocking = true;
  String? _failure;

  /// 이 시도가 유비키를 물었다(잠금이 켜져 있다). 유비키 창이 뜨기 전에 게이트가 알려 준다.
  bool _keyAsked = false;

  /// 이 시도에서 유비키를 통과했다. 기존 생체 인증의 답을 기다리는 동안 "유비키를 확인했어요"를 보여 준다.
  bool _keyVerified = false;

  /// 지금 시작 PIN의 답을 기다리는 시도. 없으면 PIN 화면은 가려 둔다.
  Completer<bool>? _pin;

  /// 시작 PIN 화면은 한 번 만들면 이 화면과 함께 남긴다.
  /// 틀린 횟수(앱을 켠 동안 3회)가 유비키를 다시 대도 이어지고, PIN 화면이 띄운 초기화 팝업도 제 손으로 닫힌다.
  /// 입력하던 숫자와 답을 기다리던 PIN·생체는 시도([_pin])가 바뀌면 PIN 화면이 버린다.
  bool _pinScreenCreated = false;

  @override
  void initState() {
    super.initState();
    // 처음 앞에 뜰 때 한 번만 자동으로 시작한다. 취소한 뒤에는 사용자가 다시 누른다.
    WidgetsBinding.instance.addPostFrameCallback((_) => _attempt());
  }

  void _unlock() {
    if (_unlocking || !mounted) return;
    setState(() {
      _unlocking = true;
      _failure = null;
    });
    _attempt(noticeGone: waitForYubikeyRetryFade(context));
  }

  Future<void> _attempt({Future<void>? noticeGone}) async {
    if (!mounted) return;
    _keyAsked = false;
    final result = await YubikeyGate.run(
      context,
      local: _enterWithBiometricsOrPin,
      retryingKey: noticeGone != null,
      beforeKey: () async {
        _keyAsked = true;
        await noticeGone;
      },
    );
    if (noticeGone != null && !result.isPassed) {
      await noticeGone;
      // 시작 잠금 안내 전체를 페이드했다면 사라진 화면이 제거된 뒤 새 문구를 그린다.
      if (mounted && !yubikeyReduceMotion(context)) await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    if (result.isPassed) {
      widget.onUnlocked();
      return;
    }
    setState(() {
      _unlocking = false;
      _keyVerified = false;
      _pin = null;
      _failure = result.outcome == YubikeyGateOutcome.failed ? result.message : null;
    });
  }

  /// 기존 시작 판단(지갑 0개·PIN 없음 단축, 생체, 시작 PIN 화면)을 그대로 쓴다.
  Future<bool> _enterWithBiometricsOrPin(YubikeyLocalStep step) async {
    if (_keyAsked) setState(() => _keyVerified = true);
    final next = await StartViewModel.determineLocalEntry(
      context.read<VisibilityProvider>(),
      context.read<AuthProvider>(),
    );
    if (next == AppEntryFlow.main) return true;
    // 생체 인증이 늦게 실패해도, 이미 끝난 시도라면 PIN을 띄우지 않는다.
    if (!mounted || !step.isCurrent()) return false;
    final pin = Completer<bool>();
    setState(() {
      _pin = pin;
      _pinScreenCreated = true;
    });
    return pin.future;
  }

  /// 시작 PIN 화면이 끝났다고 알렸다: 지금 시도의 맞는 PIN·생체 버튼, 또는 지갑 초기화.
  void _onPinScreenComplete() {
    // 초기화 확인 팝업은 이 콜백 바로 뒤에 닫힌다. 닫힌 뒤에 답해야 이 화면이 맨 위에 있다.
    scheduleMicrotask(() {
      if (!mounted) return;
      final pin = _pin;
      if (pin != null && !pin.isCompleted) {
        pin.complete(true);
      } else if (!context.read<AuthProvider>().isAuthEnabled) {
        // 기다리던 시도가 없는데 PIN이 사라졌다: 앱을 나갔다 온 사이에 지갑 초기화가 끝났다. 잠금부터 다시 확인한다.
        // 그 밖의 늦은 완료는 버린다. 취소한 뒤에는 사용자가 다시 누른다.
        _unlock();
      }
    });
  }

  @override
  void dispose() {
    // 답하지 못한 PIN 단계가 게이트의 자리를 계속 잡고 있지 않게 한다.
    final pin = _pin;
    if (pin != null && !pin.isCompleted) pin.complete(false);
    super.dispose();
  }

  /// 유비키를 기다리는 동안 연결 시트 위에 남는 빈 공간에 아이콘과 제목이 위아래 [_headerMargin]을 두고 다 들어가면,
  /// 그 공간 가운데에 놓이는 위쪽 여백을 돌려준다. 들어가지 않으면(작은 화면, 큰 글자) null이고 그때는 바탕만 둔다.
  /// 애플 NFC 시트는 높이를 알 수 없어서 더 큰 우리 시트의 높이로 자리를 비운다.
  double? _headerTop(BuildContext context) {
    final media = MediaQuery.of(context);
    final free = media.size.height - media.padding.top - YubikeyConnectSheet.heightFor(context);
    final title = TextPainter(
      text: TextSpan(text: t.yubikey_lock.title, style: DefaultTextStyle.of(context).style.merge(_titleStyle)),
      textAlign: TextAlign.center,
      textDirection: Directionality.of(context),
      textScaler: media.textScaler,
    )..layout(maxWidth: min(media.size.width - media.padding.horizontal, _maxWidth) - 2 * _sidePadding);
    final top = (free - (_iconSize + _iconGap + title.height)) / 2;
    title.dispose();
    return top >= _headerMargin ? top : null;
  }

  @override
  Widget build(BuildContext context) {
    final askingPin = _pin != null;
    final fade = yubikeyReduceMotion(context) ? Duration.zero : _fade;
    final headerTop = _headerTop(context);
    // 유비키를 기다리는 동안에는 아이콘과 제목만, 그것도 시트 위에 다 보일 때만 둔다. 시트가 반쯤 가릴 화면에서는 바탕만 둔다.
    // 통과한 뒤 생체 인증을 기다리는 동안에는 확인했다고 알리고, 시도가 멈추면 사유와 [다시 시도]를 보여 준다.
    final showNotice = !askingPin && (headerTop != null || !_unlocking || _keyVerified);
    return ColoredBox(
      color: context.coconutColors.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 자식마다 키가 달라야 사라지는 쪽도 페이드한다.
          AnimatedSwitcher(
            duration: fade,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: showNotice ? _buildNotice(context, headerTop) : const SizedBox.expand(),
          ),
          if (_pinScreenCreated)
            Offstage(
              offstage: !askingPin,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: askingPin ? 1 : 0),
                duration: _pinFade,
                curve: _pinCurve,
                builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
                child: CustomLoadingOverlay(
                  child: PinCheckScreen(
                    appEntrance: true,
                    inputScope: _pin,
                    onComplete: _onPinScreenComplete,
                    onResetFailed: widget.onResetFailed,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 잠금 안내. 아이콘과 제목은 한자리에 있고, 그 아래 글과 [다시 시도]만 상태에 따라 나타나고 사라진다.
  /// [headerTop]이 있으면 연결 시트 위 빈 공간의 가운데에, 없으면 화면 가운데에 놓는다.
  Widget _buildNotice(BuildContext context, double? headerTop) {
    final colors = context.coconutColors;
    final failure = _failure;
    final fade = yubikeyReduceMotion(context) ? Duration.zero : _fade;
    final stopped = !_unlocking;
    final message = stopped ? failure ?? t.yubikey_lock.connect : (_keyVerified ? t.yubikey_lock.key_verified : null);
    final content = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(_sidePadding, headerTop ?? 36, _sidePadding, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.asset(
            CommonSecurityIconPath.yubikey,
            width: _iconSize,
            height: _iconSize,
            colorFilter: ColorFilter.mode(colors.secondaryText, BlendMode.srcIn),
            excludeFromSemantics: true,
          ),
          const SizedBox(height: _iconGap),
          Text(t.yubikey_lock.title, textAlign: TextAlign.center, style: _titleStyle.setColor(colors.primaryText)),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: fade,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child:
                message == null
                    ? const SizedBox(width: double.infinity)
                    : Semantics(
                      key: ValueKey(message),
                      liveRegion: true,
                      child: Text(
                        message,
                        textAlign: TextAlign.center,
                        style: CoconutTypography.body1_16.setColor(
                          failure == null ? colors.secondaryText : colors.dangerText,
                        ),
                      ),
                    ),
          ),
        ],
      ),
    );
    return Scaffold(
      key: _noticeKey,
      backgroundColor: colors.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child:
                      headerTop == null
                          ? Center(child: content)
                          : Align(alignment: Alignment.topCenter, child: content),
                ),
                // 멈춘 시도에만 [다시 시도]가 있다. 자리는 늘 남겨서 글이 오르내리지 않는다.
                AnimatedOpacity(
                  opacity: stopped ? 1 : 0,
                  duration: fade,
                  curve: Curves.easeOutCubic,
                  child: IgnorePointer(
                    ignoring: !stopped,
                    child: ExcludeSemantics(
                      excluding: !stopped,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(_sidePadding, 8, _sidePadding, 16),
                        child: CoconutButton(
                          isExpand: true,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                          text: t.yubikey_lock.retry,
                          textStyle: CoconutTypography.body2_14_Bold,
                          backgroundColor: colors.buttonPrimaryBackground,
                          foregroundColor: colors.buttonPrimaryForeground,
                          pressedBackgroundColor: colors.buttonPrimaryPressOverlay,
                          onPressed: _unlock,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
