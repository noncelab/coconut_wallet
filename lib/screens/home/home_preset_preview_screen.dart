import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_preset.dart';
import 'package:coconut_wallet/providers/view_model/home/home_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/home/home_items_view.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// 프리셋을 적용했을 때의 홈을 실제 홈 그리드로 보여 준다. [홈에 적용]을 누르면 true로 닫힌다.
class HomePresetPreviewScreen extends StatelessWidget {
  static String routeNameOf(HomePreset preset) => '/home-preset-preview/${preset.id}';

  /// 마지막 위젯이 [홈에 적용] 버튼과 그 뒤 그라데이션에 가리지 않도록 남기는 아래 여백
  static const bottomSpace = 120.0;

  final HomePreset preset;

  const HomePresetPreviewScreen({super.key, required this.preset});

  static Future<bool> open(BuildContext context, HomePreset preset) async {
    final homeViewModel = context.read<HomeViewModel>();
    final widgetsViewModel = context.read<HomeWidgetsViewModel?>();
    final applied = await Navigator.of(context).push<bool>(
      CupertinoPageRoute(
        settings: RouteSettings(name: routeNameOf(preset)),
        builder:
            (_) => MultiProvider(
              providers: [
                ChangeNotifierProvider.value(value: homeViewModel),
                if (widgetsViewModel != null) ChangeNotifierProvider.value(value: widgetsViewModel),
              ],
              child: HomePresetPreviewScreen(preset: preset),
            ),
      ),
    );
    return applied ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final viewModel = context.watch<HomeViewModel>();
    return Scaffold(
      backgroundColor: colors.homeBackground,
      appBar: CoconutAppBar.build(context: context, backgroundColor: colors.homeBackground, title: preset.name()),
      body: Stack(
        children: [
          // 상자 스크롤(SingleChildScrollView)은 내용을 다시 배치할 때 당겨진 위치를 끝으로 붙인다.
          // 위젯은 시세가 올 때마다 다시 그려지므로, 홈처럼 슬리버 스크롤로 당김을 유지한다.
          CustomScrollView(
            key: const Key('home-preset-preview-scroll'),
            // 화면 크기가 바뀌어 스크롤 범위가 줄면 상자 스크롤처럼 끝에 붙인다(앱 기본 physics에는 없다).
            // physics를 지정해 두면 내용이 화면에 다 들어가는 프리셋은 지금처럼 당겨지지 않는다.
            physics: const RangeMaintainingScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.paddingOf(context).bottom + bottomSpace),
                sliver: SliverToBoxAdapter(
                  child: SafeArea(
                    top: false,
                    bottom: false,
                    child: IgnorePointer(
                      child: HomeItemsView(configuration: viewModel.previewOf(preset), registry: viewModel.registry),
                    ),
                  ),
                ),
              ),
            ],
          ),
          FixedBottomButton(
            buttonKey: const Key('home-preset-preview-apply'),
            text: t.home_presets.apply,
            isVisibleAboveKeyboard: false,
            surroundingsColor: colors.homeBackground,
            onButtonClicked: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }
}
