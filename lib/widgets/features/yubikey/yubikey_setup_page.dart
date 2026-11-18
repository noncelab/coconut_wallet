import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:flutter/material.dart';

class YubikeySetupPage extends StatelessWidget {
  const YubikeySetupPage({
    super.key,
    required this.title,
    required this.content,
    required this.actionLabel,
    required this.onAction,
    this.hideAction = false,
    this.progressLabel,
  });

  final String title;
  final List<Widget> content;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool hideAction;
  final String? progressLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final status = progressLabel;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: CoconutAppBar.build(context: context, title: title, onBackPressed: () => Navigator.maybePop(context)),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: yubikeyReduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child:
              status == null
                  ? YubikeySetupForm(
                    key: const ValueKey(false),
                    content: content,
                    actionLabel: actionLabel,
                    onAction: onAction,
                    hideAction: hideAction,
                  )
                  : _SetupProgress(key: const ValueKey(true), label: status),
        ),
      ),
    );
  }
}

class YubikeySetupForm extends StatelessWidget {
  const YubikeySetupForm({super.key, required this.content, this.actionLabel, this.onAction, this.hideAction = false});

  static const maxWidth = 460.0;
  static const horizontalPadding = 20.0;

  final List<Widget> content;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool hideAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(horizontalPadding, 36, horizontalPadding, 24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: content),
              ),
            ),
            if (actionLabel case final label?)
              Padding(
                padding: const EdgeInsets.fromLTRB(horizontalPadding, 8, horizontalPadding, 16),
                child: AnimatedOpacity(
                  opacity: hideAction ? 0 : 1,
                  duration: yubikeyReduceMotion(context) ? Duration.zero : yubikeyRetryNoticeFade,
                  curve: Curves.easeOutCubic,
                  child: IgnorePointer(
                    ignoring: hideAction,
                    child: ExcludeSemantics(
                      excluding: hideAction,
                      child: CoconutButton(
                        isExpand: true,
                        isActive: onAction != null,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                        text: label,
                        textStyle: CoconutTypography.body2_14_Bold,
                        backgroundColor: colors.buttonPrimaryBackground,
                        foregroundColor: colors.buttonPrimaryForeground,
                        pressedBackgroundColor: colors.buttonPrimaryPressOverlay,
                        disabledBackgroundColor: colors.buttonPrimaryDisabledBackground,
                        disabledForegroundColor: colors.buttonPrimaryDisabledForeground,
                        onPressed: onAction ?? () {},
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SetupProgress extends StatefulWidget {
  const _SetupProgress({super.key, required this.label});

  final String label;

  @override
  State<_SetupProgress> createState() => _SetupProgressState();
}

class _SetupProgressState extends State<_SetupProgress> {
  Timer? _indicatorDelay;
  bool _showIndicator = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false || yubikeyReduceMotion(context)) {
      _indicatorDelay?.cancel();
      _indicatorDelay = null;
      _showIndicator = false;
      return;
    }
    // The sheet can still be finishing its exit when this route becomes current.
    _indicatorDelay ??= Timer(const Duration(milliseconds: 450), () {
      if (mounted) setState(() => _showIndicator = true);
    });
  }

  @override
  void dispose() {
    _indicatorDelay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nextPage = ModalRoute.of(context)?.secondaryAnimation;
    // Clear the status before the incoming page's labels become legible.
    final opacity =
        nextPage == null
            ? kAlwaysCompleteAnimation
            : ReverseAnimation(nextPage.drive(CurveTween(curve: const Interval(.08, .38, curve: Curves.easeOutCubic))));
    return FadeTransition(
      opacity: opacity,
      // Keep the status above the sheet while the registration content fades out.
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: YubikeySetupForm.maxWidth),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    widget.label,
                    style: CoconutTypography.body1_16.setColor(context.coconutColors.secondaryText),
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SizedBox(
                    height: 24,
                    child: ExcludeSemantics(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOutCubic,
                        child:
                            _showIndicator ? const InlineLoadingIndicator(padding: EdgeInsets.zero, radius: 12) : null,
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
