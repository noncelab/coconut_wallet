import 'package:flutter/material.dart';

/// 살아 있는 상태를 알리는, 주변이 천천히 빛나는 점
class GlowDot extends StatefulWidget {
  final Color color;
  final double size;
  const GlowDot({super.key, required this.color, this.size = 6});

  @override
  State<GlowDot> createState() => _GlowDotState();
}

class _GlowDotState extends State<GlowDot> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.size / 6;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: 0.2 + 0.4 * t),
                blurRadius: (1 + 3 * t) * scale,
                spreadRadius: (0.5 + 1.5 * t) * scale,
              ),
            ],
          ),
        );
      },
    );
  }
}
