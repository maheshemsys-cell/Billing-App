import 'bill_master_repository.dart';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_colors.dart';

import 'bill_controller.dart';
import 'bill_live_view.dart';
import '../pos/pos_screen.dart' show BillPreviewDialog;
import '../../core/database/app_database.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/sync/sync_service.dart';
import '../../models/pos_bill.dart';
import '../../core/widgets/liquid_background.dart';

class BillListScreen extends StatefulWidget {
  const BillListScreen({super.key});

  @override
  State<BillListScreen> createState() => BillListScreenState();
}

class BillListScreenState extends State<BillListScreen> {
  late final BillController c;
  String? _paymentFilter;
  final ScrollController _scrollController =
  ScrollController();
  final _locationId = AppDatabase.activeLocationId;
  final _master=BillMasterRepository.instance;
  bool get _sessionLocked => !AppDatabase.hasActiveLocation ||
      AppDatabase.activeLocationId != _locationId ||
      AppDatabase.isSwitchingLocation || AuthService.isLoggingOut ||
      AppModeService.instance.isSwitching ||
      SyncService.instance.isDrainingForLogout;

  @override
  void initState() {
    super.initState();
    c = BillController();
    c.initialize(refreshOnline:true);
  }

  Future<void> refresh() async { await c.refresh(); }
  @override
  void dispose() {
    _scrollController.dispose();
    c.dispose();
    super.dispose();
  }

