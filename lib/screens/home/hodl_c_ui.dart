part of 'hodl_board.dart';

class _CColors {
  final bool dark;
  const _CColors(this.dark);

  Color get bg => dark ? const Color(0xff0b0b0e) : const Color(0xfff1f3f6);
  Color get card => dark ? const Color(0xff1c1d22) : Colors.white;
  Color get ink => dark ? Colors.white : const Color(0xff17181c);
  Color get sub => dark ? const Color(0xffa6a8b3) : const Color(0xff5f636e);
  Color get mute => dark ? const Color(0xff5b5e6b) : const Color(0xffbec3cd);
  Color get line => dark ? const Color(0xff33353e) : const Color(0xffe4e7ec);
  Color get soft => dark ? const Color(0xff2a2b3a) : const Color(0xffecebfd);
  Color get accent => dark ? const Color(0xff9c93ff) : const Color(0xff5546dc);
  Color get btn => ink;
  Color get btnInk => dark ? const Color(0xff121318) : Colors.white;
}

extension _CUI on _BoardState {
  _CColors get c => _CColors(Theme.of(context).brightness == Brightness.dark);
  bool get cReduced => MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
  String cBtc(int sats, {bool unit = true}) =>
      hidden ? '••••••' : '${sats < 0 ? '-' : ''}${_btc(sats.abs())}${unit ? " BTC" : ""}';
  int get cPocketCount => wallets.fold(
    0,
    (count, w) =>
        count +
        vm.data.utxosOf(w.id).where((u) => u.status == UtxoStatus.unspent || u.status == UtxoStatus.locked).length,
  );
  TextStyle cStyle(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w400,
    double height = 1.45,
    bool number = false,
  }) => (number ? CoconutTypography.body2_14_NumberBold : CoconutTypography.body2_14).copyWith(
    color: color ?? c.ink,
    fontSize: size,
    height: height,
    fontWeight: weight,
    letterSpacing: -size * .018,
    fontFamilyFallback: const [CoconutTypography.kTextFontFamily],
  );
  Widget cText(
    String text,
    double size, {
    Color? color,
    bool bold = false,
    int? lines,
    bool number = false,
    TextAlign? align,
  }) => Text(
    text,
    textAlign: align,
    maxLines: lines,
    overflow: lines == null ? null : TextOverflow.ellipsis,
    style: cStyle(size, color: color, number: number, weight: bold ? FontWeight.w700 : FontWeight.w400),
  );

  Widget cCard(Widget child, {double padding = 20, VoidCallback? onTap}) => HodlPress(
    onTap: onTap,
    child: Container(
      width: double.infinity,
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(20)),
      child: child,
    ),
  );

  Widget cTitle(String title, {VoidCallback? onTap}) => HodlPress(
    onTap: onTap,
    child: Row(
      children: [
        Expanded(child: cText(title, 18, bold: true)),
        if (onTap != null) Icon(Icons.chevron_right_rounded, size: 22, color: c.sub),
      ],
    ),
  );

  Widget cButton(String title, VoidCallback? onTap, {bool primary = false, bool compact = false}) => HodlPress(
    onTap: onTap,
    child: Opacity(
      opacity: onTap == null ? .46 : 1,
      child: Container(
        alignment: compact ? null : Alignment.center,
        constraints: BoxConstraints(minHeight: primary ? 50 : 44),
        padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 18, vertical: 10),
        decoration: BoxDecoration(
          color: primary ? c.btn : c.soft,
          borderRadius: BorderRadius.circular(primary ? 16 : 13),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            cText(title, compact ? 14 : 16, color: primary ? c.btnInk : c.accent, bold: true, align: TextAlign.center),
          ],
        ),
      ),
    ),
  );

  Widget cSegments(List<String> labels, int selected, ValueChanged<int> onChanged, {bool flat = false}) {
    if (!flat) {
      return CoconutSegmentedControl(
        selectedColor: c.card,
        segmentedControlContainerColor: c.bg,
        selectedTextColor: c.ink,
        unselectedTextColor: c.sub,
        isSelected: [for (final (i, _) in labels.indexed) selected == i],
        onPressed: onChanged,
        showAnimation: !cReduced,
        labelPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
        children: [for (final label in labels) FittedBox(fit: BoxFit.scaleDown, child: Text(label))],
      );
    }
    return Row(
      children: [
        for (final (i, label) in labels.indexed)
          Expanded(
            child: Semantics(
              selected: selected == i,
              child: HodlPress(
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: Duration(milliseconds: cReduced ? 0 : 180),
                  height: 44,
                  alignment: Alignment.center,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: selected == i ? c.soft : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: cText(label, 15, color: selected == i ? c.ink : c.sub, bold: true),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget cCoconut(double size, {bool alert = false, VoidCallback? onTap}) =>
      _CCoconut(size: size, alert: alert, rim: c.card, onTap: onTap);

  Widget cGrow(Widget Function(double) builder, {Key? key}) =>
      cReduced
          ? builder(1)
          : TweenAnimationBuilder<double>(
            key: key,
            tween: Tween(begin: 0, end: 1),
            curve: Curves.easeOutCubic,
            duration: const Duration(milliseconds: 920),
            builder: (_, v, _) => builder(v),
          );

  Widget cProgress(double progress) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: cGrow(
      (v) => LinearProgressIndicator(
        value: progress.clamp(0, 1) * v,
        minHeight: 10,
        backgroundColor: c.line,
        color: c.accent,
      ),
      key: ValueKey(progress),
    ),
  );

  Future<T?> cSheet<T>(String title, Widget child) => showModalBottomSheet<T>(
    context: context,
    backgroundColor: c.card,
    useSafeArea: true,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder:
        (ctx) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(5)),
                ),
              ),
              const SizedBox(height: 20),
              cText(title, 21, bold: true),
              const SizedBox(height: 16),
              child,
            ],
          ),
        ),
  );
}

