import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart'
    show CoconutLayout, CoconutTypography, TextColorExtension;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_layout.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_setup_page.dart';
import 'package:flutter/material.dart';

class YubikeyEnabledScreen extends StatefulWidget {
  const YubikeyEnabledScreen({
    super.key,
    required this.onConfirm,
    this.confirmationForm,
    this.writingDown = false,
    this.onFormHidden,
    this.saving = false,
    this.savingMessage,
    this.completionMessage,
    this.allowBackAfterSubmit = false,
  });

  final VoidCallback? onConfirm;
  final Widget? confirmationForm;
  final bool writingDown;
  final VoidCallback? onFormHidden;
  final bool saving;
  final String? savingMessage;
  final String? completionMessage;
  final bool allowBackAfterSubmit;

  @override
  State<YubikeyEnabledScreen> createState() => _YubikeyEnabledScreenState();
}

enum _RecoveryStep { reveal, reentry, saving, enabled }

class _YubikeyEnabledScreenState extends State<YubikeyEnabledScreen> {
  static const _formKey = ValueKey('recovery-form');

  _RecoveryStep get _step {
    if (widget.confirmationForm != null) return widget.writingDown ? _RecoveryStep.reveal : _RecoveryStep.reentry;
    return widget.saving ? _RecoveryStep.saving : _RecoveryStep.enabled;
  }

  late _RecoveryStep _visibleStep;

