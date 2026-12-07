import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutTextField, CoconutPopup;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// 시트가 돌려주는 값: 제출한 패스프레이즈와, 그 제출에서 유비키를 물었는지([lockOn]).
typedef HotWalletPassphraseSubmission = ({Uint8List passphrase, bool lockOn});

class HotWalletPassphraseInputSheet extends StatefulWidget {
  const HotWalletPassphraseInputSheet({
    super.key,
    required this.requiresAuthentication,
    required this.showIncorrectError,
    required this.onAuthenticationStarted,
    required this.onPassphraseInputResumed,
  });

  final bool requiresAuthentication;
  final bool showIncorrectError;
  final Future<void> Function() onAuthenticationStarted;
  final VoidCallback onPassphraseInputResumed;

  @override
  State<HotWalletPassphraseInputSheet> createState() => _HotWalletPassphraseInputSheetState();
}

class _HotWalletPassphraseInputSheetState extends State<HotWalletPassphraseInputSheet> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _isSubmitting = false;
  late bool _isIncorrect;
  bool _isPassphraseVisible = false;

  @override
  void initState() {
    super.initState();
    _isIncorrect = widget.showIncorrectError;
    _controller.addListener(_handleChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _handleChanged() {
    if (!mounted) return;
    setState(() {
      if (_controller.text.isNotEmpty) _isIncorrect = false;
    });
  }

  Future<void> _complete() async {
    if (_controller.text.isEmpty || _isSubmitting) return;
    _focusNode.unfocus();
    // 인증하는 동안 입력이 바뀌어도 넘기는 값은 제출한 순간의 글자다.
    final submitted = _controller.text;
    setState(() => _isSubmitting = true);
    if (widget.requiresAuthentication) {
      await widget.onAuthenticationStarted();
      if (!mounted) return;
    }
    // PIN이 없어도 유비키 잠금이 켜져 있으면 물어야 하므로 게이트는 항상 부른다.
    final gate = await YubikeyGate.run(context, beforeKey: _hidePassphrase);
    if (!mounted) return;
    // 인증하는 동안 다른 화면이 이 시트를 덮었으면 닫지 않는다. 닫으면 그 화면이 닫히고 제출한 값을 받는다.
    final covered = ModalRoute.of(context)?.isCurrent == false;
    if (!gate.isPassed || covered) {
      setState(() => _isSubmitting = false);
      if (!gate.isPassed) await showYubikeyGateFailure(context, gate);
      if (widget.requiresAuthentication) widget.onPassphraseInputResumed();
      return;
    }

    final HotWalletPassphraseSubmission submission = (
      passphrase: Uint8List.fromList(utf8.encode(submitted)),
      lockOn: gate.lockOn,
    );
    Navigator.pop(context, submission);
  }

  /// 유비키 창이 뜨기 전에 보이게 해 둔 패스프레이즈를 다시 가린다.
  Future<void> _hidePassphrase() async {
    if (!_isPassphraseVisible || !mounted) return;
    setState(() => _isPassphraseVisible = false);
    await WidgetsBinding.instance.endOfFrame;
  }

  @override
  void dispose() {
    _controller.removeListener(_handleChanged);
    _controller.clear();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _focusNode.unfocus,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CoconutTextField(
                key: const ValueKey('hot-wallet-passphrase-input'),
                padding: const EdgeInsets.only(left: 16),
                controller: _controller,
                focusNode: _focusNode,
                onChanged: (_) {},
                isError: _isIncorrect,
                errorText: _isIncorrect ? t.wallet_home_screen.hot_wallet_setup.passphrase_incorrect : null,
                descriptionText: widget.showIncorrectError ? ' ' : null,
                obscureText: !_isPassphraseVisible,
                autocorrect: false,
                enableSuggestions: false,
                maxLines: 1,
                textInputAction: TextInputAction.done,
                placeholderText: t.passphrase_input_text_field.placeholder,
                suffix: IconButton(
                  iconSize: 16,
                  padding: EdgeInsets.zero,
                  onPressed: () => setState(() => _isPassphraseVisible = !_isPassphraseVisible),
                  icon: SvgPicture.asset(
                    _isPassphraseVisible ? CommonVisibilityIconPath.eye : CommonVisibilityIconPath.eyeCrossed,
                    width: 16,
                    height: 16,
                    colorFilter: ColorFilter.mode(context.coconutColors.iconSecondary, BlendMode.srcIn),
                  ),
                ),
                onEditingComplete: _complete,
              ),
              CoconutLayout.spacing_500h,
              InlineActionButton(
                text: t.sign,
                isActive: _controller.text.isNotEmpty && !_isSubmitting,
                onPressed: _complete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
