import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_management_view_model.dart';
import 'package:coconut_wallet/screens/common/yubikey_connection.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_pin_authentication.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_route_attempt.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_guide.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_setup_page.dart';
import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography, TextColorExtension;
import 'package:flutter/material.dart';

class YubikeyAddKeyScreen extends StatefulWidget {
  const YubikeyAddKeyScreen({super.key, required this.model, required this.onAdded});

  final YubikeyManagementViewModel model;
  final Future<void> Function(int) onAdded;

  @override
  State<YubikeyAddKeyScreen> createState() => _YubikeyAddKeyScreenState();
}

class _YubikeyAddKeyScreenState extends State<YubikeyAddKeyScreen> {
  YubikeyRouteAttempt? _attempt;
  Completer<YubikeyRegistration>? _newKey;
  List<Uint8List> _excluded = const [];
  bool _connecting = false;
  bool _leaving = false;

  Future<void> _verify() async {
    if (_attempt != null || widget.model.addKeyBlock != null) return;
    final attempt = YubikeyRouteAttempt(context);
    setState(() => _attempt = attempt);
    final onAdded = widget.onAdded;
    late int displayNumber;
    try {
      final model = widget.model;
      final result = await YubikeyGate.confirm(
        context,
        cancelled: attempt.cancelled,
        isCurrent: attempt.isCurrent,
        onConnectionSheetOpened: attempt.ownTopRoute,
        local:
            (step) => requireYubikeyLocalAuth(
              context,
              step,
              onPinSheetOpened: attempt.ownTopRoute,
              onPinSheetCancelled: attempt.cancel,
            ),
        change:
            (confirmation) => model.lock.addKey(
              confirmation,
              mayEnroll: () => model.canEnrollKey,
              confirmPinStored: model.confirmPinStored,
              onSaved: (number) => displayNumber = number,
              register: (excluded) async {
                if (!attempt.canOpenRoute()) throw const YubikeyPlatformException(YubikeyError.cancelled);
                final reply = Completer<YubikeyRegistration>();
                setState(() {
                  _excluded = excluded;
                  _newKey = reply;
                });
                return Future.any([
                  reply.future,
                  attempt.cancelled.then<YubikeyRegistration>((_) {
                    throw const YubikeyPlatformException(YubikeyError.cancelled);
                  }),
                ]);
              },
            ),
      );
      if (result.isPassed) {
        _leaving = true;
        await onAdded(displayNumber);
        return;
      }
      if (!mounted || !attempt.canOpenRoute()) return;
      setState(() => _newKey = null);
      if (model.lock.snapshot.value.unreadable) {
        Navigator.pop(context);
      } else {
        await showYubikeyGateFailure(context, result);
      }
    } finally {
      attempt.dispose();
      if (mounted && !_leaving) {
        setState(() {
          _attempt = null;
          _newKey = null;
          _excluded = const [];
          _connecting = false;
        });
      }
    }
  }

  Future<void> _connectNewKey() async {
    final reply = _newKey;
    final attempt = _attempt;
    if (_connecting ||
        reply == null ||
        reply.isCompleted ||
        attempt == null ||
        !attempt.canOpenRoute() ||
        widget.model.addKeyBlock != null) {
      return;
    }
    setState(() => _connecting = true);
    try {
      final model = widget.model;
      final registered = await runYubikeyConnection(
        context,
        platform: model.lock.platform,
        isCurrent: attempt.isCurrent,
        onSheetOpened: attempt.ownTopRoute,
        run: (connection) async {
          final value = await model.lock.platform.register(
            YubikeyRegisterRequest(
              ios: connection.ios,
              excludeCredentialIds: _excluded,
              onStarted: connection.onStarted,
            ),
          );
          await connection.close();
          return value;
        },
      );
      if (!reply.isCompleted) reply.complete(registered);
    } catch (error, stackTrace) {
      if (!reply.isCompleted) reply.completeError(error, stackTrace);
    }
  }

  @override
  void dispose() {
    _attempt?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.model, builder: _buildPage);

  Widget _buildPage(BuildContext context, Widget? _) {
    final copy = t.yubikey_lock.manage;
    final colors = context.coconutColors;
    final next = _newKey != null;
    final reduceMotion = yubikeyReduceMotion(context);
    final nfc = Theme.of(context).platform == TargetPlatform.iOS;
    final hideGuide = _connecting || (_attempt != null && !next);
    final eligibility = widget.model.addKeyBlock;
    final message = switch (eligibility) {
      YubikeyAddKeyBlock.checking => null,
      YubikeyAddKeyBlock.storage => t.yubikey_lock.errors.storage_error,
      YubikeyAddKeyBlock.off => copy.off,
      YubikeyAddKeyBlock.paused => copy.paused_description,
      YubikeyAddKeyBlock.pinRequired => t.yubikey_lock.pin_required,
      YubikeyAddKeyBlock.pinMismatch => copy.pin_flag_mismatch,
      YubikeyAddKeyBlock.premium => t.yubikey_lock.premium_required,
      YubikeyAddKeyBlock.limit => copy.key_limit,
      null => null,
    };
    return YubikeySetupPage(
      title: copy.add_key,
      content: [
        YubikeyFadeSwap(
          duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 300),
          alignment: Alignment.topCenter,
          child: Column(
            key: ValueKey(next),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                next ? copy.add_connect : copy.add_verify,
                style: CoconutTypography.heading3_21_Bold.setColor(colors.primaryText),
                textAlign: TextAlign.center,
              ),
              if (next) ...[
                const SizedBox(height: 12),
                Text(
                  copy.add_description,
                  textAlign: TextAlign.center,
                  style: CoconutTypography.body1_16.setColor(colors.secondaryText),
                ),
              ],
              const SizedBox(height: 20),
              YubikeyAnimatedOpacity(
                opacity: hideGuide ? 0 : 1,
                duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: reduceMotion ? 1 : 0, end: 1),
                    duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 900),
                    curve: Curves.easeInOutCubic,
                    builder:
                        (context, progress, _) => YubikeyConnectionIllustration(
                          frame: () => (nfc: nfc, approach: progress),
                          showApproach: true,
                          nfcNearTop: nfc,
                        ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (eligibility == YubikeyAddKeyBlock.checking && !hideGuide)
          const Center(child: InlineLoadingIndicator(radius: 8)),
        if (message != null && !hideGuide) ...[
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center, style: CoconutTypography.body1_16.setColor(colors.secondaryText)),
        ],
      ],
      actionLabel: next ? copy.add_connect_action : t.yubikey_lock.start,
      hideAction: hideGuide,
      onAction: widget.model.unlessReading(
        eligibility != null
            ? null
            : next
            ? (_connecting ? null : _connectNewKey)
            : (_attempt == null ? _verify : null),
      ),
    );
  }
}
