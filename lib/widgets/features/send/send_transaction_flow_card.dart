import 'dart:math';
import 'package:coconut_wallet/constants/icon_path.dart';

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class FlowOutputTapTarget {
  final String address;
  final int amount;
  final int outputIndex;
  final bool isChange;

  const FlowOutputTapTarget({
    required this.address,
    required this.amount,
    required this.outputIndex,
    this.isChange = false,
  });
}

enum SendTransactionFlowCardMode { plain, navigable }

class SendTransactionFlowCard extends StatefulWidget {
  final List<int?> inputAmounts;
  final List<int> externalOutputAmounts;
  final List<int> changeOutputAmounts;
  final int? fee;
  final BitcoinUnit currentUnit;
  final SendTransactionFlowCardMode mode;
  final List<FlowOutputTapTarget>? externalOutputTapTargets;

  // 앱 내 등록된 지갑의 utxo 상세 화면으로 이동 가능한 주소 목록
  final List<FlowOutputTapTarget>? navigableOutputTapTargets;
  final bool Function(String address)? isOutputMine;
  final int? walletId;
  final bool Function(int walletId, String address)? isOutputToMyWallet;
  final void Function(FlowOutputTapTarget target)? onOutputTap;
  final TransactionStatus? transactionStatus;

  // 트랜잭션 출력 순서대로 정렬된 전체 목록. mode==navigable && received/receiving 시 내 출력 우선 표시에 사용.
  final List<FlowOutputTapTarget>? orderedOutputs;

  final Set<int> myInputIndexes;

  // 페이조인으로 보내기 전: 받는 사람 코인 자리를 점선으로, 수수료·잔돈은 이만큼까지 바뀔 수 있다
  final bool showsCounterpartyInput;
  final int counterpartyFeeCap;

  const SendTransactionFlowCard({
    super.key,
    required this.inputAmounts,
    required this.externalOutputAmounts,
    required this.changeOutputAmounts,
    required this.fee,
    required this.currentUnit,
    this.mode = SendTransactionFlowCardMode.plain,
    this.externalOutputTapTargets,
    this.navigableOutputTapTargets,
    this.isOutputMine,
    this.walletId,
    this.isOutputToMyWallet,
    this.onOutputTap,
    this.transactionStatus,
    this.orderedOutputs,
    this.myInputIndexes = const {},
    this.showsCounterpartyInput = false,
    this.counterpartyFeeCap = 0,
  });

  @override
  State<SendTransactionFlowCard> createState() => _SendTransactionFlowCardState();
}

class _SendTransactionFlowCardState extends State<SendTransactionFlowCard> with SingleTickerProviderStateMixin {
  // 연결선이 입출력 글자와 띄우는 간격. 입력 칸은 글자 뒤로 두 배를 더 갖고, 선은 그 가운데에서 시작한다.
  static const double _lineGap = 8;

  final GlobalKey _paintAreaKey = GlobalKey();
  List<GlobalKey> _inputKeys = [];
  List<GlobalKey> _outputKeys = [];

  List<Offset> _inputAnchors = const [];
  List<Offset> _outputAnchors = const [];
  AnimationController? _flowController;

  @override
  void initState() {
    super.initState();
    _flowController = AnimationController(vsync: this, duration: const Duration(milliseconds: 2300))..repeat();
  }

