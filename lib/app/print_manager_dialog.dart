import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../core/database/app_database.dart';
import '../core/services/print_queue_service.dart';
import '../models/pos_bill.dart';
import '../screens/pos/pos_screen.dart';

class PrintManagerDialog extends StatefulWidget {
  const PrintManagerDialog({super.key});
  @override
  State<PrintManagerDialog> createState() => _PrintManagerDialogState();
}

class _PrintManagerDialogState extends State<PrintManagerDialog> {
  final _service = PrintQueueService.instance;
  final _db = AppDatabase.businessDatabase;
  late final _jobs = _service.watch(_db);
  List<Printer> _printers = [];
  String? _kitchen, _customer;
  String? _message;
  bool _working = false;
  String _filter = 'attention';
  final _scrollController = ScrollController();
  bool _loadingPrinters = false;

  static const _attentionStates = <String>{
    'pending', 'unknown', 'restored', 'submitting', 'submitted',
  };

  Color get _panel => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF1C3027) : const Color(0xFFEDF4F4);
  Color get _background => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF14251C) : const Color(0xFFCADBDD);
  Color get _ink => Theme.of(context).colorScheme.onSurface;
  Color get _muted => Theme.of(context).colorScheme.onSurfaceVariant;
  Color get _accent => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF75D8C9) : const Color(0xFF007C70);
  Color get _border => _muted.withValues(alpha: .20);

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (_loadingPrinters) return;
    setState(() => _loadingPrinters = true);
    try {
      final kitchen = await _db.getSetting(PrintQueueService.kitchenKey);
      final customer = await _db.getSetting(PrintQueueService.customerKey);
      final printers = await _service.printers();
      if (!mounted) return;
      setState(() { _kitchen = kitchen; _customer = customer; _printers = printers; });
    } catch (_) { if (mounted) setState(() => _message = 'Unable to list Windows printers. Check the printer driver.'); }
    finally { if (mounted) setState(() => _loadingPrinters = false); }
  }

  Future<void> _setPrinter(String key, String? value) async {
    if (_working || _service.busy) return;
    if (value != null && value.isNotEmpty && value == (key == PrintQueueService.kitchenKey ? _customer : _kitchen)) {
      setState(() => _message = 'Choose a different printer for kitchen and customer invoices.');
      return;
    }
    try {
      await _db.saveSetting(key, value ?? '');
      if (!mounted) return;
      setState(() { if (key == PrintQueueService.kitchenKey) { _kitchen = value; } else { _customer = value; } });
    } catch (_) { if (mounted) setState(() => _message = 'Unable to save printer settings.'); }
  }

  Widget _picker(String label, String key, String? current) {
    final value = current ?? '';
    final kitchen = key == PrintQueueService.kitchenKey;
    final choices = {for (final p in _printers)
      if (p.url.isNotEmpty) p.url: p.name + (p.isAvailable ? '' : ' (unavailable)')};
    if (value.isNotEmpty) choices.putIfAbsent(value, () => '$value (not found)');
    final available = _printers.any((p) => p.url == value && p.isAvailable);
    final state = _loadingPrinters ? 'Checking' : value.isEmpty ? 'Not set'
        : available ? 'Listed' : 'Unavailable';
    final color = _statusColor(available ? 'confirmed' : 'pending');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _decoration(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _iconBox(kitchen ? Icons.restaurant_menu_rounded : Icons.receipt_long_rounded),
          const SizedBox(width: 9),
          Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _ink, fontSize: 13, fontWeight: FontWeight.w800))),
          const SizedBox(width: 6),
          _pill(state, color),
        ]),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          key: ValueKey('$key-$value'), initialValue: value, isExpanded: true,
          dropdownColor: _panel, borderRadius: BorderRadius.circular(12),
          style: TextStyle(color: _ink, fontSize: 13, fontWeight: FontWeight.w600),
          decoration: InputDecoration(
            filled: true, fillColor: _background.withValues(alpha: .40),
            isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _border)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _border)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _accent)),
          ),
          items: [DropdownMenuItem(value: '', child: Text(kitchen ? 'Select kitchen printer' : 'Choose at invoice print', overflow: TextOverflow.ellipsis)),
            ...choices.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))],
          onChanged: _working || _loadingPrinters ? null : (v) => _setPrinter(key, v),
        ),
      ]),
    );
  }

  Future<bool> _confirm(String title, String message) async => await showDialog<bool>(context: context,
      builder: (ctx) => AlertDialog(title: Text(title), content: Text(message), actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
      ])) == true;

  Future<void> _print(String key, Map<String, dynamic> job) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      if (job['type'] == 'bill') {
        final bill = POSBill.fromJson(Map<String, dynamic>.from(job['payload'] as Map));
        if (!mounted) return;
        await showDialog<void>(context: context, barrierDismissible: false,
            builder: (_) => BillPreviewDialog(bill: bill, isReprint: job['state'] != 'pending'));
      } else {
        final recovery = job['state'] != 'pending';
        if (!await _confirm(recovery ? 'Recovery reprint?' : 'Print kitchen ticket?', recovery
            ? 'Verify the paper and stop any unfinished Windows queue job first. Tell kitchen staff this is a recovery copy, not a new order.'
            : 'Check earlier kitchen tickets and order status before sending this ticket.')) return;
        final message = await _service.printKitchen(_db, key, reprint: recovery);
        if (mounted) setState(() => _message = message);
      }
    } catch (_) { if (mounted) setState(() => _message = 'Print failed or was not confirmed. Check the queue.'); }
    finally { if (mounted) setState(() => _working = false); }
  }

  Future<void> _mark(String key, bool complete) async {
    if (_working || _service.busy) return;
    if (!await _confirm(complete ? 'Confirm complete receipt?' : 'Cancel print job?', complete
        ? 'Confirm that all item rows and quantities (and the invoice total for a customer bill) are physically printed.'
        : 'Cancel any corresponding Windows printer job first. This only cancels the local print request, not the KOT or bill.')) return;
    await _service.confirm(_db, key, printed: complete);
  }

  BoxDecoration _decoration({Color? color, double radius = 14}) => BoxDecoration(
    color: color ?? _panel,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: _border),
  );

  Color _statusColor(String state) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (state) {
      'confirmed' => dark ? const Color(0xFF81DCA5) : const Color(0xFF087B38),
      'unknown' || 'restored' => dark ? const Color(0xFFFFABA5) : const Color(0xFFB42318),
      'pending' => dark ? const Color(0xFFFFD080) : const Color(0xFF946019),
      'submitted' || 'submitting' => dark ? const Color(0xFFA6CAFF) : const Color(0xFF315E9E),
      _ => _muted,
    };
  }

  String _statusLabel(String state) => switch (state) {
    'pending' => 'Pending', 'unknown' => 'Verify print',
    'restored' => 'Recovery', 'submitting' => 'Submitting',
    'submitted' => 'Submitted', 'confirmed' => 'Confirmed',
    'cancelled' => 'Cancelled', _ => state,
  };

  Widget _iconBox(IconData icon, {Color? color, double size = 36}) {
    final tint = color ?? _accent;
    return Container(width: size, height: size,
        decoration: BoxDecoration(color: tint.withValues(alpha: .12), borderRadius: BorderRadius.circular(11)),
        child: Icon(icon, color: tint, size: size * .52));
  }

  Widget _pill(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: .20))),
    child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800)),
  );

  Widget _header() => Row(children: [
    _iconBox(Icons.print_outlined, size: 48),
    const SizedBox(width: 12),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Print Manager', style: TextStyle(color: _ink, fontSize: 21, fontWeight: FontWeight.w800)),
      Text('Kitchen KOT & customer invoices', maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _muted, fontSize: 12)),
    ])),
    IconButton(tooltip: 'Refresh printers', onPressed: _working || _loadingPrinters ? null : _load,
        icon: _loadingPrinters ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(Icons.refresh_rounded, color: _accent)),
    IconButton(tooltip: 'Close', onPressed: _working ? null : () => Navigator.pop(context),
        icon: Icon(Icons.close_rounded, color: _muted)),
  ]);

  Widget _settings() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    LayoutBuilder(builder: (context, bounds) {
      final kitchen = _picker('Kitchen KOT Printer', PrintQueueService.kitchenKey, _kitchen);
      final customer = _picker('Customer Bill Printer', PrintQueueService.customerKey, _customer);
      if (bounds.maxWidth < 620) {
        return Column(children: [kitchen, const SizedBox(height: 10), customer]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: kitchen), const SizedBox(width: 12), Expanded(child: customer),
      ]);
    }),
    const SizedBox(height: 10),
    Container(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9), decoration: _decoration(radius: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline_rounded, size: 17, color: _accent), const SizedBox(width: 8),
          Expanded(child: Text('KOT auto-submits to the configured kitchen printer. Customer invoices use Print Invoice. Submitted does not confirm a physical print.',
              style: TextStyle(color: _muted, fontSize: 11, height: 1.35))),
        ])),
    if (_message != null) ...[
      const SizedBox(height: 8),
      Container(padding: const EdgeInsets.all(10), decoration: _decoration(radius: 10),
          child: Row(children: [Icon(Icons.info_outline, color: _accent, size: 18), const SizedBox(width: 8),
            Expanded(child: Text(_message!, style: TextStyle(color: _ink, fontSize: 12))),
            IconButton(tooltip: 'Dismiss message', visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _message = null), icon: const Icon(Icons.close, size: 16)),
          ])),
    ],
  ]);

  Widget _metric(String label, int count, IconData icon, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    decoration: _decoration(),
    child: Row(children: [
      _iconBox(icon, color: color, size: 32), const SizedBox(width: 8),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _muted, fontSize: 11)),
        Text('$count', style: TextStyle(color: color, fontSize: 19, fontWeight: FontWeight.w800)),
      ])),
    ]),
  );

  Widget _summary(int total, int attention, int confirmed) => LayoutBuilder(builder: (context, bounds) {
    final metrics = [
      _metric('Total jobs', total, Icons.receipt_long_outlined, _accent),
      _metric('Needs attention', attention, Icons.pending_actions_rounded, _statusColor('pending')),
      _metric('Confirmed', confirmed, Icons.check_circle_outline_rounded, _statusColor('confirmed')),
    ];
    if (bounds.maxWidth < 420) {
      return Column(children: [for (var i = 0; i < metrics.length; i++) ...[
        if (i > 0) const SizedBox(height: 6), metrics[i],
      ]]);
    }
    return Row(children: [for (var i = 0; i < metrics.length; i++) ...[
      if (i > 0) const SizedBox(width: 8), Expanded(child: metrics[i]),
    ]]);
  });

  Widget _filters(int shown) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [
      Expanded(child: Text('Print jobs', style: TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w800))),
      Text('$shown shown', style: TextStyle(color: _muted, fontSize: 12)),
    ]),
    const SizedBox(height: 7),
    SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
      for (final entry in {'attention':'Needs attention', 'all':'Print history', 'kot':'Kitchen KOT', 'bill':'Customer bills'}.entries) ...[
        Padding(padding: const EdgeInsets.only(right: 7), child: ChoiceChip(
          label: Text(entry.value), selected: _filter == entry.key,
          showCheckmark: false, selectedColor: _accent.withValues(alpha: .15),
          backgroundColor: _panel, side: BorderSide(color: _filter == entry.key ? _accent : _border),
          labelStyle: TextStyle(color: _filter == entry.key ? _accent : _ink, fontSize: 12, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          onSelected: (_) { if (_scrollController.hasClients) _scrollController.jumpTo(0); setState(() => _filter = entry.key); },
        )),
      ],
    ])),
  ]);

  // Show the original print-job creation time in the device's local timezone.
  String _jobCreatedText(Map<String, dynamic> job) {
    final created = DateTime.tryParse('${job['created'] ?? ''}');
    if (created == null) return 'Date / Time unavailable';

    final local = created.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final period = local.hour < 12 ? 'AM' : 'PM';

    return '${two(local.day)}/${two(local.month)}/${local.year} '
        '${two(hour)}:${two(local.minute)}:${two(local.second)} $period';
  }

  Widget _jobCard(String key, Map<String, dynamic> job) {
    final state = '${job['state']}';
    final kitchen = job['type'] == 'kot';
    final color = _statusColor(state);
    final pending = state == 'pending';
    final submitting = state == 'submitting';
    return Container(key: ValueKey(key), margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(12), decoration: _decoration(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _iconBox(kitchen ? Icons.restaurant_menu_rounded : Icons.receipt_long_rounded),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${job['displayNumber'] ?? job['number']}', style: TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w800)),
            if (job['localReference'] != null) Text('Local / KOT Ref. ${job['localReference']}', style: TextStyle(color: _muted, fontSize: 11)),
            const SizedBox(height: 3),
            Text('Table ${job['table']} • ${kitchen ? 'Kitchen KOT' : 'Customer bill'}',
                style: TextStyle(color: _muted, fontSize: 12)),
          ])),
          const SizedBox(width: 6),
          Flexible(child: _pill(_statusLabel(state), color)),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 16, runSpacing: 5, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.calendar_today_outlined, size: 14, color: _muted),
            const SizedBox(width: 5),
            Flexible(child: Text(_jobCreatedText(job),
                style: TextStyle(color: _muted, fontSize: 12))),
          ]),
          Text('Attempts: ${job['attempts']}', style: TextStyle(color: _muted, fontSize: 12)),
          if (job['printer'] != null) Text('Printer: ${job['printer']}', style: TextStyle(color: _muted, fontSize: 12)),
        ]),
        if (job['error'] != null) ...[
          const SizedBox(height: 8),
          Container(padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: _statusColor('unknown').withValues(alpha: .08), borderRadius: BorderRadius.circular(8)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.warning_amber_rounded, size: 16, color: _statusColor('unknown')), const SizedBox(width: 7),
                Expanded(child: Text('${job['error']}', style: TextStyle(color: _statusColor('unknown'), fontSize: 12))),
              ])),
        ],
        if (!submitting) ...[
          Divider(height: 19, color: _border),
          Wrap(alignment: WrapAlignment.end, spacing: 7, runSpacing: 5, children: [
            if (state != 'confirmed') TextButton.icon(onPressed: _working ? null : () => _mark(key, true),
                icon: const Icon(Icons.check_circle_outline, size: 16), label: const Text('Already printed')),
            if (!['confirmed','cancelled'].contains(state)) TextButton.icon(onPressed: _working ? null : () => _mark(key, false),
                style: TextButton.styleFrom(foregroundColor: _statusColor('unknown')),
                icon: const Icon(Icons.close_rounded, size: 16), label: const Text('Cancel job')),
            FilledButton.icon(onPressed: _working ? null : () => _print(key, job),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF007C70), foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))),
                icon: const Icon(Icons.print_outlined, size: 17), label: Text(pending ? 'Print' : 'Reprint')),
          ]),
        ],
      ]),
    );
  }

  Widget _empty(String message, IconData icon) => Padding(padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        _iconBox(icon, size: 48), const SizedBox(height: 10),
        Text(message, textAlign: TextAlign.center, style: TextStyle(color: _muted, fontWeight: FontWeight.w600)),
      ])));

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(16), backgroundColor: _background,
      surfaceTintColor: Colors.transparent, clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: _border)),
      child: SizedBox(width: 900,
        height: (MediaQuery.sizeOf(context).height * .88).clamp(260.0, 780.0).toDouble(),
        child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _header(), const SizedBox(height: 10),
          if (_working) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: StreamBuilder<List<({String key, Map<String, dynamic> job})>>(
            stream: _jobs, builder: (context, snapshot) {
            final all = snapshot.data ?? const <({String key, Map<String, dynamic> job})>[];
            final attention = all.where((e) => _attentionStates.contains(e.job['state'])).length;
            final confirmed = all.where((e) => e.job['state'] == 'confirmed').length;
            final shown = all.reversed.where((e) => _filter == 'all' ||
                (_filter == 'attention' ? _attentionStates.contains(e.job['state']) : e.job['type'] == _filter)).toList();
            Widget controls() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _settings(), const SizedBox(height: 12),
              _summary(all.length, attention, confirmed), const SizedBox(height: 12),
              _filters(shown.length), const SizedBox(height: 8),
            ]);
            final Widget? placeholder = snapshot.hasError ? _empty('Unable to read print jobs.', Icons.error_outline)
                : !snapshot.hasData ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
                : shown.isEmpty ? _empty('No matching print jobs.', Icons.receipt_long_outlined) : null;
            return LayoutBuilder(builder: (context, bounds) {
              // Normal desktop: keep controls fixed and scroll only the jobs.
              // Small windows / large text: scroll the entire content to avoid overflow.
              final fixedControls = bounds.maxWidth >= 680 && bounds.maxHeight >= 565 &&
                  MediaQuery.textScalerOf(context).scale(1) <= 1.1 && _message == null;
              Widget scrollJobs({required bool includeControls}) => Scrollbar(
                controller: _scrollController, thumbVisibility: true, interactive: true,
                radius: const Radius.circular(8),
                child: CustomScrollView(controller: _scrollController, primary: false,
                  slivers: [
                    if (includeControls) SliverToBoxAdapter(child: controls()),
                    if (placeholder != null) SliverToBoxAdapter(child: placeholder)
                    else SliverPadding(padding: const EdgeInsets.only(right: 10, bottom: 4),
                        sliver: SliverList(delegate: SliverChildBuilderDelegate((context, index) {
                          final entry = shown[index];
                          return _jobCard(entry.key, entry.job);
                        }, childCount: shown.length))),
                  ],
                ),
              );
              if (!fixedControls) return scrollJobs(includeControls: true);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                controls(), Expanded(child: scrollJobs(includeControls: false)),
              ]);
            });
          },
          )),
        ])),
      ),
    );
  }
}
