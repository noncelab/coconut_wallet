import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

/// 불러오는 동안 자리를 채우는 반짝이는 상자. 크기는 부모가 정함
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.radius = 4});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Shimmer.fromColors(
      baseColor: colors.surfaceSkeletonBase,
      highlightColor: colors.surfaceSkeletonHighlight,
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.surfaceSkeletonBase, borderRadius: BorderRadius.circular(radius)),
      ),
    );
  }
}