  @override
  void dispose() {
    _flowController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _flowController ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 2300))..repeat();

    final inputNodes = _buildInputNodes(context);
    var outputNodes = _buildOutputNodes(context);
    if (widget.showsCounterpartyInput && inputNodes.isNotEmpty) {
      inputNodes.add(
        _FlowNode(
          type: _FlowNodeType.input,
          title: t.payjoin.send.flow_receiver_coin,
          amount: null,
          amountLabel: '',
          isPending: true,
        ),
      );
      final cap = widget.counterpartyFeeCap;
      if (cap > 0) {
        outputNodes = [
          for (final node in outputNodes)
            switch (node.type) {
              _FlowNodeType.fee when node.amount != null => node.withAmount(node.amount! + cap, (text) => '≤ $text'),
              _FlowNodeType.change when node.amount != null => node.withAmount(
                max(0, node.amount! - cap),
                (text) => '≥ $text',
              ),
              _ => node,
            },
        ];
      }
    }

    if (inputNodes.isEmpty || outputNodes.isEmpty) {
      return const SizedBox.shrink();
    }

    _syncNodeKeys(inputNodes.length, outputNodes.length);

    const double rowHeight = 58;
    const double rowGap = 8;
    const double curveWidth = 128;

    final int maxRows = max(inputNodes.length, outputNodes.length);
    final double canvasHeight = maxRows * rowHeight + (maxRows - 1) * rowGap;

    final inputY = _buildAnchorY(
      nodeCount: inputNodes.length,
      containerHeight: canvasHeight,
      rowHeight: rowHeight,
      rowGap: rowGap,
    );
    final outputY = _buildAnchorY(
      nodeCount: outputNodes.length,
      containerHeight: canvasHeight,
      rowHeight: rowHeight,
      rowGap: rowGap,
    );

    return Container(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), color: context.coconutColors.surface),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      // 접기·펴기처럼 카드가 다시 빌드되지 않고 폭만 바뀌어도 연결선 기준점을 다시 잰다.
      child: _RemeasureOnLayout(
        onLayout: _measureAnchors,
        child: SizedBox(
          key: _paintAreaKey,
          height: canvasHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _flowController!,
                    builder: (context, child) {
                      return CustomPaint(
                        painter: _FlowConnectionPainter(
                          inputAnchors: _inputAnchors,
                          outputAnchors: _outputAnchors,
                          pendingInputIndexes: {
                            for (final (index, node) in inputNodes.indexed)
                              if (node.isPending) index,
                          },
                          flowProgress: _flowController!.value,
                          lineColor: context.coconutColors.txFlowLine,
                          primaryFlowColor: context.coconutColors.sendingColor,
                          secondaryFlowColor: context.coconutColors.receivingColor,
                        ),
                      );
                    },
                  ),
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  // 입출력 칸은 글자 폭에 맞춰 카드 양 끝에 붙이고(글자 영역은 최대 남는 폭의 절반), 가운데 연결선이
                  // 입력 글자 바로 뒤부터 출력 글자 바로 앞까지 이어진다. 입력 칸은 선과 띄울 간격만큼 더 넓다.
                  final share = (constraints.maxWidth - curveWidth) / 2;
                  return Row(
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: share + _lineGap * 2),
                        child: IntrinsicWidth(
                          // 글자 폭을 1pt 단위로 올림해 반올림 오차로 줄바꿈되지 않게 한다.
                          stepWidth: 1,
                          child: Padding(
                            padding: const EdgeInsets.only(right: _lineGap * 2),
                            child: _buildNodeStack(
                              nodes: inputNodes,
                              nodeKeys: _inputKeys,
                              anchorY: inputY,
                              height: canvasHeight,
                              rowHeight: rowHeight,
                              isLeft: true,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: share),
                        child: IntrinsicWidth(
                          // 글자 폭을 1pt 단위로 올림해 반올림 오차로 줄바꿈되지 않게 한다.
                          stepWidth: 1,
                          child: _buildNodeStack(
                            nodes: outputNodes,
                            nodeKeys: _outputKeys,
                            anchorY: outputY,
                            height: canvasHeight,
                            rowHeight: rowHeight,
                            isLeft: false,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNodeStack({
    required List<_FlowNode> nodes,
    required List<GlobalKey> nodeKeys,
    required List<double> anchorY,
    required double height,
    required double rowHeight,
    required bool isLeft,
  }) {
    // 행 위치는 이전과 같다(가운데 정렬된 고정 간격). Column이라서 칸이 가장 넓은 행의 글자 폭을 알 수 있다.
    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: List.generate(nodes.length, (index) {
          final top = anchorY[index] - rowHeight / 2;
          final previousBottom = index == 0 ? 0.0 : anchorY[index - 1] + rowHeight / 2;
          return Padding(
            padding: EdgeInsets.only(top: top - previousBottom),
            child: SizedBox(
              height: rowHeight,
              child: _FlowNodeTile(
                key: nodeKeys[index],
                node: nodes[index],
                currentUnit: widget.currentUnit,
                isLeft: isLeft,
                walletId: widget.walletId,
                isOutputToMyWallet: widget.isOutputToMyWallet,
                onOutputTap: widget.onOutputTap,
                transactionStatus: widget.transactionStatus,
              ),
            ),
          );
        }),
      ),
    );
  }

  void _syncNodeKeys(int inputCount, int outputCount) {
    if (_inputKeys.length != inputCount) {
      _inputKeys = List.generate(inputCount, (_) => GlobalKey());
    }
    if (_outputKeys.length != outputCount) {
      _outputKeys = List.generate(outputCount, (_) => GlobalKey());
    }
  }

  void _measureAnchors() {
    if (!mounted) {
      return;
    }

    final rootBox = _paintAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (rootBox == null) {
      return;
    }

    final inputAnchors = <Offset>[];
    for (final key in _inputKeys) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) {
        return;
      }
      final globalPoint = box.localToGlobal(Offset(box.size.width + _lineGap, box.size.height / 2));
      inputAnchors.add(rootBox.globalToLocal(globalPoint));
    }

    final outputAnchors = <Offset>[];
    for (final key in _outputKeys) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) {
        return;
      }
      final globalPoint = box.localToGlobal(Offset(-_lineGap, box.size.height / 2));
      outputAnchors.add(rootBox.globalToLocal(globalPoint));
    }

    if (!_sameOffsetList(_inputAnchors, inputAnchors) || !_sameOffsetList(_outputAnchors, outputAnchors)) {
      setState(() {
        _inputAnchors = inputAnchors;
        _outputAnchors = outputAnchors;
      });
    }
  }

  bool _sameOffsetList(List<Offset> a, List<Offset> b) {
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if ((a[i].dx - b[i].dx).abs() > 0.5 || (a[i].dy - b[i].dy).abs() > 0.5) {
        return false;
      }
    }
    return true;
  }

  List<_FlowNode> _buildInputNodes(BuildContext context) {
    if (widget.inputAmounts.isEmpty) {
      return [];
    }

    if (widget.inputAmounts.length <= 5) {
      return List.generate(
        widget.inputAmounts.length,
        (index) => _FlowNode(
          type: _FlowNodeType.input,
          title: _localizedInputTitle(context, index),
          amount: widget.inputAmounts[index],
          isMyInput: widget.myInputIndexes.contains(index),
        ),
      );
    }

    return [
      _FlowNode(
        type: _FlowNodeType.input,
        title: _localizedInputTitle(context, 0),
        amount: widget.inputAmounts[0],
        isMyInput: widget.myInputIndexes.contains(0),
      ),
      _FlowNode(
        type: _FlowNodeType.input,
        title: _localizedInputTitle(context, 1),
        amount: widget.inputAmounts[1],
        isMyInput: widget.myInputIndexes.contains(1),
      ),
      _FlowNode(
        type: _FlowNodeType.input,
        title: _localizedInputTitle(context, 2),
        amount: widget.inputAmounts[2],
        isMyInput: widget.myInputIndexes.contains(2),
      ),
      const _FlowNode(type: _FlowNodeType.ellipsis, title: '...', amount: null),
      _FlowNode(
        type: _FlowNodeType.input,
        title: _localizedInputTitle(context, widget.inputAmounts.length - 1),
        amount: widget.inputAmounts.last,
        isMyInput: widget.myInputIndexes.contains(widget.inputAmounts.length - 1),
      ),
    ];
  }

  List<_FlowNode> _buildOutputNodes(BuildContext context) {
    final useOrderedReceivingLogic =
        widget.mode == SendTransactionFlowCardMode.navigable &&
        widget.transactionStatus != null &&
        (widget.transactionStatus == TransactionStatus.received ||
            widget.transactionStatus == TransactionStatus.receiving) &&
        widget.orderedOutputs != null &&
        widget.isOutputMine != null;

    if (useOrderedReceivingLogic) {
      return _buildOutputNodesForReceiving(context);
    }
    return _buildOutputNodesDefault(context);
  }

  bool _isInNavigableTargets(FlowOutputTapTarget target) {
    final navigable = widget.navigableOutputTapTargets ?? [];
    return navigable.any((n) => n.outputIndex == target.outputIndex && n.address == target.address);
  }

  List<_FlowNode> _buildOutputNodesForReceiving(BuildContext context) {
    final List<_FlowNode> nodes = [];
    final ordered = widget.orderedOutputs!;
    final isOutputMine = widget.isOutputMine!;
    final isNavigable = widget.onOutputTap != null;

    final ours = ordered.where((t) => isOutputMine(t.address)).toList();
    final ourIndices = {for (final t in ours) t.outputIndex};

    // navigable 모드: 수수료를 가장 위에 표시
    nodes.add(_FlowNode(type: _FlowNodeType.fee, title: t.fee, amount: widget.fee));

    // 4개 이하면 전부 순서대로 표시
    if (ordered.length <= 4) {
      for (final target in ordered) {
        final isMine = isOutputMine(target.address);
        final canNavigate = isMine && _isInNavigableTargets(target);
        nodes.add(
          _FlowNode(
            type: _FlowNodeType.output,
            title: _localizedOutputTitle(context, target.outputIndex),
            amount: target.amount,
            tapTarget: isNavigable && canNavigate ? target : null,
            isMyOutput: isMine,
            outputAddress: isMine ? target.address : null,
          ),
        );
      }
    } else {
      // [출력 0, ..., 출력 30(내 출력), ..., 출력 32, 수수료] 형태로 트랜잭션 순서 유지 (0-based)
      final first = ordered.first;
      final isMineFirst = isOutputMine(first.address);
      final canNavigateFirst = isMineFirst && _isInNavigableTargets(first);
      nodes.add(
        _FlowNode(
          type: _FlowNodeType.output,
          title: _localizedOutputTitle(context, first.outputIndex),
          amount: first.amount,
          tapTarget: isNavigable && canNavigateFirst ? first : null,
          isMyOutput: isMineFirst,
          outputAddress: isMineFirst ? first.address : null,
        ),
      );

      int i = 1;
      while (i < ordered.length - 1) {
        final target = ordered[i];
        if (ourIndices.contains(target.outputIndex)) {
          final canNavigate = _isInNavigableTargets(target);
          nodes.add(
            _FlowNode(
              type: _FlowNodeType.output,
              title: _localizedOutputTitle(context, target.outputIndex),
              amount: target.amount,
              tapTarget: isNavigable && canNavigate ? target : null,
              isMyOutput: true,
              outputAddress: target.address,
            ),
          );
          i++;
        } else {
          nodes.add(const _FlowNode(type: _FlowNodeType.ellipsis, title: '...', amount: null));
          while (i < ordered.length - 1 && !ourIndices.contains(ordered[i].outputIndex)) {
            i++;
          }
        }
      }

      if (ordered.length > 1) {
        final last = ordered.last;
        final isMineLast = isOutputMine(last.address);
        final canNavigateLast = isMineLast && _isInNavigableTargets(last);
        nodes.add(
          _FlowNode(
            type: _FlowNodeType.output,
            title: _localizedOutputTitle(context, last.outputIndex),
            amount: last.amount,
            tapTarget: isNavigable && canNavigateLast ? last : null,
            outputAddress: isMineLast ? last.address : null,
          ),
        );
      }
    }

    return nodes;
  }

  List<_FlowNode> _buildOutputNodesDefault(BuildContext context) {
    final List<_FlowNode> nodes = [];
    final bool hasChange = widget.changeOutputAmounts.isNotEmpty;
    final bool isNavigable =
        widget.mode == SendTransactionFlowCardMode.navigable &&
        widget.onOutputTap != null &&
        widget.isOutputMine != null;
    final externalTargets = widget.externalOutputTapTargets ?? [];
    final navigableTargets = widget.navigableOutputTapTargets ?? [];

    // navigable 모드: 수수료 노드 가장 먼저 표시
    if (isNavigable) {
      nodes.add(_FlowNode(type: _FlowNodeType.fee, title: t.fee, amount: widget.fee));
    }

    // Show all external outputs when (external output rows + change row) <= 4.
    final int outputAndChangeRowCount = widget.externalOutputAmounts.length + (hasChange ? 1 : 0);
    final bool shouldShowAllExternal = outputAndChangeRowCount <= 4;

    if (shouldShowAllExternal) {
      for (int i = 0; i < widget.externalOutputAmounts.length; i++) {
        final target = i < externalTargets.length ? externalTargets[i] : null;
        final isMine = isNavigable && target != null && widget.isOutputMine!(target.address);
        final canNavigate = isMine && _isInNavigableTargets(target);
        nodes.add(
          _FlowNode(
            type: _FlowNodeType.output,
            title: _localizedOutputTitle(context, target?.outputIndex ?? i),
            amount: widget.externalOutputAmounts[i],
            tapTarget: canNavigate ? target : null,
          ),
        );
      }
    } else {
      // external output이 5개 이상일 때 화면에 보이는 첫 번째, 마지막 출력에 대한 탭 타겟
      final firstTarget = externalTargets.isNotEmpty ? externalTargets.first : null;
      final lastTarget = externalTargets.length > 1 ? externalTargets.last : null;
      final canNavigateFirst =
          isNavigable &&
          firstTarget != null &&
          widget.isOutputMine!(firstTarget.address) &&
          _isInNavigableTargets(firstTarget);
      final canNavigateLast =
          isNavigable &&
          lastTarget != null &&
          widget.isOutputMine!(lastTarget.address) &&
          _isInNavigableTargets(lastTarget);
      nodes.add(
        _FlowNode(
          type: _FlowNodeType.output,
          title: _localizedOutputTitle(context, firstTarget?.outputIndex ?? 0),
          amount: widget.externalOutputAmounts.first,
          tapTarget: canNavigateFirst ? firstTarget : null,
        ),
      );
      nodes.add(const _FlowNode(type: _FlowNodeType.ellipsis, title: '...', amount: null));
      nodes.add(
        _FlowNode(
          type: _FlowNodeType.output,
          title: _localizedOutputTitle(context, lastTarget?.outputIndex ?? widget.externalOutputAmounts.length - 1),
          amount: widget.externalOutputAmounts.last,
          tapTarget: canNavigateLast ? lastTarget : null,
        ),
      );
    }

    if (!isNavigable) {
      nodes.add(_FlowNode(type: _FlowNodeType.fee, title: t.fee, amount: widget.fee));
    }

    if (hasChange) {
      final navigableTarget = navigableTargets.isNotEmpty ? navigableTargets.first : null;
      nodes.add(
        _FlowNode(
          type: _FlowNodeType.change,
          title: t.change,
          amount: widget.changeOutputAmounts.fold<int>(0, (sum, amount) => sum + amount),
          tapTarget: isNavigable && navigableTarget != null ? navigableTarget : null,
        ),
      );
    }
    return nodes;
  }

  List<double> _buildAnchorY({
    required int nodeCount,
    required double containerHeight,
    required double rowHeight,
    required double rowGap,
  }) {
    final totalHeight = nodeCount * rowHeight + (nodeCount - 1) * rowGap;
    final topPadding = (containerHeight - totalHeight) / 2;
    final step = rowHeight + rowGap;
    return List.generate(nodeCount, (index) => topPadding + rowHeight / 2 + step * index);
  }

  String _localizedInputTitle(BuildContext context, int index) {
    return t.send_confirm_screen.flow_input_title(index: index);
  }

  String _localizedOutputTitle(BuildContext context, int index) {
    return t.send_confirm_screen.flow_output_title(index: index);
  }
}

