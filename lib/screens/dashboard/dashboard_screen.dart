import '../bills/bill_api_contract.dart';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_colors.dart';


import '../../core/widgets/glass_card.dart';
import '../../core/widgets/liquid_background.dart';
import 'dashboard_controller.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends State<DashboardScreen> {
  final dashboard = DashboardController();
  // The chart stays in place; only the payment list scrolls.
  final _patchScrollController = ScrollController(keepScrollOffset: false);

  String? selectedPayment;
  DateTimeRange? _dateRange=DateTimeRange(start:BillApiContract.today(),end:BillApiContract.today());
  Future<void> refresh() => dashboard.refresh();

  static const Color cashColor = AppColors.success;
  static const Color onlineColor = AppColors.accentBlueLight;
  static const Color creditCardColor = AppColors.accentPurple;
  static const Color unsettledColor = AppColors.warningLight;

  @override
  void dispose() {
    _patchScrollController.dispose();
    dashboard.dispose();
    super.dispose();
  }

  Color _paymentColor(String type) {
    switch (type.toUpperCase()) {
      case 'CASH':
        return cashColor;
      case 'ONLINE':
      case 'UPI':
        return onlineColor;
      case 'CREDIT CARD':
      case 'CARD PAYMENT':
        return creditCardColor;
      case 'UNSETTLED':
      case 'CREDIT':
        return unsettledColor;
      case 'ONLINE/CASH':
        return AppColors.primary;
      case 'CHEQUE': return const Color(0xFFD4A047);
      case 'NEFT': return const Color(0xFF8C77B6);
      case 'RTGS': return const Color(0xFFBA6666);
      default:
        return Colors.grey;
    }
  }

  String _dateLabel(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/'
          '${value.month.toString().padLeft(2, '0')}/${value.year}';

  String get _dateRangeLabel {
    final range = _dateRange;
    if (range == null) return _dateLabel(BillApiContract.today());
    return '${_dateLabel(range.start)} – ${_dateLabel(range.end)}';
  }

  Future<void> _pickDateRange() async {
    if (dashboard.isSessionLocked) return;
    final selected = await showDialog<DateTimeRange>(
      context: context,
      builder: (_) => _DateRangeDialog(initialRange: _dateRange),
    );
    if (selected == null || !mounted || dashboard.isSessionLocked) return;
    setState(() { _dateRange = selected; selectedPayment = null; });
    dashboard.setRange(selected.start, selected.end);
  }

  Widget _dateRangeButton() {
    return Tooltip(
      message: _dateRangeLabel,
      child: OutlinedButton.icon(
        onPressed: dashboard.isSessionLocked ? null : _pickDateRange,
        icon: const Icon(Icons.date_range_rounded, size: 19),
        label: const Text('Date Range'),
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.45)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }

  void _selectPayment(String? payment) {
    setState(() {
      selectedPayment =
      selectedPayment == payment ? null : payment;
    });
  }

  void _selectCategory(String key) => _selectPayment(key);

  void _selectPaymentAt(Offset position, List<double> values, List<String> keys) {
    final dx = position.dx - 110;
    final dy = position.dy - 110;
    final radius = math.sqrt(dx * dx + dy * dy);
    if (radius < 58 || radius > 112) return;

    final total = values.fold<double>(0, (sum, value) => sum + value);
    if (total <= 0) return;

    var angle = (math.atan2(dy, dx) + math.pi / 2) % (2 * math.pi);
    if (angle < 0) angle += 2 * math.pi;

    var endAngle = 0.0;
    for (var i = 0; i < keys.length; i++) {
      final sweep = values[i] / total * 2 * math.pi;
      endAngle += sweep;
      if (values[i] > 0 && angle < endAngle) {
        _selectCategory(keys[i]);
        return;
      }
    }
  }

  Widget metric(
      String title,
      String value,
      IconData icon,
      Color color,
      ) {
    return DashboardGlassCard(
      radius: 20,
      padding: const EdgeInsets.all(15),
      child: Row(
        children: [
          Container(
            height: 44,
            width: 44,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.17),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: color.withValues(alpha: 0.25),
              ),
            ),
            child: Icon(icon, color: color, size: 23),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }


  Widget _glassHeader(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: 18,
          sigmaY: 18,
        ),
        child: Container(
          padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.22),
            ),
          ),
          child: Row(
            children: [
              Container(
                height: 48,
                width: 48,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [
                      AppColors.primaryLight,
                      AppColors.primary,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryLight
                          .withValues(alpha: 0.30),
                      blurRadius: 14,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.receipt_long_rounded,
                  color: Colors.white,
                  size: 25,
                ),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Business overview',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Your business performance at a glance',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (_dateRange != null) ...[
                IconButton(
                  tooltip: 'Clear date range',
                  onPressed: dashboard.isSessionLocked ? null : () { setState(() { _dateRange = DateTimeRange(start:BillApiContract.today(),end:BillApiContract.today()); selectedPayment = null; }); dashboard.setRange(null, null); },
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
                const SizedBox(width: 4),
              ],
              IconButton(tooltip: 'Refresh dashboard', onPressed: dashboard.loading || dashboard.isSessionLocked ? null : dashboard.refresh, icon: const Icon(Icons.refresh, color: Colors.white)),
              _dateRangeButton(),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,

      body: Stack(
        children: [

          const LiquidBackground(),


          SafeArea(
            top: false,
            child: ListenableBuilder(
              listenable: dashboard,
              builder: (context, child) {
                final summary = dashboard.summary;
                final raw = summary.payments;
                final keys = raw.keys.toList()
                  ..sort((a, b) => raw[b]!.compareTo(raw[a]!));
                final paymentValues = keys.map((key) => raw[key]!).toList();
                final paymentColors = <String, Color>{
                  for (var i = 0; i < keys.length; i++)
                    keys[i]: _paymentColor(keys[i]),
                };
                final totalSales = paymentValues.fold<double>(0, (sum, value) => sum + value);

                final theme = Theme.of(context);
                final isDark = theme.brightness == Brightness.dark;
                final primaryText = theme.colorScheme.onSurface;
                final secondaryText = theme.colorScheme.onSurfaceVariant;
                return LayoutBuilder(
                  builder: (context, viewport) {
                    final narrow = viewport.maxWidth < 770;
                    // A finite height is essential: the list must not determine
                    // the chart/card height. Only exceptionally small windows
                    // need an outer scroll fallback.
                    final textScale = MediaQuery.textScalerOf(context).scale(1);
                    final minimumHeight = (narrow ? 650.0 : 500.0) +
                        math.max(0.0, textScale - 1.0) * 180.0;
                    final frameHeight = math.max(viewport.maxHeight, minimumHeight);
                    final frame = SizedBox(
                      width: viewport.maxWidth,
                      height: frameHeight,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SizedBox(height: 30),
                            // Preserve the original header; scale only on tiny widths.
                            LayoutBuilder(builder: (context, bounds) {
                              if (bounds.maxWidth >= 500) return _glassHeader(context);
                              return FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: SizedBox(width: 500, child: _glassHeader(context)),
                              );
                            }),
                            const SizedBox(height: 10),
                            if (dashboard.loading) const LinearProgressIndicator(),
                            const SizedBox(height: 12),

                            // PAYMENT CHART: bounded to the remaining screen space.
                            Expanded(child: GlassCard(
                              radius: 26,
                              padding: const EdgeInsets.all(18),
                              child: Column(
                                crossAxisAlignment:
                                CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Payment-wise Sales',
                                    style: TextStyle(
                                      color: primaryText,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),

                                  const SizedBox(height: 4),

                                  Text(
                                    '${dashboard.source} • $_dateRangeLabel',
                                    style: TextStyle(
                                      color: secondaryText,
                                      fontSize: 11,
                                    ),
                                  ),

                                  const SizedBox(height: 10),
                                  Text('${summary.count} bills • All payment modes',
                                      style: TextStyle(color: secondaryText, fontSize: 12)),
                                  const SizedBox(height: 12),

                                  Expanded(child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      // Scaling the original 220 x 220 canvas keeps its
                                      // existing painter and tap coordinates correct.
                                      final chart = Center(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: SizedBox(
                                            height: 220,
                                            width: 220,
                                            child: GestureDetector(
                                              onTapDown: (details) => _selectPaymentAt(
                                                details.localPosition,
                                                paymentValues, keys,
                                              ),
                                              child: Stack(
                                                alignment: Alignment.center,
                                                children: [
                                                  CustomPaint(
                                                    size: const Size(220, 220),
                                                    painter: PaymentDonutPainter(
                                                      amounts: {
                                                        for (var i = 0; i < keys.length; i++)
                                                          keys[i]: paymentValues[i],
                                                      },
                                                      colors: paymentColors,
                                                      selected: keys.contains(selectedPayment)
                                                          ? selectedPayment : null,
                                                      isDark: isDark,
                                                    ),
                                                  ),
                                                  Column(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        'TOTAL BILLED',
                                                        style: TextStyle(
                                                          color: secondaryText,
                                                          fontSize: 10,
                                                          fontWeight: FontWeight.w800,
                                                          letterSpacing: 1.1,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 7),
                                                      SizedBox(
                                                        width: 138,
                                                        child: FittedBox(
                                                          fit: BoxFit.scaleDown,
                                                          child: Text(
                                                            '₹${totalSales.toStringAsFixed(2)}',
                                                            style: TextStyle(
                                                              color: secondaryText,
                                                              fontSize: 24,
                                                              fontWeight: FontWeight.w900,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 5),
                                                      Text(
                                                        '${summary.count} bills',
                                                        style: TextStyle(
                                                          color: secondaryText,
                                                          fontWeight: FontWeight.bold,
                                                          fontSize: 10,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      );

                                      final paymentPatches = keys.isEmpty
                                          ? const Center(child: Text('No sales for this selection'))
                                          : Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.fromLTRB(2, 0, 12, 8),
                                            child: Text(
                                              '${keys.length} payment modes',
                                              style: TextStyle(
                                                color: secondaryText,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Scrollbar(
                                              controller: _patchScrollController,
                                              thumbVisibility: true,
                                              trackVisibility: true,
                                              interactive: true,
                                              thickness: 7,
                                              radius: const Radius.circular(10),
                                              child: ScrollConfiguration(
                                                behavior: ScrollConfiguration.of(context)
                                                    .copyWith(scrollbars: false),
                                                child: ListView.separated(
                                                  key: ValueKey(
                                                    'payments-$_dateRangeLabel',
                                                  ),
                                                  controller: _patchScrollController,
                                                  primary: false,
                                                  padding: const EdgeInsets.fromLTRB(0, 0, 12, 4),
                                                  physics: const ClampingScrollPhysics(),
                                                  itemCount: keys.length,
                                                  separatorBuilder: (_, __) =>
                                                  const SizedBox(height: 7),
                                                  itemBuilder: (context, i) => _paymentPatch(
                                                    theme: theme,
                                                    title: '${keys[i]} • ${summary.paymentCounts[keys[i]] ?? 0} bills',
                                                    percentage: totalSales <= 0
                                                        ? 0
                                                        : paymentValues[i] / totalSales * 100,
                                                    amount: paymentValues[i],
                                                    color: paymentColors[keys[i]]!,
                                                    isSelected: selectedPayment == keys[i],
                                                    onTap: () => _selectCategory(keys[i]),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      );

                                      if (constraints.maxWidth >= 700) {
                                        return Row(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          children: [
                                            Expanded(flex: 4, child: chart),
                                            const SizedBox(width: 18),
                                            VerticalDivider(
                                              width: 1,
                                              thickness: 1,
                                              color: theme.dividerColor.withValues(alpha: .35),
                                            ),
                                            const SizedBox(width: 18),
                                            Expanded(flex: 6, child: paymentPatches),
                                          ],
                                        );
                                      }

                                      // Narrow windows keep both chart and scrollable
                                      // list in the same bounded card, stacked vertically.
                                      return Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(flex: 4, child: chart),
                                          const SizedBox(height: 8),
                                          Expanded(flex: 5, child: paymentPatches),
                                        ],
                                      );
                                    },
                                  )),
                                ],
                              ),
                            )),
                          ],
                        ),
                      ),
                    );
                    if (viewport.maxHeight < minimumHeight) {
                      return SingleChildScrollView(
                        primary: false,
                        child: frame,
                      );
                    }
                    return frame;
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentPatch({
    required ThemeData theme,
    required String title,
    required double amount,
    required double percentage,
    required Color color,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    final textColor = theme.colorScheme.onSurface;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          decoration: BoxDecoration(
            color: isSelected
                ? color.withValues(alpha: 0.22)
                : theme.colorScheme.surface.withValues(
              alpha: isDark ? 0.38 : 0.58,
            ),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: isSelected
                  ? color
                  : theme.dividerColor.withValues(alpha: 0.28),
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                height: 11,
                width: 11,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.5),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                flex: 3,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Tooltip(
                    message: title,
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textColor, fontWeight: FontWeight.w800, fontSize: 13)),
                  ),
                  Text('${percentage.toStringAsFixed(1)}%', style: TextStyle(color: textColor, fontSize: 11)),
                ]),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 1,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    '₹${amount.toStringAsFixed(2)}',
                    style: TextStyle(
                      color: textColor,
                      fontWeight: FontWeight.w900,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                isSelected
                    ? Icons.check_circle_rounded
                    : Icons.arrow_forward_ios_rounded,
                color: color,
                size: 15,
              ),
            ],
          ),
        ),
      ),
    );
  }


}

// ======================================================
// DONUT CHART PAINTER
// ======================================================

class PaymentDonutPainter extends CustomPainter {
  const PaymentDonutPainter({
    required this.amounts,
    required this.colors,
    required this.selected,
    required this.isDark,
  });

  final Map<String, double> amounts;
  final Map<String, Color> colors;
  final String? selected;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 8;
    final total = amounts.values.fold<double>(0, (sum, value) => sum + value);

    final backgroundPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black)
          .withValues(alpha: isDark ? 0.10 : 0.07)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 29;
    canvas.drawCircle(center, radius - 15, backgroundPaint);
    if (total <= 0) return;

    var startAngle = -math.pi / 2;
    for (final entry in amounts.entries) {
      if (entry.value <= 0) continue;
      final sweep = entry.value / total * 2 * math.pi;
      final active = selected == null || selected == entry.key;
      final paint = Paint()
        ..color = colors[entry.key]!.withValues(alpha: active ? 1 : 0.24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected == entry.key ? 36 : 30
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius - 15),
        startAngle + 0.025,
        math.max(0, sweep - 0.05),
        false,
        paint,
      );

      final percentage = entry.value / total * 100;
      if (percentage >= 5) {
        final middleAngle = startAngle + sweep / 2;
        final labelPosition = Offset(
          center.dx + math.cos(middleAngle) * (radius - 15),
          center.dy + math.sin(middleAngle) * (radius - 15),
        );
        final textPainter = TextPainter(
          text: TextSpan(
            text: '${percentage.toStringAsFixed(0)}%',
            style: TextStyle(
              color: Colors.white.withValues(alpha: active ? 1 : 0.72),
              fontSize: active ? 10 : 9,
              fontWeight: FontWeight.w900,
              shadows: const [Shadow(color: Colors.black54, blurRadius: 3)],
            ),
          ),
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.center,
        )..layout();
        textPainter.paint(
          canvas,
          labelPosition - Offset(textPainter.width / 2, textPainter.height / 2),
        );
      }
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant PaymentDonutPainter oldDelegate) =>
      oldDelegate.amounts.length != amounts.length ||
          oldDelegate.amounts.entries.any((entry) => oldDelegate.amounts[entry.key] != entry.value) ||
          oldDelegate.colors.entries.any((entry) => oldDelegate.colors[entry.key] != entry.value) ||
          oldDelegate.selected != selected ||
          oldDelegate.isDark != isDark;
}

class DashboardGlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final double radius;

  const DashboardGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 22,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: 22,
          sigmaY: 22,
        ),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: AppColors.surfaceBlue
                .withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: AppColors.accentSky
                  .withValues(alpha: 0.20),
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.surfaceDeepest
                    .withValues(alpha: 0.22),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class _DateRangeDialog extends StatefulWidget {
  const _DateRangeDialog({this.initialRange});
  final DateTimeRange? initialRange;

  @override
  State<_DateRangeDialog> createState() => _DateRangeDialogState();
}

class _DateRangeDialogState extends State<_DateRangeDialog> {
  final _formKey = GlobalKey<FormState>();
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _fromFocus = FocusNode();
  final _toFocus = FocusNode();

  String _format(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/'
          '${date.month.toString().padLeft(2, '0')}/'
          '${date.year.toString().padLeft(4, '0')}';

  @override
  void initState() {
    super.initState();
    final range = widget.initialRange;
    if (range != null) {
      _from.text = _format(range.start);
      _to.text = _format(range.end);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _fromFocus.requestFocus();
      _from.selection = TextSelection(baseOffset: 0, extentOffset: _from.text.length);
    });
  }

  DateTime? _parse(String text) {
    if (!RegExp(r'^\d{2}/\d{2}/\d{4}$').hasMatch(text)) return null;
    final parts = text.split('/').map(int.parse).toList();
    final date = DateTime(parts[2], parts[1], parts[0]);
    if (date.year != parts[2] || date.month != parts[1] || date.day != parts[0]) return null;
    if (date.isBefore(DateTime(2000)) || date.isAfter(DateTime(2100))) return null;
    return date;
  }

  void _apply() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(DateTimeRange(start: _parse(_from.text)!, end: _parse(_to.text)!));
  }

  Future<void> _calendar({required bool isFrom}) async {
    final controller = isFrom ? _from : _to;
    final date = await showDatePicker(
      context: context,
      initialDate: _parse(controller.text) ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: isFrom ? 'Select From Date' : 'Select To Date',
    );
    if (!mounted || date == null) return;
    setState(() => controller.text = _format(date));
  }

  Widget _field({required bool isFrom}) {
    return TextFormField(
      controller: isFrom ? _from : _to,
      focusNode: isFrom ? _fromFocus : _toFocus,
      keyboardType: TextInputType.number,
      style: const TextStyle(fontSize: 14),
      textInputAction: isFrom ? TextInputAction.next : TextInputAction.done,
      inputFormatters: [_DateInputFormatter()],
      decoration: InputDecoration(
        labelText: isFrom ? 'From Date' : 'To Date',
        hintText: 'DD/MM/YYYY',
        suffixIcon: IconButton(
          tooltip: 'Choose date from calendar',
          onPressed: () => _calendar(isFrom: isFrom),
          icon: const Icon(Icons.calendar_month_outlined, size: 20),
        ),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        errorMaxLines: 2,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
      validator: (value) {
        final date = _parse(value ?? '');
        if (date == null) return 'Invalid date';
        final start = _parse(_from.text);
        if (!isFrom && start != null && date.isBefore(start)) {
          return 'Before From Date';
        }
        return null;
      },
      onFieldSubmitted: (_) {
        if (isFrom) {
          _toFocus.requestFocus();
          _to.selection = TextSelection(baseOffset: 0, extentOffset: _to.text.length);
        } else {
          _apply();
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 480,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(Icons.date_range_rounded, color: scheme.primary, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Date Range', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                    IconButton(
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  LayoutBuilder(builder: (context, bounds) {
                    if (bounds.maxWidth < 380) {
                      return Column(children: [
                        _field(isFrom: true), const SizedBox(height: 12),
                        _field(isFrom: false),
                      ]);
                    }
                    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: _field(isFrom: true)),
                      const SizedBox(width: 12),
                      Expanded(child: _field(isFrom: false)),
                    ]);
                  }),
                  const SizedBox(height: 12),
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
                    const SizedBox(width: 8),
                    FilledButton(onPressed: _apply, child: const Text('OK')),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _fromFocus.dispose();
    _toFocus.dispose();
    super.dispose();
  }
}

class _DateInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (!newValue.composing.isCollapsed) return newValue;
    final raw = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (raw.length > 8) return oldValue;
    final offset = newValue.selection.extentOffset.clamp(0, newValue.text.length).toInt();
    var digitsBefore = newValue.text.substring(0, offset).replaceAll(RegExp(r'[^0-9]'), '').length;
    var digits = raw;
    // Backspace over a separator removes the preceding digit.
    if (newValue.text.length < oldValue.text.length && raw == oldValue.text.replaceAll(RegExp(r'[^0-9]'), '') && digitsBefore > 0) {
      digits = raw.substring(0, digitsBefore - 1) + raw.substring(digitsBefore);
      digitsBefore--;
    }
    final buffer = StringBuffer();
    var caret = 0;
    for (var i = 0; i < digits.length; i++) {
      buffer.write(digits[i]);
      if (i == 1 || i == 3) buffer.write('/');
      if (i < digitsBefore) caret = buffer.length;
    }
    return TextEditingValue(text: buffer.toString(), selection: TextSelection.collapsed(offset: caret));
  }
}