  @override
  void initState() {
    super.initState();
    _visibleStep = _step;
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = yubikeyReduceMotion(context);
    final duration = reduceMotion ? Duration.zero : const Duration(milliseconds: 360);
    final colors = context.coconutColors;
    final actionable = widget.onConfirm != null && (reduceMotion || _visibleStep == _step);
    final style = CoconutTypography.body2_14_Bold.copyWith(height: 1);
    final writtenDown = t.yubikey_lock.recovery.written_down;
    final confirm = t.confirm;
    final form = widget.confirmationForm;
    return PopScope<void>(
      canPop: form != null || widget.allowBackAfterSubmit,
      child: Scaffold(
        backgroundColor: colors.background,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const horizontal = CoconutLayout.defaultPadding;
              const bottom = FixedBottomButton.fixedBottomButtonDefaultBottomPadding;
              const contentWidth = YubikeySetupForm.maxWidth - 2 * YubikeySetupForm.horizontalPadding;
              final footerWidth = math.min(constraints.maxWidth, contentWidth + 2 * horizontal);
              final width = footerWidth - 2 * (horizontal + 16);
              final confirmHeight = measureYubikeyText(context, confirm, style, width).height;
              final writtenHeight = measureYubikeyText(context, writtenDown, style, width).height;
              final labelHeight = confirmHeight > writtenHeight ? confirmHeight : writtenHeight;
              return Column(
                children: [
                  Expanded(
                    child: YubikeyFadeSwap(
                      duration: duration,
                      transitionBuilder: _transition,
                      child:
                          form == null
                              ? KeyedSubtree(
                                key: ValueKey(_step),
                                child: _status(context, saving: widget.saving, reduceMotion: reduceMotion),
                              )
                              : Scaffold(
                                key: _formKey,
                                backgroundColor: colors.background,
                                appBar: CoconutAppBar.build(
                                  context: context,
                                  title: t.yubikey_lock.title,
                                  onBackPressed: () => Navigator.maybePop(context),
                                ),
                                body: SafeArea(
                                  child: YubikeyFadeSwap(
                                    duration: duration,
                                    transitionBuilder: _transition,
                                    child: KeyedSubtree(key: ValueKey(_step), child: form),
                                  ),
                                ),
                              ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: 76, maxWidth: footerWidth),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(horizontal, 4, horizontal, bottom),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        heightFactor: 1,
                        child: InlineActionButton(
                          isActive: actionable,
                          onPressed: () => widget.onConfirm?.call(),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            child: SizedBox(
                              height: labelHeight,
                              child: Center(
                                child: YubikeyFadeSwap(
                                  duration: duration,
                                  child: Text(
                                    widget.writingDown ? writtenDown : confirm,
                                    key: ValueKey(widget.writingDown),
                                    textAlign: TextAlign.center,
                                    style: style.setColor(
                                      actionable ? colors.buttonPrimaryForeground : colors.secondaryText,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _transition(Widget child, Animation<double> opacity) {
    final step = child.key == _formKey ? null : (child.key! as ValueKey<_RecoveryStep>).value;
    var cleared = false;
    return AnimatedBuilder(
      key: ValueKey(child.key),
      animation: opacity,
      child: child,
      builder: (_, content) {
        if (step != null && step == _step && _visibleStep != step && opacity.isCompleted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && step == _step) setState(() => _visibleStep = step);
          });
        }
        final formHidden = switch (step) {
          null => opacity.value == 0 && !opacity.isForwardOrCompleted,
          _RecoveryStep.reveal || _RecoveryStep.reentry => false,
          _RecoveryStep.saving || _RecoveryStep.enabled => opacity.value > 0,
        };
        if (formHidden && !cleared) {
          cleared = true;
          // Clear only after this frame has painted the outgoing form at zero opacity.
          WidgetsBinding.instance.addPostFrameCallback((_) => widget.onFormHidden?.call());
        }
        return YubikeyOpacity(opacity: opacity.value, child: content!);
      },
    );
  }

  Widget _status(BuildContext context, {required bool saving, required bool reduceMotion}) {
    final copy = t.yubikey_lock;
    final progressMessage = widget.savingMessage ?? copy.setup_in_progress;
    final completedMessage = widget.completionMessage ?? copy.enabled;
    final colors = context.coconutColors;
    final style = CoconutTypography.heading3_21_Bold.setColor(colors.primaryText);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - 48;
        final progressHeight = measureYubikeyText(context, progressMessage, style, width).height;
        final enabledHeight = measureYubikeyText(context, completedMessage, style, width).height;
        return CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Align(
                alignment: const Alignment(0, -.07),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ExcludeSemantics(
                        child: SizedBox.square(
                          dimension: 110,
                          child:
                              saving
                                  ? Center(
                                    child: TickerMode(
                                      enabled: !reduceMotion,
                                      child: const InlineLoadingIndicator(padding: EdgeInsets.zero, radius: 22),
                                    ),
                                  )
                                  : TweenAnimationBuilder<double>(
                                    tween: Tween(begin: reduceMotion ? 1 : 0, end: 1),
                                    duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 2400),
                                    builder:
                                        (context, progress, _) => CustomPaint(
                                          painter: _KeyToLock(progress, colors.iconPrimary, colors.success),
                                        ),
                                  ),
                        ),
                      ),
                      CoconutLayout.spacing_400h,
                      SizedBox(
                        height: progressHeight > enabledHeight ? progressHeight : enabledHeight,
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              saving ? progressMessage : completedMessage,
                              textAlign: TextAlign.center,
                              style: style,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

double _phase(double progress, double start, double end) =>
    Curves.easeOutCubic.transform(((progress - start) / (end - start)).clamp(0, 1));

class _KeyToLock extends CustomPainter {
  const _KeyToLock(this.progress, this.line, this.success);

  final double progress;
  final Color line;
  final Color success;

  @override
  void paint(Canvas canvas, Size size) {
    final t = _phase(progress, .16, .58);
    final tickIn = _phase(progress, .48, .74);
    final body = Rect.lerp(const Rect.fromLTWH(39, 29, 32, 60), const Rect.fromLTWH(30, 48, 50, 40), t)!;
    final top = Rect.lerp(const Rect.fromLTWH(46, 16, 18, 17), const Rect.fromLTWH(42, 25, 26, 38), t)!;
    Paint outline(Color color) =>
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color;
    final ink = Color.lerp(line, success, t)!;
    final topEdge =
        Path()
          ..moveTo(top.left, body.top)
          ..lineTo(top.left, top.top + 9)
          ..quadraticBezierTo(top.left, top.top, top.left + 9, top.top)
          ..lineTo(top.right - 9, top.top)
          ..quadraticBezierTo(top.right, top.top, top.right, top.top + 9)
          ..lineTo(top.right, body.top);
    canvas.drawPath(topEdge, outline(ink));
    canvas.drawRRect(RRect.fromRectAndRadius(body, const Radius.circular(10)), outline(ink));
    if (t < 1) {
      canvas.drawCircle(const Offset(55, 50), 8, outline(line.withValues(alpha: 1 - t)));
      canvas.drawCircle(const Offset(55, 75), 4, outline(line.withValues(alpha: 1 - t)));
    }
    final path =
        Path()
          ..moveTo(44, 68)
          ..lineTo(52, 75)
          ..lineTo(67, 61);
    final metric = path.computeMetrics().first;
    canvas.drawPath(metric.extractPath(0, metric.length * tickIn), outline(success));
  }

  @override
  bool shouldRepaint(_KeyToLock oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.line != line || oldDelegate.success != success;
}