/// 레이아웃 제약이 바뀔 때마다(다시 빌드될 때 포함) 그 프레임이 끝난 뒤 [onLayout]을 부른다.
class _RemeasureOnLayout extends StatelessWidget {
  final VoidCallback onLayout;
  final Widget child;

  const _RemeasureOnLayout({required this.onLayout, required this.child});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onLayout());
      return child;
    },
  );
}

class _FlowConnectionPainter extends CustomPainter {
  final List<Offset> inputAnchors;
  final List<Offset> outputAnchors;
  final double flowProgress;
  final Color lineColor;
  final Color primaryFlowColor;
  final Color secondaryFlowColor;
  final Set<int> pendingInputIndexes;

  const _FlowConnectionPainter({
    required this.inputAnchors,
    required this.outputAnchors,
    this.pendingInputIndexes = const {},
    required this.flowProgress,
    required this.lineColor,
    required this.primaryFlowColor,
    required this.secondaryFlowColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (inputAnchors.isEmpty || outputAnchors.isEmpty) {
      return;
    }

    final paint =
        Paint()
          ..color = lineColor
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.butt;
    final trunkPaint =
        Paint()
          ..color = lineColor
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.butt;
    final head = flowProgress.clamp(0.0, 1.0);
    final leadStart = (head - 0.1).clamp(0.0, 1.0);
    final leadEnd = (head + 0.1).clamp(0.0, 1.0);
    final glowPaint =
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Colors.transparent, primaryFlowColor, secondaryFlowColor, Colors.transparent],
            stops: [leadStart, (head - 0.015).clamp(0.0, 1.0), (head + 0.015).clamp(0.0, 1.0), leadEnd],
          ).createShader(Offset.zero & size)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.butt;

