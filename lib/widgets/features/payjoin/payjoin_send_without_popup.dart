import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

enum StopSigningChoice { send, leave }

/// 두 번째 서명을 그만두려 할 때 묻는다. 바깥을 누르면 null로 서명 화면에 머문다
Future<StopSigningChoice?> askStopSigning(BuildContext context) => showDialog<StopSigningChoice>(
  context: context,
  builder:
      (dialogContext) => CoconutPopup(
        languageCode: dialogContext.read<PreferenceProvider>().language,
        title: t.payjoin.stop_sign.title,
        description: t.payjoin.stop_sign.description,
        leftButtonText: t.payjoin.stop_sign.leave,
        onTapLeft: () => Navigator.pop(dialogContext, StopSigningChoice.leave),
        rightButtonText: t.payjoin.stop_sign.send,
        onTapRight: () => Navigator.pop(dialogContext, StopSigningChoice.send),
      ),
);
