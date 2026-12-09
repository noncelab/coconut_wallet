import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutPopup;
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/routes/route_observer.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_completion.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_enabled_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_export.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/widgets/common/buttons/bottom_action_bar.dart';
import 'package:coconut_wallet/widgets/common/icon/coconut_logo_icon.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_recovery_input.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_recovery_reveal.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_setup_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum YubikeyRecoveryPurpose { enroll, replace }

/// Shows one draft and collects its complete re-entry for the enrollment or replacement caller.
class YubikeyRecoveryCodeScreen extends StatefulWidget {
  const YubikeyRecoveryCodeScreen({super.key, required this.draft, required this.onConfirmed})
    : _saved = null,
      _onDone = null,
      _purpose = YubikeyRecoveryPurpose.enroll,
      _onRouteOpened = null,
      _onNativeShareChanged = null;

  const YubikeyRecoveryCodeScreen._route({
    required this.draft,
    required this.onConfirmed,
    required Future<bool>? saved,
    required VoidCallback onDone,
    required YubikeyRecoveryPurpose purpose,
    required ValueChanged<Route<dynamic>>? onRouteOpened,
    required ValueChanged<bool>? onNativeShareChanged,
  }) : _saved = saved,
       _onDone = onDone,
       _purpose = purpose,
       _onRouteOpened = onRouteOpened,
       _onNativeShareChanged = onNativeShareChanged;

  final YubikeyRecoveryCode draft;
  final ValueChanged<String> onConfirmed;
  final Future<bool>? _saved;
  final VoidCallback? _onDone;
  final YubikeyRecoveryPurpose _purpose;
  final ValueChanged<Route<dynamic>>? _onRouteOpened;
  final ValueChanged<bool>? _onNativeShareChanged;

  static Future<String?> show(
    BuildContext context,
    YubikeyRecoveryCode draft, {
    Future<bool>? saved,
    YubikeyRecoveryPurpose purpose = YubikeyRecoveryPurpose.enroll,
    ValueChanged<Route<dynamic>>? onRouteOpened,
    ValueChanged<Route<dynamic>>? onCodeSubmitted,
    ValueChanged<bool>? onNativeShareChanged,
  }) {
    if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return Future.value(null);
    final navigator = Navigator.of(context);
    final setup = ModalRoute.of(context);
    final input = Completer<String?>();
    Completer<String?>? pending = input;
    void deliver(String? value) {
      final result = pending;
      pending = null;
      result?.complete(value);
    }

    late final PageRoute<void> route;
    Widget buildCode(BuildContext context) => YubikeyRecoveryCodeScreen._route(
      draft: draft,
      saved: saved,
      purpose: purpose,
      onRouteOpened: onRouteOpened,
      onNativeShareChanged: onNativeShareChanged,
      onConfirmed: (value) {
        if (pending == null) return;
        onCodeSubmitted?.call(route);
        deliver(value);
        if (saved == null) navigator.removeRoute(route);
      },
      onDone: () {
        if (!route.isCurrent) return;
        if (purpose == YubikeyRecoveryPurpose.replace) {
          navigator.pop();
          return;
        }
        if (setup != null && setup.isActive && !setup.isFirst) {
          navigator.removeRoute(setup);
          navigator.pop();
        } else {
          navigator.removeRoute(route);
          if (setup?.isCurrent == true) navigator.pop();
        }
      },
    );
    route =
        purpose == YubikeyRecoveryPurpose.replace
            ? yubikeyFadeRoute<void>(context, background: context.coconutColors.background, builder: buildCode)
            : MaterialPageRoute<void>(builder: buildCode);
    unawaited(navigator.push(route).then((_) => deliver(null)));
    onRouteOpened?.call(route);
    if (saved != null) {
      unawaited(
        saved.then((enabled) {
          if (!enabled && route.isActive) navigator.removeRoute(route);
          if (enabled && purpose == YubikeyRecoveryPurpose.replace && !route.isActive && context.mounted) {
            showYubikeyCompletionToast(context, t.yubikey_lock.manage.replaced);
          }
        }),
      );
    }
    return input.future;
  }

  @override
  State<YubikeyRecoveryCodeScreen> createState() => _YubikeyRecoveryCodeScreenState();
}

class _YubikeyRecoveryCodeScreenState extends State<YubikeyRecoveryCodeScreen> with RouteAware {
  static const _shareVisibility = MethodChannel('onl.coconut.wallet/yubikey/recovery-share');

  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _downloadButton = GlobalKey();
  late final AppLifecycleListener _lifecycle;
  ModalRoute<void>? _route;
  DialogRoute<bool>? _rerollDialog;
  bool _reentering = false;
  bool _sharing = false;
  bool _presentingNativeShare = false;
  Completer<void>? _downloadCancelled;
  Completer<void>? _shareForeground;
  bool _finished = false;
  bool _confirmed = false;
  bool _showSaved = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _clearConfirmedInput();
        if (state == AppLifecycleState.resumed) {
          _releaseShareForeground();
          if (_confirmed && !_showSaved) setState(() {});
        } else if (state == AppLifecycleState.detached ||
            (!_presentingNativeShare && (state == AppLifecycleState.hidden || state == AppLifecycleState.paused))) {
          _cancel();
        }
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of<void>(context);
    if (route != _route) {
      routeObserver.unsubscribe(this);
      _route = route;
      if (route != null) routeObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    if (_rerollDialog?.isCurrent == true) return;
    _cancel();
  }