    final leftMaxX = inputAnchors.map((point) => point.dx).reduce(max);
    final rightMinX = outputAnchors.map((point) => point.dx).reduce(min);
    final mergeY = inputAnchors.map((point) => point.dy).reduce((a, b) => a + b) / inputAnchors.length;
    final splitY = outputAnchors.map((point) => point.dy).reduce((a, b) => a + b) / outputAnchors.length;
    final hubY = (mergeY + splitY) / 2;

    final availableWidth = max(12.0, rightMinX - leftMaxX);
    final centerX = leftMaxX + availableWidth * 0.5;
    final hub = Offset(centerX, hubY);
    const curve = 0.68;

    Path buildLeftPath(Offset start) {
      final dx = hub.dx - start.dx;
      final dYToHub = hub.dy - start.dy;
      final path = Path()..moveTo(start.dx, start.dy);
      if (dYToHub.abs() < 1.5) {
        path.lineTo(hub.dx, hub.dy);
        return path;
      }
      path.cubicTo(start.dx + dx * curve, start.dy + dYToHub * 0.06, hub.dx - dx * curve, hub.dy, hub.dx, hub.dy);
      return path;
    }

    Path buildRightPath(Offset end) {
      final dx = end.dx - hub.dx;
      final dYFromHub = end.dy - hub.dy;
      final path = Path()..moveTo(hub.dx, hub.dy);
      if (dYFromHub.abs() < 1.5) {
        path.lineTo(end.dx, end.dy);
        return path;
      }
      path.cubicTo(hub.dx + dx * curve, hub.dy, end.dx - dx * curve, end.dy - dYFromHub * 0.06, end.dx, end.dy);
      return path;
    }

