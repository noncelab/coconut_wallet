import 'package:coconut_design_system/coconut_design_system.dart'
    show
        CoconutButton,
        CoconutOptionPicker,
        CoconutPulldown,
        CoconutDatePicker,
        CoconutSegmentedControl,
        CoconutLayout,
        CoconutTypography,
        CoconutToast,
        CoconutToastLevel;
import 'package:coconut_wallet/providers/view_model/home/goal_amount_view_model.dart';
import 'package:coconut_wallet/services/home/saving_plan.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_plan_view_model.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:coconut_wallet/ui/coconut/coconut_dropdown.dart';
import 'package:coconut_wallet/widgets/common/dialogs/dialog.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/providers/wallet_appearance_provider.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart' show HomePressableRow;
import 'package:coconut_wallet/widgets/features/home/widgets/wallet_widget_views.dart' show BalanceByWalletView;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

// 계획 enum·계산은 서비스로 옮겼다. 이 위젯 파일을 거쳐 쓰던 곳이 그대로 컴파일되게 다시 내보낸다.
export 'package:coconut_wallet/services/home/goal_plan_math.dart';

// 공통 시트의 기본 여백(20)과 별도로 시스템 내비게이션 영역을 스크롤 바깥에 둔다.
Future<T?> _showPlanSheet<T>({
  required BuildContext context,
  required String screenName,
  required String title,
  required Widget child,
}) => CommonBottomSheets.showBottomSheet<T>(
  context: context,
  screenName: screenName,
  title: title,
  showCloseButton: true,
  child: SafeArea(top: false, left: false, right: false, child: child),
);

String _formatDate(DateTime date) => '${date.year}.${date.month}.${date.day}';

/// 명시적으로 시작하기 전까지는 화면 안의 임시 선택만 변경한다.
class GoalPlanEditor extends StatefulWidget {
  final HomeGoalShare share;
  final DateTime today;
  final String Function(int) amountText;
  final String? Function(int) fiatText;
  final GoalPlanViewModel defaults;
  final SavingPlan? current;

  const GoalPlanEditor({
    super.key,
    required this.share,
    required this.today,
    required this.amountText,
    required this.fiatText,
    required this.defaults,
    required this.current,
  });

  @override
  State<GoalPlanEditor> createState() => _GoalPlanEditorState();
}

class _GoalPlanEditorState extends State<GoalPlanEditor> {
  int _pickerRevision = 0;
  late final _previousDate = widget.current?.end ?? widget.defaults.customDate;
  late DateTime? _customDate =
      _previousDate?.isAfter(GoalPlanMath.dateOnly(widget.today)) == true ? _previousDate : null;
  late GoalPlanPeriod _period =
      widget.current == null && widget.defaults.period != GoalPlanPeriod.custom
          ? widget.defaults.period
          : (_customDate != null ? GoalPlanPeriod.custom : GoalPlanPeriod.threeMonths);
  late GoalPlanCycle _cycle = widget.current?.cycle ?? widget.defaults.cycle;

  Future<void> _selectPeriod(GoalPlanPeriod period) async {
    if (period == GoalPlanPeriod.custom) {
      // 이미 직접 고른 상태여도 다시 눌러 날짜를 바꿀 수 있다.
      final picked = await _GoalDateSheet.open(
        context,
        today: widget.today,
        initial: _customDate ?? GoalPlanMath.deadline(widget.today, _period),
      );
      if (!mounted) return;
      if (picked == null) {
        // 취소하면 내부 선택 상태도 원래 기간으로 복원한다.
        setState(() => _pickerRevision++);
        return;
      }
      setState(() {
        _period = period;
        _customDate = picked;
      });
      return;
    }
    setState(() => _period = period);
  }

