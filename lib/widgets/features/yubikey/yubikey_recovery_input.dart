import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_recovery_reveal.dart';
import 'package:flutter/material.dart';

class YubikeyRecoveryInput extends StatelessWidget {
  const YubikeyRecoveryInput({
    super.key,
    required this.controller,
    required this.focusNode,
    this.error,
    required this.onChanged,
    this.enabled = true,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String? error;
  final ValueChanged<String> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => CoconutTextField(
    controller: controller,
    focusNode: focusNode,
    enabled: enabled,
    minLines: 2,
    maxLines: 4,
    textInputType: TextInputType.multiline,
    textCapitalization: TextCapitalization.characters,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    enableInteractiveSelection: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    fontFamily: yubikeyRecoveryCodeStyle.fontFamily!,
    fontSize: yubikeyRecoveryCodeStyle.fontSize!,
    fontWeight: yubikeyRecoveryCodeStyle.fontWeight!,
    letterSpacing: yubikeyRecoveryCodeStyle.letterSpacing,
    fontFeatures: yubikeyRecoveryCodeStyle.fontFeatures,
    placeholderText: t.yubikey_lock.recovery.code_field,
    errorText: error,
    isError: error != null,
    isErrorTextMultiline: true,
    onChanged: onChanged,
  );
}