    void drawFlowPath(Path path, Paint glowPaint, {double glowTrimStart = 0.0, double glowTrimEnd = 1.0}) {
      canvas.drawPath(path, paint);
      final clampedStart = glowTrimStart.clamp(0.0, 1.0);
      final clampedEnd = glowTrimEnd.clamp(0.0, 1.0);
      if (clampedEnd <= clampedStart) {
        return;
      }
      for (final metric in path.computeMetrics()) {
        final start = metric.length * clampedStart;
        final end = metric.length * clampedEnd;
        if (end - start > 0.5) {
          canvas.drawPath(metric.extractPath(start, end), glowPaint);
        }
      }
    }

    for (final (index, point) in inputAnchors.indexed) {
      final path = buildLeftPath(point);
      if (!pendingInputIndexes.contains(index)) {
        drawFlowPath(path, glowPaint);
        continue;
      }
      for (final metric in path.computeMetrics()) {
        for (double d = 0; d < metric.length; d += 7) {
          canvas.drawPath(metric.extractPath(d, min(d + 4, metric.length)), paint);
        }
      }
    }

    const pinchHalf = 0.8;
    final trunkStart = Offset(centerX - pinchHalf, hubY);
    final trunkEnd = Offset(centerX + pinchHalf, hubY);
    canvas.drawLine(trunkStart, trunkEnd, trunkPaint);
    canvas.drawLine(trunkStart, trunkEnd, glowPaint);