  void _selectCycle(GoalPlanCycle cycle) => setState(() => _cycle = cycle);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final copy = t.hodl_insights;
    final remaining = widget.share.target! - widget.share.balance;
    final end = GoalPlanMath.deadline(widget.today, _period, customDate: _customDate);
    final plan = SavingPlan(
      start: widget.today,
      end: end,
      initial: widget.share.balance,
      target: widget.share.target!,
      cycle: _cycle,
    );
    final count = plan.remainingCount(widget.today);
    final per = plan.per(widget.today, widget.share.balance);
    final fiat = widget.fiatText(per);
    final questionStyle = CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.share.name, style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText)),
                  const SizedBox(height: 8),
                  for (final item in [
                    (copy.goal_amount, widget.share.target!),
                    (copy.goal_plan_actual, widget.share.balance),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        children: [
                          Text(item.$1, style: questionStyle),
                          Text(widget.amountText(item.$2), style: questionStyle),
                        ],
                      ),
                    ),
                  Text(
                    copy.goal_plan_more(amount: widget.amountText(remaining)),
                    style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText),
                  ),
                  const SizedBox(height: 20),
                  Text(copy.goal_plan_period_question, style: questionStyle),
                  CoconutLayout.spacing_200h,
                  _Segments<GoalPlanPeriod>(
                    key: ValueKey(_pickerRevision),
                    keyPrefix: 'goal-plan-period',
                    values: GoalPlanPeriod.values,
                    selected: _period,
                    label: (value) => value.label,
                    onSelected: _selectPeriod,
                  ),
                  if (_period == GoalPlanPeriod.custom && _customDate != null) ...[
                    CoconutLayout.spacing_200h,
                    CoconutOptionPicker(
                      key: const Key('goal-plan-custom-date'),
                      label: copy.goal_plan_custom_date,
                      text: _formatDate(_customDate!),
                      textColor: colors.primaryText,
                      labelColor: colors.secondaryTextStrong,
                      onTap: () => _selectPeriod(GoalPlanPeriod.custom),
                    ),
                  ],
                  CoconutLayout.spacing_400h,
                  Text(copy.goal_plan_cycle_question, style: questionStyle),
                  CoconutLayout.spacing_200h,
                  _Segments<GoalPlanCycle>(
                    keyPrefix: 'goal-plan-cycle',
                    values: GoalPlanCycle.values,
                    selected: _cycle,
                    label: (value) => value.label,
                    onSelected: _selectCycle,
                  ),
                  CoconutLayout.spacing_400h,
                  Container(
                    key: const Key('goal-plan-result'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: colors.homeBackground, borderRadius: BorderRadius.circular(12)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          copy.goal_plan_until(date: _formatDate(end), cycle: _cycle.label),
                          key: const Key('goal-plan-until'),
                          style: questionStyle,
                        ),
                        CoconutLayout.spacing_100h,
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            widget.amountText(per),
                            key: const Key('goal-plan-per'),
                            style: CoconutTypography.heading3_21_NumberBold.copyWith(color: colors.primaryText),
                          ),
                        ),
                        CoconutLayout.spacing_100h,
                        Text(
                          [if (fiat != null) '≈ $fiat', copy.goal_plan_count(count: count)].join(' · '),
                          key: const Key('goal-plan-count'),
                          style: CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong),
                        ),
                      ],
                    ),
                  ),
                  CoconutLayout.spacing_200h,
                  Text(copy.goal_plan_note, style: CoconutTypography.caption_10.copyWith(color: colors.tertiaryText)),
                  if (widget.current != null) ...[
                    const SizedBox(height: 8),
                    Text(copy.goal_plan_restart_note, style: questionStyle),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          CoconutButton(
            key: const Key('goal-plan-start'),
            text: widget.current == null ? copy.goal_plan_start : copy.goal_plan_restart,
            height: 48,
            isExpand: true,
            backgroundColor: colors.primaryText,
            foregroundColor: colors.background,
            onPressed: () => Navigator.of(context).pop((plan: plan, period: _period)),
          ),
        ],
      ),
    );
  }
}

class _Segments<T extends Enum> extends StatelessWidget {
  final String keyPrefix;
  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;