  void _cancel() {
    if (_finished) {
      _clearConfirmedInput();
      return;
    }
    _discard();
    final route = _route;
    final dialog = _rerollDialog;
    // Navigator can be updating its history when a new route covers the draft.
    scheduleMicrotask(() {
      if (dialog != null && dialog.isActive) dialog.navigator!.removeRoute(dialog);
      if (route != null && route.isActive) route.navigator!.removeRoute(route);
    });
  }

  void _discard() {
    _finished = true;
    widget.draft.dispose();
    _input.clear();
    _cancelDownload();
    _releaseShareForeground();
    setState(() {});
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _cancelDownload();
    _releaseShareForeground();
    if (!_finished) widget.draft.dispose();
    _input.clear();
    _input.dispose();
    _inputFocus.dispose();
    _lifecycle.dispose();
    super.dispose();
  }

  bool get _canShowCode => mounted && !_finished && !_reentering && _route?.isCurrent != false;

  Future<void> _reroll() async {
    if (!_canShowCode || _sharing || _rerollDialog != null) return;
    final copy = t.yubikey_lock.recovery;
    final dialog = DialogRoute<bool>(
      context: context,
      builder:
          (dialogContext) => CoconutPopup(
            title: copy.confirm_new_code,
            description: copy.new_code_description,
            languageCode: LocaleSettings.currentLocale.languageCode,
            leftButtonText: t.cancel,
            rightButtonText: t.confirm,
            onTapLeft: () => Navigator.of(dialogContext).pop(false),
            onTapRight: () => Navigator.of(dialogContext).pop(true),
          ),
    );
    _rerollDialog = dialog;
    final result = Navigator.of(context).push(dialog);
    widget._onRouteOpened?.call(dialog);
    final confirmed = await result;
    _rerollDialog = null;
    if (!_canShowCode || confirmed != true) return;
    setState(() {
      widget.draft.reroll();
      _error = null;
    });
  }

  Future<void> _download() async {
    if (!_canShowCode || _sharing || _rerollDialog != null) return;
    final renderObject = _downloadButton.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final origin = renderObject.localToGlobal(Offset.zero) & renderObject.size;
    final cancelled = _downloadCancelled = Completer<void>();
    setState(() {
      _sharing = true;
      _error = null;
    });
    try {
      // Paint the cover before handing the file to the system UI.
      await WidgetsBinding.instance.endOfFrame;
      if (!_canShowCode) return;
      await shareYubikeyRecoveryCode(
        () => widget.draft.display,
        origin,
        () => _canShowCode,
        present: (present) => _presentNativeShare(present, cancelled.future),
      );
    } on Exception {
      if (_canShowCode) setState(() => _error = t.yubikey_lock.recovery.download_failed);
    } finally {
      _downloadCancelled = null;
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _presentNativeShare(Future<void> Function() present, Future<void> cancelled) async {
    if (await _shareVisibility.invokeMethod<bool>('begin') != true) {
      throw PlatformException(code: 'RECOVERY_SHARE_UNAVAILABLE');
    }
    _presentingNativeShare = true;
    widget._onNativeShareChanged?.call(true);
    unawaited(_watchNativeShare());
    try {
      if (_canShowCode) await Future.any([present(), cancelled]);
    } finally {
      // The plugin can report a target or dismissal before the app gets focus back.
      final state = WidgetsBinding.instance.lifecycleState;
      if (_canShowCode && state != null && state != AppLifecycleState.resumed) {
        await (_shareForeground = Completer<void>()).future;
      }
      try {
        if (await _shareVisibility.invokeMethod<bool>('end') != true && _canShowCode) _cancel();
      } finally {
        _presentingNativeShare = false;
        widget._onNativeShareChanged?.call(false);
      }
    }
  }

  void _cancelDownload() {
    final cancelled = _downloadCancelled;
    if (cancelled != null && !cancelled.isCompleted) cancelled.complete();
  }

  Future<void> _watchNativeShare() async {
    var left = true;
    try {
      left = await _shareVisibility.invokeMethod<bool>('didLeave') != false;
    } on Exception {
      // Without a platform result, there is no active scope to protect the draft.
    }
    if (left && _canShowCode) _cancel();
  }

  void _releaseShareForeground() {
    _shareForeground?.complete();
    _shareForeground = null;
  }

  void _continueToInput() {
    if (!_canShowCode || _sharing || _rerollDialog != null) return;
    setState(() {
      _reentering = true;
      _error = null;
    });
  }

  void _confirm() {
    if (_finished || !_reentering) return;
    final value = _input.text;
    final copy = t.yubikey_lock.recovery;
    try {
      if (widget.draft.confirm(value) == null) {
        setState(() => _error = copy.incorrect);
        return;
      }
    } on YubikeyRecoveryException {
      setState(() => _error = copy.invalid_format);
      return;
    }
    _finished = true;
    _confirmed = true;
    _inputFocus.unfocus();
    if (widget._saved == null || yubikeyReduceMotion(context)) {
      _clearConfirmedInput();
    }
    setState(() {});
    widget.onConfirmed(value);
    if (widget._saved == null && _route?.isCurrent == true) Navigator.of(context).pop();
  }

  void _clearConfirmedInput() {
    if (mounted && _confirmed) _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final replacing = widget._purpose == YubikeyRecoveryPurpose.replace;
    final copy = t.yubikey_lock;
    if (_finished && (!_confirmed || widget._saved == null)) {
      // Replace the whole input subtree immediately, including during the route's exit animation.
      return YubikeySetupPage(
        title: t.yubikey_lock.title,
        content: const [],
        actionLabel: null,
        onAction: null,
        progressLabel: _confirmed ? (replacing ? copy.manage.replacing : copy.setup_in_progress) : null,
      );
    }
    final colors = context.coconutColors;
    final saved = widget._saved;
    return PopScope<void>(
      canPop: !_confirmed || replacing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && !_finished) _discard();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Visibility(
            visible: !_sharing,
            maintainState: true,
            child: FutureBuilder<bool>(
              future: saved,
              builder: (context, result) {
                if (result.data == true && !_showSaved) {
                  final lifecycle = WidgetsBinding.instance.lifecycleState;
                  _showSaved =
                      !replacing ||
                      ((lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
                          !AppGuard.coverVisibleOf(context, listen: true) &&
                          ModalRoute.isCurrentOf(context) != false);
                }
                final onConfirm =
                    _confirmed ? (_showSaved ? widget._onDone : null) : (_reentering ? _confirm : _continueToInput);
                return YubikeyEnabledScreen(
                  confirmationForm: _confirmed ? null : _form(context),
                  writingDown: !_reentering,
                  allowBackAfterSubmit: replacing,
                  onFormHidden: _clearConfirmedInput,
                  saving: _confirmed && !_showSaved,
                  savingMessage: replacing ? copy.manage.replacing : null,
                  completionMessage: replacing ? copy.manage.replaced : null,
                  onConfirm: _sharing ? null : onConfirm,
                );
              },
            ),
          ),
          if (_sharing) ColoredBox(color: colors.background, child: const Center(child: CoconutLogoIcon())),
        ],
      ),
    );
  }

