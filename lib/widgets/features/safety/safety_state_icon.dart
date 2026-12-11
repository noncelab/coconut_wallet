import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// 24×24 캔버스(안쪽 여백 2, 그림 20)로 맞춘 Wallet Health 아이콘. 옛 그림 크기를 그대로 [size]로 쓰는 호출이 같은 크기로 보이게
/// 그림 크기 그대로 [size] 상자 안에 24/20배(=그림이 [size]가 되는 크기)로 그린다. 상자는 [size]라 레이아웃은 그대로다.
const _paddedWalletHealthIcons = {
  'assets/svg/features/wallet-health/ambulance.svg',
  'assets/svg/features/wallet-health/check.svg',
  'assets/svg/features/wallet-health/check-circle-filled.svg',
  'assets/svg/features/wallet-health/circle-empty.svg',
  'assets/svg/features/wallet-health/clock-filled.svg',
  'assets/svg/features/wallet-health/incognito.svg',
  'assets/svg/features/wallet-health/light-emergency-on.svg',
  'assets/svg/features/wallet-health/password-lock.svg',
  'assets/svg/features/wallet-health/secure-backup.svg',
  'assets/svg/features/wallet-health/triangle-warning-filled.svg',
  'assets/svg/features/wallet-health/wallet-activity.svg',
  'assets/svg/features/wallet-health/watering.svg',
};

Widget safetyPaddedIcon(String path, double size, {Color? color, String? semanticsLabel}) {
  final canvas = size * 24 / 20;
  return SizedBox.square(
    dimension: size,
    child: OverflowBox(
      minWidth: canvas,
      maxWidth: canvas,
      minHeight: canvas,
      maxHeight: canvas,
      child: SvgPicture.asset(
        path,
        width: canvas,
        height: canvas,
        semanticsLabel: semanticsLabel,
        colorFilter: color == null ? null : ColorFilter.mode(color, BlendMode.srcIn),
      ),
    ),
  );
}

/// 24 캔버스로 맞춘 Wallet Health 아이콘이면 [safetyPaddedIcon], 아니면 [size]로 그냥 그린다
Widget safetyIcon(String path, double size, {Color? color, String? semanticsLabel}) {
  if (_paddedWalletHealthIcons.contains(path)) {
    return safetyPaddedIcon(path, size, color: color, semanticsLabel: semanticsLabel);
  }
  return SvgPicture.asset(
    path,
    width: size,
    height: size,
    semanticsLabel: semanticsLabel,
    colorFilter: color == null ? null : ColorFilter.mode(color, BlendMode.srcIn),
  );
}

/// 상태 아이콘을 [size] 정사각형 가운데에 그린다(상태칩·Safety Status 위젯·지갑 상세 알약 공용).
/// `triangleWarning`은 원화가 상자를 꽉 채워 같은 크기의 다른 아이콘보다 크고 굵어 보여서 16 상자에 13.5, 24 상자에 20
/// (그 밖의 크기는 24와 같은 비율)으로 줄인다. [color]가 null이면 원래 색 그대로(예: cloud-disconnected).
Widget safetyStateIcon(String path, double size, Color? color) {
  if (_paddedWalletHealthIcons.contains(path)) return safetyPaddedIcon(path, size, color: color);
  final inner = path == CommonStateIconPath.triangleWarning ? (size == 16 ? 13.5 : size * 20 / 24) : size;
  return SizedBox.square(
    dimension: size,
    child: Center(
      child: SvgPicture.asset(
        path,
        width: inner,
        height: inner,
        colorFilter: color == null ? null : ColorFilter.mode(color, BlendMode.srcIn),
      ),
    ),
  );
}
