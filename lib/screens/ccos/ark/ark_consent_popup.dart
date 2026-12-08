import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Bark Wallet을 복원하기 전 확인. 확인하면 true
Future<bool> showArkRestoreConsentPopup(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => CoconutPopup(
            languageCode: context.read<PreferenceProvider>().language,
            title: t.ark_wallet.consent_title,
            description: t.ark_wallet.consent_restore_history,
            wrapDescriptionByWords: true,
            rightButtonText: t.ark_wallet.consent_confirm,
            onTapRight: () => Navigator.of(dialogContext).pop(true),
          ),
    ) ??
    false;