  const _Segments({
    super.key,
    required this.keyPrefix,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return CoconutSegmentedControl(
      segmentKeys: [for (final value in values) ValueKey('$keyPrefix-${value.name}')],
      isSelected: [for (final value in values) value == selected],
      onPressed: (index) => onSelected(values[index]),
      selectedColor: colors.primaryText,
      selectedTextColor: colors.background,
      unselectedTextColor: colors.secondaryTextStrong,
      segmentedControlContainerColor: colors.homeBackground,
      selectedTextStyle: CoconutTypography.body3_12_Bold,
      unselectedTextStyle: CoconutTypography.body3_12,
      labelPadding: const EdgeInsets.symmetric(vertical: 8),
      children: [for (final value in values) FittedBox(fit: BoxFit.scaleDown, child: Text(label(value), maxLines: 1))],
    );
  }
}

/// 모으기 계획의 '직접' 기간: 채울 날을 고른다. 내일부터 [GoalPlanMath.maxCustomYears]년 뒤까지.
class _GoalDateSheet extends StatefulWidget {
  final DateTime today;
  final DateTime initial;

  const _GoalDateSheet({required this.today, required this.initial});

  static Future<DateTime?> open(BuildContext context, {required DateTime today, required DateTime initial}) =>
      _showPlanSheet<DateTime>(
        context: context,
        screenName: '/goal-plan-date',
        title: t.hodl_insights.goal_plan_custom_title,
        child: _GoalDateSheet(today: today, initial: initial),
      );

  @override
  State<_GoalDateSheet> createState() => _GoalDateSheetState();
}

class _GoalDateSheetState extends State<_GoalDateSheet> {
  late final DateTime _first = DateTime(widget.today.year, widget.today.month, widget.today.day + 1);
  late final DateTime _last = DateTime(_first.year + GoalPlanMath.maxCustomYears, _first.month, _first.day);
  late DateTime _value = _clamp(GoalPlanMath.dateOnly(widget.initial));

  DateTime _clamp(DateTime date) => date.isBefore(_first) ? _first : (date.isAfter(_last) ? _last : date);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Localizations.override(
            context: context,
            locale: LocaleSettings.currentLocale.flutterLocale,
            delegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate],
            child: CoconutDatePicker(
              key: const Key('goal-plan-date-picker'),
              locale: LocaleSettings.currentLocale.flutterLocale,
              initialDate: _value,
              firstDate: _first,
              lastDate: _last,
              onDateChanged: (date) => _value = _clamp(GoalPlanMath.dateOnly(date)),
            ),
          ),
          CoconutLayout.spacing_400h,
          CoconutButton(
            key: const Key('goal-plan-date-done'),
            text: t.complete,
            height: 48,
            isExpand: true,
            backgroundColor: colors.primaryText,
            foregroundColor: colors.background,
            onPressed: () => Navigator.of(context).pop(_value),
          ),
        ],
      ),
    );
  }
}

enum _PlanAction { edit, delete }

class GoalPlanCard extends StatelessWidget {
  final GoalAmountViewModel model;
  final String? Function(int) fiatText;
  const GoalPlanCard({super.key, required this.model, required this.fiatText});