// One continuous periodic motion. The gesture has its own clock so it can
// ease back into the current pose without restarting the idle animation.
class _CCoconut extends StatefulWidget {
  final double size;
  final bool alert;
  final Color rim;
  final VoidCallback? onTap;
  const _CCoconut({required this.size, required this.alert, required this.rim, this.onTap});
  @override
  State<_CCoconut> createState() => _CCoconutState();
}

class _CCoconutState extends State<_CCoconut> with TickerProviderStateMixin {
  late final idle = AnimationController(vsync: this, duration: const Duration(seconds: 5));
  late final hello = AnimationController(vsync: this, duration: const Duration(milliseconds: 960));
  bool still = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    still = MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    if (still) {
      idle.reset();
      hello.reset();
    } else if (!idle.isAnimating) {
      idle.repeat();
    }
  }

  @override
  void dispose() {
    idle.dispose();
    hello.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Semantics(
      label: widget.alert && widget.onTap != null ? t.hodl_c.check_title : t.hodl_board.greet,
      child: HodlPress(
        onTap: () {
          if (!still) hello.forward(from: 0);
          widget.onTap?.call();
        },
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: s,
            child: AnimatedBuilder(
              animation: Listenable.merge([idle, hello]),
              child: Image.asset(
                'assets/images/hodl_c/coconut.webp',
                excludeFromSemantics: true,
                filterQuality: FilterQuality.medium,
              ),
              builder: (_, actor) {
                final phase = idle.value * math.pi * 2;
                final wave = math.sin(math.pi * hello.value);
                final breath = math.sin(2 * phase);
                final lift = s * (.021 * breath + .10 * wave * math.sin(2 * math.pi * hello.value).abs());
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: Transform.translate(
                        offset: Offset(0, -lift),
                        child: Transform.rotate(
                          alignment: Alignment.bottomCenter,
                          angle: .038 * math.sin(phase) + wave * .19 * math.sin(hello.value * math.pi * 4),
                          child: Transform.scale(
                            alignment: Alignment.bottomCenter,
                            scaleY: 1 + .014 * breath + .04 * wave,
                            child: actor,
                          ),
                        ),
                      ),
                    ),
                    if (widget.alert)
                      Positioned(
                        right: -s * .026,
                        top: s * .19,
                        child: Transform.scale(
                          scale: 1 + .06 * math.sin(3 * phase),
                          child: Container(
                            width: s * .29,
                            height: s * .29,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xffe8622c),
                              border: Border.all(color: widget.rim, width: 2),
                            ),
                            child: Text(
                              '!',
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(
                                color: Colors.white,
                                height: 1,
                                fontSize: s * .165,
                                fontFamily: CoconutTypography.kTextFontFamily,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

// Do not spend the lower cards' entrance animations while the user is still
// looking at the chart. Keep their layout in place for scroll restoration.
class _CReveal extends StatefulWidget {
  const _CReveal({required this.child});
  final Widget child;
  @override
  State<_CReveal> createState() => _CRevealState();
}

class _CRevealState extends State<_CReveal> {
  ScrollPosition? _position;
  bool _shown = false;
  bool _waiting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shown) return;
    _position?.removeListener(_check);
    _position = Scrollable.of(context).position..addListener(_check);
    _check();
  }

  @override
  void didUpdateWidget(_CReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _check();
  }

  void _check() {
    if (_shown || _waiting) return;
    _waiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _waiting = false;
      if (!mounted || _shown) return;
      final box = context.findRenderObject() as RenderBox?;
      final p = _position;
      if (box == null || !box.hasSize || p == null || !p.hasContentDimensions) return;
      final top = RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
      if (top > p.pixels + p.viewportDimension + 20 || top + box.size.height < p.pixels) return;
      p.removeListener(_check);
      setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown
          ? HodlEntrance(index: 0, child: widget.child)
          : Opacity(opacity: 0, child: TickerMode(enabled: false, child: widget.child));
}