  Widget _form(BuildContext context) {
    final copy = t.yubikey_lock.recovery;
    final colors = context.coconutColors;
    final enrolling = widget._purpose == YubikeyRecoveryPurpose.enroll;
    final title = _reentering ? copy.confirm_code : copy.write_down;
    return YubikeySetupForm(
      content: [
        if (enrolling)
          YubikeyEnrollmentProgress(step: _reentering ? 4 : 3, label: title)
        else
          Text(title, style: CoconutTypography.heading3_21_Bold.setColor(colors.primaryText)),
        const SizedBox(height: 12),
        Text(
          _reentering ? copy.input_hint : copy.purpose,
          style: (enrolling ? CoconutTypography.body2_14 : CoconutTypography.body1_16).setColor(colors.secondaryText),
        ),
        const SizedBox(height: 24),
        if (_reentering)
          YubikeyRecoveryInput(
            controller: _input,
            focusNode: _inputFocus,
            error: _error,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          )
        else ...[
          YubikeyRecoveryReveal(groups: widget.draft.display.split('-')),
          const SizedBox(height: 16),
          Text(copy.storage_warning, style: CoconutTypography.body2_14.setColor(colors.secondaryText)),
          const SizedBox(height: 12),
          _buildRevealActions(),
          if (_error != null) Text(_error!, style: CoconutTypography.body2_14.setColor(colors.dangerText)),
        ],
      ],
    );
  }

  Widget _buildRevealActions() {
    final copy = t.yubikey_lock.recovery;
    final download = _secondaryAction(CommonActionIconPath.download, copy.download, _download, key: _downloadButton);
    return Row(
      children: [
        Expanded(child: download),
        const SizedBox(width: 10),
        Expanded(child: _secondaryAction(CommonActionIconPath.arrowReload, copy.new_code, _reroll)),
      ],
    );
  }

  Widget _secondaryAction(String icon, String label, VoidCallback onTap, {Key? key}) {
    final colors = context.coconutColors;
    return DecoratedBox(
      key: key,
      decoration: BoxDecoration(border: Border.all(color: colors.border), borderRadius: BorderRadius.circular(12)),
      child: BottomActionButton(
        iconPath: icon,
        label: label,
        onTap: onTap,
        enabled: !_sharing,
        buttonLayout: BottomActionButtonLayout.horizontal,
        iconSize: 18,
        labelMaxLines: null,
        textStyle: CoconutTypography.body2_14_Bold,
      ),
    );
  }
}