  Future<void> _setup(BuildContext context, List<HomeGoalShare> pending) async {
    final selected =
        pending.length == 1
            ? pending.single
            : await _showPlanSheet<HomeGoalShare>(
              context: context,
              screenName: '/saving-plan-wallet',
              title: t.hodl_insights.settings_heading,
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: pending.length,
                itemBuilder: (ctx, index) {
                  final share = pending[index];
                  final colors = ctx.coconutColors;
                  return Semantics(
                    button: true,
                    child: HomePressableRow(
                      key: ValueKey('goal-plan-wallet-${share.walletId}'),
                      onTap: () => Navigator.of(ctx).pop(share),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                        child: Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: BalanceByWalletView.colorOf(
                                  ctx,
                                  share.asBalanceShare,
                                  appearances: ctx.watchWalletAppearance(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    share.name,
                                    style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    t.hodl_insights.goal_plan_more(amount: model.text(share.target! - share.balance)),
                                    style: CoconutTypography.body2_14.copyWith(color: colors.secondaryTextStrong),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(Icons.keyboard_arrow_right_rounded, color: colors.iconSecondary),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
    if (selected != null && context.mounted) await _edit(context, selected, null);
  }

  Widget _manage(BuildContext context, HomeGoalShare share, SavingPlan plan) {
    final colors = context.coconutColors;
    final actions = [if (share.balance < plan.target) _PlanAction.edit, _PlanAction.delete];
    return MenuAnchor(
      alignmentOffset: const Offset(-CoconutDropdown.menuWidth, 0),
      style: const MenuStyle(
        alignment: Alignment.bottomRight,
        padding: WidgetStatePropertyAll(EdgeInsets.zero),
        elevation: WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(Colors.transparent),
      ),
      clipBehavior: Clip.none,
      builder:
          (ctx, menu, _) => CoconutPulldown(
            key: ValueKey('goal-plan-actions-${share.walletId}'),
            title: t.hodl_insights.goal_plan_manage,
            fontSize: 14,
            iconSize: 16,
            padding: const EdgeInsets.symmetric(vertical: 12),
            textColor: colors.secondaryTextStrong,
            iconColor: colors.secondaryTextStrong,
            isOpen: menu.isOpen,
            onChanged: (open) => open ? menu.open() : menu.close(),
          ),
      menuChildren: [
        Builder(
          builder:
              (ctx) => CoconutDropdown(
                backgroundColor: colors.surfaceMuted,
                buttons: [
                  for (final action in actions) action == _PlanAction.edit ? t.edit : t.hodl_insights.goal_plan_stop,
                ],
                onTapButton: (int index) {
                  MenuController.maybeOf(ctx)!.close();
                  if (actions[index] == _PlanAction.edit) {
                    _edit(context, share, plan);
                  } else {
                    _stop(context, share.walletId);
                  }
                },
              ),
        ),
      ],
    );
  }

  Future<void> _edit(BuildContext context, HomeGoalShare share, SavingPlan? current) async {
    final result = await _showPlanSheet<({SavingPlan plan, GoalPlanPeriod period})>(
      context: context,
      screenName: '/saving-plan',
      title: t.hodl_insights.goal_plan_title,
      child: GoalPlanEditor(
        share: share,
        today: model.today,
        amountText: model.text,
        fiatText: fiatText,
        defaults: model.plan,
        current: current,
      ),
    );
    if (result == null || !context.mounted) return;
    try {
      await model.savePlan(share.walletId, result.plan);
      if (!context.mounted) return;
      if (result.period == GoalPlanPeriod.custom) {
        model.plan.selectCustomDate(result.plan.end);
      } else {
        model.plan.selectPeriod(result.period);
      }
      model.plan.selectCycle(result.plan.cycle);
    } catch (_) {
      if (context.mounted) _error(context);
    }
  }

  void _error(BuildContext context) =>
      CoconutToast.showToast(context: context, text: t.errors.storage_write_error, level: CoconutToastLevel.warning);

  Future<void> _stop(BuildContext context, int id) async {
    final copy = t.hodl_insights;
    var confirmed = false;
    await showConfirmDialog(
      context,
      Localizations.localeOf(context).languageCode,
      copy.goal_plan_stop,
      copy.goal_plan_stop_note,
      leftButtonText: t.cancel,
      rightButtonText: t.delete,
      onTapRight: () {
        confirmed = true;
        Navigator.of(context).pop();
      },
    );
    if (!context.mounted || !confirmed) return;
    try {
      await model.savePlan(id, null);
    } catch (_) {
      if (context.mounted) _error(context);
    }
  }

  Widget _walletPlan(BuildContext context, HomeGoalShare share, SavingPlan? plan, {required bool multiple}) {
    final c = context.coconutColors;
    final copy = t.hodl_insights;
    final today = model.today;
    final remaining = share.target! - share.balance;
    final label = CoconutTypography.body2_14.copyWith(color: c.secondaryTextStrong);
    final value = CoconutTypography.body2_14_Bold.copyWith(color: c.primaryText);
    final title = CoconutTypography.body1_16_Bold.copyWith(color: c.primaryText);
    final active = plan != null && remaining > 0 && plan.daysLeft(today) >= 0;
    final per = active ? plan.per(today, share.balance) : null;
    final fiat = per == null ? null : fiatText(per);

    Widget detail(String name, String text, {Key? key}) => Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 12,
      runSpacing: 4,
      children: [Text(name, style: label), Text(text, key: key, style: value)],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(multiple ? share.name : copy.goal_plan_title, style: title)),
            if (plan != null) _manage(context, share, plan),
          ],
        ),
        if (plan != null && per != null) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(plan.cycle.label, style: title),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  model.text(per),
                  key: ValueKey('goal-plan-per-${share.walletId}'),
                  style: CoconutTypography.heading3_21_NumberBold.copyWith(color: c.primaryText),
                ),
              ),
            ],
          ),
          if (fiat != null) ...[const SizedBox(height: 4), Text('≈ $fiat', style: label)],
          const SizedBox(height: 16),
          detail(copy.goal_plan_needed, model.text(remaining)),
          const SizedBox(height: 8),
          detail(copy.goal_plan_times_left, copy.goal_plan_count(count: plan.remainingCount(today))),
        ] else ...[
          const SizedBox(height: 12),
          Text(
            remaining <= 0 ? copy.goal_plan_reached : copy.goal_plan_more(amount: model.text(remaining)),
            style: title,
          ),
        ],
        if (plan != null) ...[
          const SizedBox(height: 8),
          detail(
            copy.goal_plan_custom_date,
            remaining <= 0
                ? _formatDate(plan.end)
                : '${_formatDate(plan.end)} · ${_deadlineLabel(plan.daysLeft(today))}',
            key: ValueKey('goal-plan-until-${share.walletId}'),
          ),
        ],
      ],
    );
  }

  String _deadlineLabel(int days) =>
      days < 0
          ? t.hodl_insights.goal_plan_expired
          : days == 0
          ? 'D-Day'
          : 'D-$days';

  @override
  Widget build(BuildContext context) {
    final c = context.coconutColors;
    final copy = t.hodl_insights;
    final plans = model.plans;
    final shares = model.included;
    final multiple = shares.length > 1;
    final pending = shares.where((s) => !plans.containsKey(s.walletId) && s.balance < s.target!).toList();
    final total = shares.fold<int>(0, (sum, s) => sum + (s.target! - s.balance).clamp(0, s.target!));
    return Column(
      key: const Key('goal-plan-card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (multiple || pending.isNotEmpty) ...[
          Text(copy.goal_plan_title, style: CoconutTypography.body1_16_Bold.copyWith(color: c.primaryText)),
          if (total > 0) ...[
            const SizedBox(height: 8),
            Text(
              copy.goal_plan_more(amount: model.text(total)),
              style: CoconutTypography.heading3_21_Bold.copyWith(color: c.primaryText),
            ),
          ],
        ],
        if (pending.isNotEmpty) ...[
          if (multiple) ...[
            const SizedBox(height: 8),
            Text(
              pending.length == 1
                  ? copy.goal_plan_pending_one(wallet: pending.single.name)
                  : copy.goal_plan_pending(count: pending.length),
              style: CoconutTypography.body3_12.copyWith(color: c.secondaryTextStrong),
            ),
          ],
          const SizedBox(height: 16),
          CoconutButton(
            key: const Key('goal-plan-setup'),
            text: copy.goal_plan_setup,
            height: 48,
            isExpand: true,
            backgroundColor: c.primaryText,
            foregroundColor: c.background,
            onPressed: () => _setup(context, pending),
          ),
        ],
        for (final share in shares)
          if (plans.containsKey(share.walletId) || share.balance >= share.target!) ...[
            if (multiple) Divider(height: 32, color: c.border),
            _walletPlan(context, share, plans[share.walletId], multiple: multiple),
          ],
      ],
    );
  }
}