    for (final point in outputAnchors) {
      drawFlowPath(buildRightPath(point), glowPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _FlowConnectionPainter oldDelegate) {
    return oldDelegate.inputAnchors != inputAnchors ||
        oldDelegate.outputAnchors != outputAnchors ||
        oldDelegate.flowProgress != flowProgress ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.primaryFlowColor != primaryFlowColor ||
        oldDelegate.secondaryFlowColor != secondaryFlowColor;
  }
}

class _FlowNodeTile extends StatefulWidget {
  final _FlowNode node;
  final BitcoinUnit currentUnit;
  final bool isLeft;
  final int? walletId;
  final void Function(FlowOutputTapTarget target)? onOutputTap;
  final bool Function(int walletId, String address)? isOutputToMyWallet;
  final TransactionStatus? transactionStatus;

  const _FlowNodeTile({
    super.key,
    required this.node,
    required this.currentUnit,
    required this.isLeft,
    this.walletId,
    this.onOutputTap,
    this.isOutputToMyWallet,
    this.transactionStatus,
  });

  @override
  State<_FlowNodeTile> createState() => _FlowNodeTileState();
}

class _FlowNodeTileState extends State<_FlowNodeTile> {
  bool _isPressed = false;

  static const _shrinkDuration = Duration(milliseconds: 100);

