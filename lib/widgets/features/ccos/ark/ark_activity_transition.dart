import 'package:flutter/material.dart';

/// 거래 목록이 바뀔 때 흐려지며 바뀌고 높이를 부드럽게 맞춤
class ArkActivityTransition extends StatelessWidget {
  const ArkActivityTransition({super.key, required this.ids, required this.child});

  static const duration = Duration(milliseconds: 300);

  /// 보이는 거래 ID. 바뀌면 전환
  final List<Object> ids;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        layoutBuilder:
            (current, previous) =>
                Stack(alignment: Alignment.topCenter, children: [...previous, if (current != null) current]),
        child: KeyedSubtree(key: ValueKey(ids.join(',')), child: child),
      ),
    );
  }
}
