import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// D안의 버튼처럼 전체 터치 영역을 한 번에 흐리게 한다.
class HodlPress extends StatelessWidget {
  const HodlPress({super.key, required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => onTap == null ? child : _EnabledPress(onTap: onTap!, child: child);
}

class _EnabledPress extends StatefulWidget {
  const _EnabledPress({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  State<_EnabledPress> createState() => _EnabledPressState();
}

class _EnabledPressState extends State<_EnabledPress> {
  // 자식부터 전달되는 같은 포인터 이벤트를 구분한다. 실제 탭 판정은 GestureDetector에 맡긴다.
  static final _claimed = Expando<bool>();
  static const _brighten = ColorFilter.matrix(<double>[
    1.12,
    0,
    0,
    0,
    0,
    0,
    1.12,
    0,
    0,
    0,
    0,
    0,
    1.12,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);

  int? _pointer;
  Offset _start = Offset.zero;
  bool _hover = false;
  bool _focus = false;

  void _down(PointerDownEvent event) {
    final original = event.original ?? event;
    if (event.buttons != kPrimaryButton || _claimed[original] == true) return;
    _claimed[original] = true;
    if (_pointer != null) return;
    _start = event.position;
    setState(() => _pointer = event.pointer);
  }

  void _end(PointerEvent event) {
    if (_pointer == event.pointer) _release();
  }

  void _release() {
    if (mounted && _pointer != null) setState(() => _pointer = null);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      button: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (value) => setState(() => _focus = value),
        onShowHoverHighlight: (value) => setState(() => _hover = value),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapCancel: _release,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: (event) {
              if ((event.position - _start).distance > kTouchSlop) _end(event);
            },
            onPointerCancel: _end,
            onPointerUp: _end,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border:
                    _focus
                        ? Border.all(
                          color: const Color(0xffdbff56),
                          width: 2,
                          strokeAlign: BorderSide.strokeAlignOutside,
                        )
                        : null,
              ),
              child: AnimatedOpacity(
                opacity: _pointer == null ? 1 : .73,
                duration: reduce ? Duration.zero : const Duration(milliseconds: 180),
                curve: Curves.ease,
                child: _hover ? ColorFiltered(colorFilter: _brighten, child: widget.child) : widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