  Color _darkenColor(Color color) {
    final hsl = HSLColor.fromColor(color);
    final darkened = hsl.withLightness((hsl.lightness - 0.12).clamp(0.0, 1.0));
    return darkened.toColor();
  }

  Color _resolveTextColor(_FlowNode node, bool isChange, bool isEllipsis) {
    final colors = context.coconutColors;
    if (isEllipsis) return colors.secondaryText;
    final status = widget.transactionStatus;
    if (status == null) {
      return isChange && node.tapTarget == null ? colors.receivingColor : colors.primaryText;
    }

    final isIncoming = status == TransactionStatus.received || status == TransactionStatus.receiving;
    final isOutgoing =
        status == TransactionStatus.sent ||
        status == TransactionStatus.sending ||
        status == TransactionStatus.self ||
        status == TransactionStatus.selfsending;
    final isSelf = status == TransactionStatus.self || status == TransactionStatus.selfsending;

    if (isIncoming) {
      final address = node.tapTarget?.address ?? node.outputAddress;
      if (address != null &&
          widget.walletId != null &&
          widget.isOutputToMyWallet != null &&
          widget.isOutputToMyWallet!(widget.walletId!, address)) {
        return colors.receivingColor;
      }
      return colors.mutedText;
    } else if (isOutgoing) {
      if (node.type == _FlowNodeType.input) return colors.primaryText;
      if (node.type == _FlowNodeType.fee) return colors.sendingColor;
      if (node.type == _FlowNodeType.output) {
        if (isSelf) return colors.primaryText;
        if (node.tapTarget == null) return colors.sendingColor;
        final isCurrentWallet =
            widget.walletId != null &&
            widget.isOutputToMyWallet != null &&
            widget.isOutputToMyWallet!(widget.walletId!, node.tapTarget!.address);
        return isCurrentWallet ? colors.primaryText : colors.sendingColor;
      }
      if (isChange) return colors.primaryText;
    }
    return colors.primaryText;
  }

  Color _resolveAmountColor(_FlowNode node, bool isChange, bool isEllipsis, Color titleColor) {
    final colors = context.coconutColors;
    if (isEllipsis) return colors.secondaryText;
    final status = widget.transactionStatus;
    if (status == null) return titleColor;

    final isSelf = status == TransactionStatus.self || status == TransactionStatus.selfsending;
    if (isSelf && (node.type == _FlowNodeType.output || node.type == _FlowNodeType.change)) {
      return colors.receivingColor;
    }
    return titleColor;
  }

  static const _shrinkScale = 0.97;

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final isEllipsis = node.type == _FlowNodeType.ellipsis;
    final isChange = node.type == _FlowNodeType.change;
    final isTappable = node.tapTarget != null && widget.onOutputTap != null;
    final baseAmountText =
        node.amountLabel != null
            ? node.amountLabel!
            : node.amount == null
            ? '-'
            : widget.currentUnit == BitcoinUnit.btc
            ? '${BalanceFormatUtil.formatSatoshiToReadableBitcoin(node.amount!)} BTC'
            : widget.currentUnit.displayBitcoinAmount(node.amount, withUnit: true, defaultWhenNull: '-');
    final amountText =
        node.amountFormat != null && node.amount != null ? node.amountFormat!(baseAmountText) : baseAmountText;