  void _showBillDetails(POSBill bill) {
    if (_sessionLocked) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BillDetailsScreen(bill: bill),
      ),
    );
  }

  Future<void> _reprint(POSBill bill) async {
    if (_sessionLocked) return;
    await showDialog<void>(context: context, barrierDismissible: false,
        builder: (_) => BillPreviewDialog(bill: bill, isReprint: true));
  }

  Map<String,String> get _paymentChoices => {for(final e in _master.payments.entries) '${e.key}':e.value};
  int get _paymentId => int.tryParse(_paymentFilter??'')??0;
  Future<void> _applyFilters() => c.setApiFilters(payment:_paymentId);
  bool _matchesPayment(POSBill bill) {
    if(_paymentFilter==null) return true;
    return (bill.paymentModeId??_master.paymentId(bill.payment))==_paymentId;
  }
  List<POSBill> get _visibleBills =>
      c.filteredBills.where(_matchesPayment).toList();

  Widget _filterGrid() => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final dark = theme.brightness == Brightness.dark;
      final accent = dark ? scheme.primary : AppColors.primary;
      final surface = dark ? const Color(0xFF14251C) : const Color(0xFFCADBDD);
      final inputColor = Colors.white.withValues(alpha: dark ? .06 : .68);
      final payments = _paymentChoices;
      if (_paymentFilter != null && !payments.containsKey(_paymentFilter)) payments[_paymentFilter!] = 'Unavailable mode (${_paymentFilter!})';
      Widget labeled(String label, Widget child) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.only(left: 3, bottom: 5),
              child: Text(label, style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurface, fontWeight: FontWeight.w700))),
          child,
        ],
      );
      OutlineInputBorder outline(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: color),
      );
      Widget field(String label, String? value, Map<String,String> choices,
          IconData icon, ValueChanged<String?> changed) => labeled(label,
        DropdownButtonFormField<String>(
          key: ValueKey('$label-$value-${choices.keys.join(',')}'), initialValue: choices.containsKey(value) ? value : '',
          isExpanded: true,
          icon: Icon(Icons.keyboard_arrow_down_rounded, color: accent),
          dropdownColor: surface,
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w600),
          decoration: InputDecoration(
            isDense: true, filled: true, fillColor: inputColor,
            prefixIcon: Icon(icon, color: accent, size: 19),
            prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 44),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
            border: outline(scheme.outlineVariant),
            enabledBorder: outline(accent.withValues(alpha: .22)),
            focusedBorder: outline(accent),
          ),
          items: [DropdownMenuItem(value: '', child: Text('All $label')),
            ...choices.entries.map((v) => DropdownMenuItem(value: v.key,
                child: Text(v.value, maxLines: 1, overflow: TextOverflow.ellipsis)))],
          onChanged: _sessionLocked ? null : (v) => changed(v == '' ? null : v),
        ),
      );
      final visible = _sessionLocked ? <POSBill>[] : _visibleBills;
      final total = visible.fold<double>(0, (sum, b) => sum + b.total);
      final dateLabel = c.hasDateFilter
          ? '${_dateText(c.fromDate!)} – ${_dateText(c.toDate!)}' : 'All dates';
      final filtered = c.hasDateFilter || _paymentFilter != null;
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: .65)),
          boxShadow: [BoxShadow(color: scheme.shadow.withValues(alpha: .08),
              blurRadius: 14, offset: const Offset(0, 4))],
        ),
        child: LayoutBuilder(builder: (context, bounds) {
          final width = bounds.maxWidth;
          const gap = 14.0;
          final columns = width >= 720 ? 3 : width >= 450 ? 2 : 1;
          final fieldWidth = (width - gap * (columns - 1)) / columns;
          return Wrap(spacing: gap, runSpacing: 12,
              children: [
                SizedBox(width: fieldWidth, child: labeled('Date range',
                  OutlinedButton.icon(
                    onPressed: _sessionLocked ? null : _pickDates,
                    icon: Icon(Icons.calendar_month_outlined, color: accent, size: 19),
                    label: Text(dateLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: scheme.onSurface, backgroundColor: inputColor,
                      minimumSize: const Size(0, 48),
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      side: BorderSide(color: accent.withValues(alpha: .22)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                )),
                SizedBox(width: fieldWidth, child: field('Payments', _paymentFilter, payments,
                    Icons.payments_outlined, (v) async { setState(() => _paymentFilter = v); await _applyFilters(); })),
                SizedBox(width: fieldWidth, child: labeled('Filtered results',
                  Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .09),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: accent.withValues(alpha: .22)),
                    ),
                    child: Row(children: [
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${visible.length} bills', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                          Text('₹${total.toStringAsFixed(2)}', maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(color: accent, fontWeight: FontWeight.w800)),
                        ],
                      )),
                      IconButton(
                        tooltip: 'Reset all filters',
                        icon: Icon(Icons.filter_alt_off_outlined, color: filtered ? accent : scheme.onSurfaceVariant),
                        visualDensity: VisualDensity.compact,
                        onPressed: _sessionLocked || !filtered ? null : () {
                          setState(() { _paymentFilter = null; });
                          c.clearDateRange();
                          _applyFilters();
                        },
                      ),
                    ]),
                  ),
                )),
              ]);
        }),
      );
    },
  );

  Future<void> _pickDates() async {
    if (_sessionLocked) return;
    final initial = c.fromDate != null && c.toDate != null
        ? DateTimeRange(start: c.fromDate!, end: c.toDate!) : null;
    final range = await showDialog<DateTimeRange>(
      context: context,
      builder: (_) => _DateRangeDialog(initialRange: initial),
    );
    if (!mounted || range == null || _sessionLocked) return;
    c.setDateRange(from: range.start, to: range.end);
    await _applyFilters();
  }



  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const LiquidBackground(),

          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                16, 12, 16, 10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // EXISTING HEADER
                  _glassHeader(),

                  const SizedBox(height: 12),
                  _filterGrid(),
                  const SizedBox(height: 12),

                  const Text(
                    'Recent Bills',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),

                  const SizedBox(height: 10),
                  ListenableBuilder(listenable:c,builder:(context,_)=>Text(c.isRefreshing ? 'Refreshing bills...' : c.error != null ? '${c.error} • Showing cached/local bills' : c.showingServerBills ? 'Server & Local Bills' : 'Local bills', style: const TextStyle(color: Colors.white, fontSize: 12))),

                  Expanded(
                    child: ListenableBuilder(
                      listenable: c,
                      builder: (context, child) {
                        final bills = _sessionLocked
                            ? <POSBill>[]
                            : _visibleBills;

                        // EXISTING LOADING STATE
                        if ((c.isLoading || c.isRefreshing) && bills.isEmpty) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }

                        // EXISTING EMPTY STATE
                        if (bills.isEmpty) {
                          return const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.receipt_long_rounded,
                                  size: 55,
                                  color: Colors.white54,
                                ),
                                SizedBox(height: 12),
                                Text(
                                  'No bills found',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        // RESPONSIVE GRID
                        return LayoutBuilder(
                          builder: (context, constraints) {
                            final width = constraints.maxWidth;

                            final columns = width >= 1120
                                ? 3
                                : width >= 740
                                ? 2
                                : 1;

                            final textScale =
                            MediaQuery.textScalerOf(context)
                                .scale(1.0);

                            final cardHeight = 220.0 +
                                (textScale > 1
                                    ? (textScale - 1) * 150
                                    : 0.0);

                            return ScrollConfiguration(
                              behavior:
                              ScrollConfiguration.of(context)
                                  .copyWith(scrollbars: false),

                              child: Scrollbar(
                                controller: _scrollController,
                                thumbVisibility: true,
                                trackVisibility: true,
                                interactive: true,
                                thickness: 7,
                                radius: const Radius.circular(10),

                                child: GridView.builder(
                                  controller: _scrollController,
                                  primary: false,

                                  physics:
                                  const ClampingScrollPhysics(),

                                  padding: const EdgeInsets.only(
                                    top: 2,
                                    right: 13,
                                    bottom: 12,
                                  ),

                                  gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    crossAxisSpacing: 12,
                                    mainAxisSpacing: 12,
                                    mainAxisExtent: cardHeight,
                                  ),

                                  itemCount: bills.length,

                                  itemBuilder: (context, index) {
                                    final b = bills[index];

                                    return BillCard(
                                      key: ValueKey(
                                        b.uuid.isEmpty
                                            ? b.id
                                            : b.uuid,
                                      ),
                                      bill: b,
                                      onPrint: () => _reprint(b),
                                      onDetails: () =>
                                          _showBillDetails(b),
                                    );
                                  },
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _glassHeader() {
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
                  crossAxisAlignment:
                  CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Bills',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'All generated bills',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              ListenableBuilder(
                listenable: c,
                builder: (context, _) => IconButton(
                  tooltip: 'Refresh bills',
                  onPressed: c.isRefreshing || _sessionLocked ? null : () async { await c.refresh(); },
                  icon: const Icon(Icons.refresh, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ======================================================
// BILL CARD
// ======================================================


class BillCard extends StatelessWidget {
  const BillCard({
    super.key,
    required this.bill,
    required this.onDetails,
    required this.onPrint,
  });

  final POSBill bill;
  final VoidCallback onDetails;
  final VoidCallback onPrint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final isDark =
        theme.brightness == Brightness.dark;

    // EXISTING BILL DATA

    final date = _billDate(bill);

    final lines = _billLines(bill);

    final itemCount = lines.length;

    final quantity = lines.fold<double>(
      0,
          (sum, line) => sum + _lineQuantity(line),
    );

    final customer = bill.customer.trim();

    final table = _textField(
      bill,
      'table',
      fallback: '—',
    );

    final tableLabel = RegExp(r'^table(?:\s|[-:]|$)', caseSensitive: false)
        .hasMatch(table.trim())
        ? table.trim()
        : 'Table ${table.trim()}';

    final payment = _textField(
      bill,
      'payment',
      fallback: '—',
    );

    final syncStatus = switch (bill.syncStatus) {
      'synced' => 'Synced',
      'in_progress' => 'Syncing',
      'failed' => 'Failed',
      _ => 'Pending',
    };

    // THEME COLORS

    final accent = isDark
        ? const Color(0xFF6EE7A0)
        : AppColors.primary;

    final titleColor = isDark
        ? const Color(0xFFF4FFF8)
        : const Color(0xFF14291C);

    final mutedColor = isDark
        ? const Color(0xFFBACCC0)
        : const Color(0xFF52655A);

    final warningColor = isDark
        ? const Color(0xFFFCD34D)
        : const Color(0xFFB45309);

    final errorColor = isDark
        ? const Color(0xFFFCA5A5)
        : const Color(0xFFB91C1C);

    final syncColor = switch (bill.syncStatus) {
      'synced' => accent,
      'failed' => errorColor,
      _ => warningColor,
    };

    final borderRadius =
    BorderRadius.circular(20);

    // GLASS CARD

    return Container(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: isDark ? 0.20 : 0.08,
            ),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),

      child: ClipRRect(
        borderRadius: borderRadius,

        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: 18,
            sigmaY: 18,
          ),

          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),

            decoration: BoxDecoration(
              borderRadius: borderRadius,

              color: isDark ? const Color(0xFF14251C) : const Color(0xFFCADBDD),

              border: Border.all(
                color: Colors.white.withValues(
                  alpha: isDark ? 0.14 : 0.72,
                ),
                width: 1.2,
              ),
            ),

            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,

              children: [
                // ======================================
                // INVOICE NUMBER AND PAYMENT MODE
                // ======================================

                // ======================================
// INVOICE NUMBER AND PAYMENT MODE
// ======================================

                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(
                        Icons.receipt_long_rounded,
                        color: accent,
                        size: 17,
                      ),
                    ),

                    const SizedBox(width: 8),

                    // INVOICE NUMBER - LEFT SIDE
                    Expanded(
                      flex: 3,
                      child: Tooltip(
                        message:
                        bill.invoiceLabel,
                        child: Text(
                          bill.invoiceLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: titleColor,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(width: 8),

                    // PAYMENT MODE - EXTREME RIGHT SIDE
                    Flexible(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Tooltip(
                          message: payment.toUpperCase(),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: accent.withValues(alpha: 0.15),
                              ),
                            ),
                            child: Text(
                              payment.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: accent,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                // Show the customer name only when a real name is present.
                if (bill.hasCustomerName) ...[
                  const SizedBox(height: 8),
                  Tooltip(
                    message: customer,
                    child: Text(
                      customer,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: mutedColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 6),

                Container(
                  height: 1,
                  width: double.infinity,
                  color: accent.withValues(
                    alpha: 0.16,
                  ),
                ),

                const SizedBox(height: 7),

                // ======================================
                // TABLE NUMBER AND SYNC STATUS
                // ======================================

                Row(
                  children: [
                    Expanded(
                      child: _billCardMeta(
                        icon: Icons.table_restaurant_outlined,
                        text: tableLabel,
                        color: mutedColor,
                      ),
                    ),

                    const SizedBox(width: 8),

                    Expanded(
                      child: _billCardMeta(
                        icon: Icons.cloud_outlined,
                        text: syncStatus,
                        color: syncColor,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 5),

                // ======================================
                // DATE AND TIME
                // ======================================

                Row(
                  children: [
                    Expanded(
                      child: _billCardMeta(
                        icon:
                        Icons.calendar_today_outlined,

                        text: _dateText(date),

                        color: mutedColor,
                      ),
                    ),

                    const SizedBox(width: 8),

                    Expanded(
                      child: _billCardMeta(
                        icon: Icons.access_time_rounded,
                        text: _timeText(date),
                        color: mutedColor,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 5),

                // ======================================
                // TOTAL ITEMS AND QUANTITY
                // ======================================

                Row(
                  children: [
                    Expanded(
                      child: _billCardMeta(
                        icon:
                        Icons.shopping_bag_outlined,

                        text: '$itemCount items',

                        color: mutedColor,
                      ),
                    ),

                    const SizedBox(width: 8),

                    Expanded(
                      child: _billCardMeta(
                        icon:
                        Icons.inventory_2_outlined,

                        text:
                        '${_formatQty(quantity)} qty',

                        color: mutedColor,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 7),

                Container(
                  height: 1,
                  width: double.infinity,
                  color: accent.withValues(
                    alpha: 0.16,
                  ),
                ),

                const SizedBox(height: 6),

                // ======================================
                // BILL TOTAL AND DETAILS BUTTON
                // ======================================

                const Spacer(),
                Row(
                  crossAxisAlignment:
                  CrossAxisAlignment.center,

                  children: [
                    Expanded(
                      child: Tooltip(
                        message:
                        '₹${_billTotal(bill).toStringAsFixed(2)}',

                        child: FittedBox(
                          fit: BoxFit.scaleDown,

                          alignment:
                          Alignment.centerLeft,

                          child: Text(
                            '₹${_billTotal(bill).toStringAsFixed(2)}',

                            style: TextStyle(
                              color: accent,
                              fontSize: 23,
                              fontWeight:
                              FontWeight.w900,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(width: 8),

                    Tooltip(
                      message: 'Reprint bill',
                      child: OutlinedButton.icon(
                        onPressed: onPrint,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(34, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        icon: const Icon(Icons.print_outlined, size: 16),
                        label: const Text('Print', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      onPressed: onDetails,

                      icon: const Icon(
                        Icons.receipt_long_outlined,
                        size: 16,
                      ),

                      label: const Text(
                        'Details',

                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      style: FilledButton.styleFrom(
                        backgroundColor:
                        AppColors.primary,

                        foregroundColor: Colors.white,

                        elevation: 0,

                        minimumSize: const Size(0, 34),

                        tapTargetSize:
                        MaterialTapTargetSize
                            .shrinkWrap,

                        visualDensity:
                        VisualDensity.compact,

                        padding:
                        const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),

                        shape: RoundedRectangleBorder(
                          borderRadius:
                          BorderRadius.circular(10),
                        ),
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
  }

  // ====================================================
  // COMPACT BILL METADATA
  // ====================================================

  Widget _billCardMeta({
    required IconData icon,
    required String text,
    required Color color,
  }) {
    return Row(
      children: [
        Icon(
          icon,
          size: 14,
          color: color,
        ),

        const SizedBox(width: 5),

        Expanded(
          child: Tooltip(
            message: text,

            child: Text(
              text,

              maxLines: 1,

              overflow: TextOverflow.ellipsis,

              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }
}


// ======================================================
// BILL DETAILS SCREEN
// ======================================================

class BillDetailsScreen extends StatelessWidget {
  final POSBill bill;

  const BillDetailsScreen({
    super.key,
    required this.bill,
  });

  @override
  Widget build(BuildContext context) => BillLiveView(bill: bill,
      builder: (_, current) => _BillDetailsContent(bill: current));
}

class _BillDetailsContent extends StatelessWidget {
  const _BillDetailsContent({required this.bill});
  final POSBill bill;
  @override
  Widget build(BuildContext context) {
    final b = bill;
    final date = _billDate(b);
    final dateText = _dateText(date);
    final timeText = _timeText(date);
    final lines = _billLines(b);
    final subtotal = _billSubtotal(b, lines);
    final tax = _billNumber(b, ['tax', 'gst', 'taxAmount']);
    final total = _billTotal(b, fallback: subtotal + tax);

    return Scaffold(
      backgroundColor: AppColors.surfaceDeep,
      body: Stack(
        children: [
          // BACKGROUND IMAGE
          const LiquidBackground(),

          Positioned.fill(
            child: Container(
              color: AppColors.surfaceDeep
                  .withValues(alpha: 0.60),
            ),
          ),

          SafeArea(
            child: Column(
              children: [
                // APP BAR
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    16, 10, 16, 15,
                  ),
                  child: Row(
                    children: [
                      _roundButton(
                        icon: Icons.arrow_back_rounded,
                        onTap: () =>
                            Navigator.pop(context),
                      ),
                      const SizedBox(width: 13),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment:
                          CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Bill Details',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 21,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Invoice information & items',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: SingleChildScrollView(
                    physics:
                    const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                      15, 0, 15, 25,
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.surfaceLight,
                        borderRadius:
                        BorderRadius.circular(26),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: 0.25),
                            blurRadius: 25,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          // INVOICE HEADER
                          Container(
                            width: double.infinity,
                            padding:
                            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  AppColors.secondaryDeep,
                                  AppColors.secondaryDark,
                                  AppColors.secondaryTeal,
                                ],
                              ),
                              borderRadius:
                              BorderRadius.vertical(
                                top: Radius.circular(26),
                              ),
                            ),
                            child: Stack(
                              children: [
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(20),
                                    child: BackdropFilter(
                                      filter: ImageFilter.blur(
                                        sigmaX: 12,
                                        sigmaY: 12,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(
                                            alpha: 0.16,
                                          ),
                                          borderRadius: BorderRadius.circular(20),
                                          border: Border.all(
                                            color: Colors.white.withValues(
                                              alpha: 0.30,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          _textField(b, 'payment', fallback: '—').toUpperCase(),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Column(
                                  children: [
                                    const Icon(
                                      Icons
                                          .restaurant_menu_rounded,
                                      color: AppColors.warningLight,
                                      size: 20,
                                    ),
                                    const SizedBox(height: 2),
                                    const Text(
                                      'BILL INVOICE',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight:
                                        FontWeight.w900,
                                        letterSpacing: 1.2,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      'Invoice No. ${b.invoiceLabel}',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                      ),
                                    ),
                                    if (b.hasSeparateLocalReference)
                                      Text('Local / KOT Ref. KOT-${b.number}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                                    if (!b.hasServerBillId)
                                      const Text('Server Bill ID awaiting sync', style: TextStyle(color: Colors.white70, fontSize: 11)),
                                    const SizedBox(height: 3),
                                    Container(
                                      height: 1,
                                      color: Colors.white24,
                                    ),
                                    const SizedBox(height: 7),

                                  ],
                                ),
                              ],
                            ),
                          ),

                          Padding(
                            padding:
                            const EdgeInsets.all(12),
                            child: Column(
                              children: [
                                // CUSTOMER INFORMATION
                                _detailSectionTitle(
                                  'INVOICE INFORMATION',
                                  Icons
                                      .description_outlined,
                                ),

                                const SizedBox(height: 13),

                                _infoCard([
                                  _infoRow(
                                    'Date',
                                    dateText,
                                  ),
                                  _infoRow(
                                    'Out Time',
                                    timeText,
                                  ),
                                  if (b.serverId != null) _infoRow('Server Bill ID', '${b.serverId}'),
                                  if (b.locationName?.isNotEmpty == true) _infoRow('Location', b.locationName!),
                                  if (b.userName?.isNotEmpty == true) _infoRow('User', b.userName!),
                                  if (b.paymentModeId != null) _infoRow('Payment Mode ID', '${b.paymentModeId}'),
                                  if (b.hasCustomerName) _infoRow('Customer', b.customer),
                                  _infoRow(
                                    'Table',
                                    _textField(b, 'table', fallback: '—'),
                                  ),
                                  _infoRow(
                                    'Payment',
                                    _textField(b, 'payment', fallback: '—').toUpperCase(),
                                  ),
                                  if (b.isMixedPayment) ...[
                                    _infoRow('Cash', b.cashAmount == null ? 'Not available' : '₹${b.cashAmount!.toStringAsFixed(2)}'),
                                    _infoRow('Online', b.onlineAmount == null ? 'Not available' : '₹${b.onlineAmount!.toStringAsFixed(2)}'),
                                  ],
                                  if (_billNumber(b, ['taxRate', 'gstRate']) > 0)
                                    _infoRow(
                                      'Tax rate',
                                      '${(b.taxRate * 100).toStringAsFixed(2)}%',
                                    ),
                                ]),

                                const SizedBox(height: 10),

                                // ITEMS
                                _detailSectionTitle(
                                  'ORDERED ITEMS',
                                  Icons.shopping_bag_outlined,
                                ),

                                const SizedBox(height: 12),

                                _itemsHeader(),

                                ...List.generate(
                                  lines.length,
                                      (index) {
                                    final line = lines[index];

                                    final name =
                                    _lineName(line);

                                    final qty =
                                    _lineQuantity(line);

                                    final rate =
                                    _lineRate(line);

                                    final amount =
                                    _lineAmount(
                                      line,
                                      qty,
                                      rate,
                                    );

                                    return _itemRow(
                                      index + 1,
                                      name,
                                      qty,
                                      rate,
                                      amount,
                                    );
                                  },
                                ),

                                const SizedBox(height: 12),

                                const Divider(
                                  color: AppColors.borderGreen,
                                  thickness: 1,
                                ),

                                _totalRow(
                                  'Subtotal',
                                  subtotal,
                                  isBold: false,
                                ),
                                if (tax > 0) ...[
                                  const SizedBox(height: 7),
                                  _totalRow('Tax / GST', tax, isBold: false),
                                ],
                                const SizedBox(height: 10),

                                Container(
                                  padding:
                                  const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: const Color(
                                      0xFFE3F4E9,
                                    ),
                                    borderRadius:
                                    BorderRadius.circular(16),
                                    border: Border.all(
                                      color: const Color(
                                        0xFFB5DFC3,
                                      ),
                                    ),
                                  ),
                                  child: _totalRow(
                                    'Grand Total',
                                    total,
                                    isBold: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


// ======================================================
// BILL DATA HELPERS
// ======================================================

String _textField(POSBill bill, String key, {required String fallback}) {
  final value = switch (key) {
    'number' => bill.invoiceNumber,
    'customer' => bill.customer,
    'table' => bill.table,
    'payment' => bill.payment,
    _ => '',
  };
  return value.trim().isEmpty ? fallback : value;
}
DateTime _billDate(POSBill bill) => bill.displayOutTime.toLocal();
String _dateText(DateTime date) => '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
String _timeText(DateTime date) => '${(date.hour % 12 == 0 ? 12 : date.hour % 12).toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}:${date.second.toString().padLeft(2, '0')} ${date.hour < 12 ? 'AM' : 'PM'}';
List<POSBillLine> _billLines(POSBill bill) => bill.lines;
double _billNumber(POSBill bill, List<String> keys) => switch (keys.first) {
  'tax' => bill.tax, 'taxRate' => bill.taxRate,
  'subtotal' => bill.subtotal, 'total' => bill.total, _ => 0.0,
};
double _lineQuantity(POSBillLine line) => line.qty.toDouble();
String _lineName(POSBillLine line) => line.displayProductName;
double _lineRate(POSBillLine line) => line.price;
double _lineAmount(POSBillLine line, double quantity, double rate) => line.total;
double _billSubtotal(POSBill bill, List<POSBillLine> lines) => bill.subtotal;
double _billTotal(POSBill bill, {double? fallback}) => bill.total;

String _formatQty(double value) =>
    value == value.roundToDouble() ? value.toInt().toString() : value.toString();

// ======================================================
// UI HELPERS
// ======================================================

Widget _roundButton({
  required IconData icon,
  required VoidCallback onTap,
}) {
  return ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: BackdropFilter(
      filter: ImageFilter.blur(
        sigmaX: 15,
        sigmaY: 15,
      ),
      child: Material(
        color: Colors.white.withValues(alpha: 0.13),
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 48,
            width: 48,
            decoration: BoxDecoration(
              border: Border.all(
                color: Colors.white24,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              icon,
              color: Colors.white,
              size: 23,
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _detailSectionTitle(
    String title,
    IconData icon,
    ) {
  return Row(
    children: [
      Icon(
        icon,
        color: AppColors.primary,
        size: 19,
      ),
      const SizedBox(width: 8),
      Text(
        title,
        style: const TextStyle(
          color: AppColors.textDark,
          fontSize: 12,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
        ),
      ),
    ],
  );
}

Widget _infoCard(List<Widget> children) {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(17),
      border: Border.all(
        color: AppColors.borderLight,
      ),
    ),
    child: Column(
      children: children,
    ),
  );
}

Widget _infoRow(String label, String value) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 12,
            ),
          ),
        ),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: AppColors.textDark,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _itemsHeader() {
  return Container(
    padding: const EdgeInsets.symmetric(
      horizontal: 9,
      vertical: 12,
    ),
    decoration: BoxDecoration(
      color: AppColors.primary,
      borderRadius: BorderRadius.circular(12),
    ),
    child: const Row(
      children: [
        Expanded(
          flex: 5,
          child: Text(
            'Item',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 11,
            ),
          ),
        ),
        Expanded(
          flex: 2,
          child: Text(
            'Qty',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 11,
            ),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'Rate',
            textAlign: TextAlign.right,
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 11,
            ),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'Amount',
            textAlign: TextAlign.right,
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 11,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _itemRow(
    int index,
    String name,
    double qty,
    double rate,
    double amount,
    ) {
  return Container(
    padding: const EdgeInsets.symmetric(
      horizontal: 5,
      vertical: 6,
    ),
    decoration: const BoxDecoration(
      border: Border(
        bottom: BorderSide(
          color: AppColors.borderSoft,
        ),
      ),
    ),
    child: Row(
      children: [
        Expanded(
          flex: 5,
          child: Row(
            children: [
              Container(
                height: 25,
                width: 25,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.surfaceGreenPale,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$index',
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textDark,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          flex: 2,
          child: Text(
            _formatQty(qty),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textDark,
              fontSize: 11,
            ),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            '₹${rate.toStringAsFixed(2)}',
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: AppColors.textDark,
              fontSize: 10,
            ),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            '₹${amount.toStringAsFixed(2)}',
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: AppColors.textDark,
              fontSize: 10,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
}



Widget _totalRow(
    String label,
    double amount, {
      required bool isBold,
    }) {
  return Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: TextStyle(
            color: AppColors.textDark,
            fontSize: isBold ? 16 : 13,
            fontWeight:
            isBold ? FontWeight.w900 : FontWeight.w600,
          ),
        ),
      ),
      Text(
        '₹${amount.toStringAsFixed(2)}',
        style: TextStyle(
          color: AppColors.textDark,
          fontSize: isBold ? 17 : 13,
          fontWeight:
          isBold ? FontWeight.w900 : FontWeight.w700,
        ),
      ),
    ],
  );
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