    var titleColor =
        node.isPending ? context.coconutColors.secondaryText : _resolveTextColor(node, isChange, isEllipsis);
    var amountColor = _resolveAmountColor(node, isChange, isEllipsis, titleColor);
    if (isTappable && _isPressed) {
      titleColor = _darkenColor(titleColor);
      amountColor = _darkenColor(amountColor);
    }

    final titleStyle = CoconutTypography.body2_14.copyWith(color: titleColor, height: 1.2);
    final amountStyle = CoconutTypography.caption_10_Number.setColor(amountColor);

    Widget innerContent = SizedBox(
      height: 58,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
            child:
                isTappable
                    ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(node.title, style: titleStyle, softWrap: false, overflow: TextOverflow.visible),
                          ),
                        ),
                        const SizedBox(width: 4),
                        SvgPicture.asset(
                          CommonNavigationIconPath.arrowRight,
                          width: 6,
                          height: 10,
                          colorFilter: ColorFilter.mode(titleColor, BlendMode.srcIn),
                        ),
                      ],
                    )
                    : node.isMyInput
                    ? FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Text(node.title, style: titleStyle, softWrap: false),
                          ),
                          CoconutChip(
                            color: context.coconutColors.surfaceInfoChip,
                            borderColor: context.coconutColors.surfaceInfoChip,
                            label: t.send_confirm_screen.flow_my_input_tag,
                            labelSize: 10,
                            labelColor: context.coconutColors.primaryText,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minWidth: 0,
                          ),
                        ],
                      ),
                    )
                    : FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        node.title,
                        style:
                            isEllipsis
                                ? CoconutTypography.body1_16.copyWith(color: context.coconutColors.secondaryText)
                                : titleStyle,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                      ),
                    ),
          ),
          if (!isEllipsis && amountText.isNotEmpty) ...[
            const SizedBox(height: 4),
            MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
              child: Text(amountText, style: amountStyle),
            ),
          ],
        ],
      ),
    );

    Widget content = Align(alignment: widget.isLeft ? Alignment.centerLeft : Alignment.centerLeft, child: innerContent);

    if (isTappable && node.tapTarget != null) {
      final target = node.tapTarget!;
      return GestureDetector(
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_) => setState(() => _isPressed = false),
        onTapCancel: () => setState(() => _isPressed = false),
        onTap: () => widget.onOutputTap!(target),
        behavior: HitTestBehavior.opaque,
        child: AnimatedScale(
          scale: _isPressed ? _shrinkScale : 1.0,
          duration: _shrinkDuration,
          curve: Curves.easeInOut,
          child: content,
        ),
      );
    }
    return content;
  }
}

enum _FlowNodeType { input, output, change, fee, ellipsis }

class _FlowNode {
  final _FlowNodeType type;
  final String title;
  final int? amount;
  final FlowOutputTapTarget? tapTarget;

  final bool? isMyOutput;

  final String? outputAddress;

  final bool isMyInput;

  // 금액 대신 보일 글자
  final String? amountLabel;

  // 금액 앞뒤를 꾸민다 (최대, 최소)
  final String Function(String text)? amountFormat;

  // 아직 정해지지 않은 자리
  final bool isPending;

  const _FlowNode({
    required this.type,
    required this.title,
    required this.amount,
    this.tapTarget,
    this.isMyOutput,
    this.outputAddress,
    this.isMyInput = false,
    this.amountLabel,
    this.amountFormat,
    this.isPending = false,
  });

  _FlowNode withAmount(int amount, String Function(String text) format) => _FlowNode(
    type: type,
    title: title,
    amount: amount,
    tapTarget: tapTarget,
    isMyOutput: isMyOutput,
    outputAddress: outputAddress,
    isMyInput: isMyInput,
    amountFormat: format,
  );
}
