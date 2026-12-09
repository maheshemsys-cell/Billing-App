import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../../core/network/api_config.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/liquid_background.dart';
import '../../models/factory_order.dart';
import 'order_controller.dart';
import 'qr_order_dialog.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => OrdersScreenState();
}

class OrdersScreenState extends State<OrdersScreen> {
  late final OrderController c;
  final _quantity = TextEditingController();
  final _remarks = TextEditingController();
  final _search = TextEditingController();
  final _qtyFocus = FocusNode();
  final _historyScroll = ScrollController();
  final _items = <FactoryOrderItem>[];
  FactoryProduct? _selected;
  FactoryOrder? _draft;
  String _uuid = const Uuid().v4();
  String _unit = 'LTR';
  int _tab = 0;
  bool _saving = false;
  String? _status, _product;
  DateTimeRange? _range;

  @override
  void initState() { super.initState(); c = OrderController(); unawaited(c.initialize()); }
  Future<void> refresh() => c.refresh();
  Future<bool> confirmBeforeLogout() async {
    if (_saving) { _notice('Finish the current factory order operation before logout.'); return false; }
    if (_items.isEmpty && _selected == null && _quantity.text.trim().isEmpty && _remarks.text.trim().isEmpty) return true;
    final canSave = _items.isNotEmpty && _selected == null && _quantity.text.trim().isEmpty && c.available;
    final choice = await showDialog<String>(context: context, barrierDismissible: false, builder: (ctx) => AlertDialog(
      title: const Text('Unsaved factory order'),
      content: Text(canSave ? 'Save your current factory order as a draft before logout?' : 'Return to the order to finish the entry, or discard it before logout.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, 'back'), child: const Text('Cancel')),
        OutlinedButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: const Text('Discard')),
        FilledButton(onPressed: canSave ? () => Navigator.pop(ctx, 'draft') : null, child: const Text('Save Draft'))],
    ));
    if (!mounted || choice == null || choice == 'back') return false;
    if (choice == 'discard') { setState(_clear); return true; }
    setState(() => _saving = true);
    try {
      final saved = await c.save(uuid: _uuid, items: List.of(_items), remarks: _remarks.text, draft: true);
      if (!saved.editable || !mounted) return false;
      setState(_clear);
      return true;
    } catch (_) { _notice('Draft could not be saved. Logout cancelled.'); return false; }
    finally { if (mounted) setState(() => _saving = false); }
  }
  @override
  void dispose() {
    c.dispose(); _quantity.dispose(); _remarks.dispose(); _search.dispose(); _qtyFocus.dispose();
    _historyScroll.dispose(); super.dispose();
  }
  Color get _accent => Theme.of(context).colorScheme.primary;
  Color get _surface => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF14251C) : const Color(0xFFCADBDD);
  Color get _inner => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF203329) : const Color(0xFFE9F1F1);
  Color get _ink => Theme.of(context).colorScheme.onSurface;
  bool get _locked => _saving || !c.available;
  String _date(DateTime d) { final l = d.toLocal(); return '${l.day.toString().padLeft(2,'0')}/${l.month.toString().padLeft(2,'0')}/${l.year}'; }
  void _notice(String message) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message))); }
  Widget _panel(Widget child, {bool inner = false, EdgeInsets padding = const EdgeInsets.all(14)}) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: inner ? _inner : _surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _accent.withValues(alpha: .16)),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .045),
          blurRadius: 10, offset: const Offset(0, 3))],
    ), child: child,
  );
  Widget _heading(String title, String subtitle, IconData icon) => Row(children: [
    Container(width: 46, height: 46, decoration: BoxDecoration(
        color: _accent.withValues(alpha: .13), borderRadius: BorderRadius.circular(14)),
        child: Icon(icon, color: _accent, size: 24)),
    const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: TextStyle(color: _ink, fontSize: 19, fontWeight: FontWeight.w800)),
      const SizedBox(height: 3),
      Text(subtitle, style: TextStyle(color: _ink.withValues(alpha: .72), fontSize: 12)),
    ])),
  ]);
  InputDecoration _dec(String label, {IconData? icon}) => InputDecoration(
    labelText: label, isDense: true, filled: true, fillColor: _inner,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    prefixIcon: icon == null ? null : Icon(icon, size: 19, color: _accent),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: _accent.withValues(alpha: .20))),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: _accent, width: 1.5)),
  );
  ButtonStyle get _filledStyle => FilledButton.styleFrom(
    minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  );
  ButtonStyle get _outlineStyle => OutlinedButton.styleFrom(
    minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    side: BorderSide(color: _accent.withValues(alpha: .35)),
  );
  Widget _header() {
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
                  Icons.assignment_outlined,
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
                      'Factory Orders',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Product requirements for the factory',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Refresh orders and products',
                onPressed: c.refreshing || _locked ? null : c.refresh,
                icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
  Widget _tabs() => _panel(Row(children: [for (var i = 0; i < 2; i++) ...[
    if (i > 0) const SizedBox(width: 8),
    Expanded(child: _tab == i
        ? FilledButton.icon(style: _filledStyle, onPressed: _saving ? null : () => setState(() => _tab = i),
        icon: Icon(i == 0 ? Icons.add_box_outlined : Icons.history_rounded), label: Text(i == 0 ? 'New Order' : 'Order History'))
        : OutlinedButton.icon(style: _outlineStyle, onPressed: _saving ? null : () => setState(() => _tab = i),
        icon: Icon(i == 0 ? Icons.add_box_outlined : Icons.history_rounded), label: Text(i == 0 ? 'New Order' : 'Order History'))),
  ]]), padding: const EdgeInsets.all(6));
  Widget _meta(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: TextStyle(color: _ink.withValues(alpha: .65), fontSize: 11)), const SizedBox(height: 3),
    Text(value, style: TextStyle(color: _ink, fontWeight: FontWeight.w700, fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
  ]);
  Future<void> _chooseProduct() async {
    if (_locked) return;
    if (c.products.isEmpty) { _notice('No saved products available. Refresh the product master first.'); return; }
    final chosen = await showDialog<FactoryProduct>(context: context, builder: (ctx) => _ProductPicker(products: c.products));
    if (chosen == null || !mounted || _locked) return;
    setState(() => _selected = chosen); _qtyFocus.requestFocus();
  }
  void _add() {
    if (_locked) return;
    final product = _selected;
    final milli = parseFactoryQuantity(_quantity.text, _unit);
    if (product == null || milli == null) { _notice('Choose a product and enter a valid positive quantity.'); return; }
    final index = _items.indexWhere((i) => i.product.key == product.key && i.unit == _unit);
    final merged = index < 0 ? milli : _items[index].milli + milli;
    if (parseFactoryQuantity(formatFactoryQuantity(merged), _unit) != merged) { _notice('Quantity exceeds the allowed limit.'); return; }
    setState(() {
      if (index < 0) { _items.add(FactoryOrderItem(product: product, milli: milli, unit: _unit)); }
      else { _items[index] = _items[index].withQuantity(merged); }
      _quantity.clear(); _selected = null;
    });
  }

  Future<void> _editItem(int index) async {
    if (_locked) return;
    final item = _items[index];
    final newQty = await showDialog<int>(context: context, builder: (_) => _QuantityDialog(item: item));
    if (!mounted || newQty == null || _locked) return;
    setState(() => _items[index] = item.withQuantity(newQty));
  }

  Map<String,int> _totals(List<FactoryOrderItem> items) {
    final result = <String,int>{};
    for(final i in items) { result.update(i.unit, (v) => v+i.milli, ifAbsent: () => i.milli); }
    return result;
  }

  Widget _summary(List<FactoryOrderItem> items) => Wrap(spacing: 8, runSpacing: 8, children: [
    for (final e in _totals(items).entries) Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: _accent.withValues(alpha: .10), borderRadius: BorderRadius.circular(10)),
        child: Text('${formatFactoryQuantity(e.value)} ${factoryUnits[e.key]}',
            style: TextStyle(color: _accent, fontWeight: FontWeight.w800, fontSize: 13))),
  ]);
  Widget _sectionTitle(String title, IconData icon, {String? trailing}) => Row(children: [
    Icon(icon, size: 19, color: _accent), const SizedBox(width: 8),
    Expanded(child: Text(title, style: TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w800))),
    if (trailing != null) Text(trailing, style: TextStyle(color: _ink.withValues(alpha: .65), fontSize: 12)),
  ]);
  Future<bool> _confirm(String title, String message) async => await showDialog<bool>(context: context,
      builder: (ctx) => AlertDialog(title: Text(title), content: Text(message), actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Back')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
      ])) == true;
  Future<void> _save({required bool draft}) async {
    if (_locked) return;
    if (_items.isEmpty) { _notice('Add at least one product.'); return; }
    if (_selected != null || _quantity.text.trim().isNotEmpty) { _notice('Add or clear the unfinished product first.'); return; }
    setState(() => _saving = true);
    try {
      if (!draft) {
        final wasOnline = c.online;
        final confirmed = await showDialog<Object>(context: context, barrierDismissible: false, builder: (ctx) => _previewDialog(ctx,
            title: 'Confirm Factory Order', number: _draft?.number ?? 'Assigned when confirmed',
            date: _draft?.createdAt ?? DateTime.now(), location: c.locationName, user: c.userName,
            items: List.of(_items), remarks: _remarks.text.trim(), confirm: true));
        if (!mounted || !c.available || c.online != wasOnline) return;
        if (confirmed == 'qr' && !c.online) {
          final order = await c.prepareQr(uuid: _uuid, items: List.of(_items), remarks: _remarks.text);
          if (!mounted) return;
          // The payload is immutable once a QR has been exposed. Never edit or
          // silently send a new UUID after a possibly successful mobile request.
          setState(() { _clear(); _tab = 1; });
          await _showQr(order);
          return;
        }
        // No direct local confirmation in Offline mode.
        if (confirmed != true || !c.online) return;
      }
      final result = await c.save(uuid: _uuid, items: List.of(_items), remarks: _remarks.text, draft: draft);
      if (!mounted) return;
      setState(() { _clear(); _tab = 1; });
      _notice(draft && result.editable ? '${result.displayNumber} draft saved.' : result.state == 'sent' ? '${result.displayNumber} received by factory.' : '${result.displayNumber} saved locally. ${result.statusLabel}.');
    } catch (error) { _notice(error is StateError ? error.message.toString() : 'Order operation could not finish. Check saved orders before creating another order.'); }
    finally { if (mounted) setState(() => _saving = false); }
  }
  Future<void> _showQr(FactoryOrder order) async {
    if (!mounted || c.online || !c.available || order.state != 'qr_open' || order.qrUrl == null) return;
    final success = await showDialog<bool>(context: context, barrierDismissible: false,
        builder: (_) => QrOrderDialog(order: order));
    if (!mounted || c.online || !c.available) return;
    await c.finishQr(order.uuid, success: success == true);
    _notice(success == true ? '${order.displayNumber} saved. Awaiting server verification.' : 'QR cancelled. No local order saved.');
  }
  Future<void> _updateStatus(FactoryOrder order) async {
    if (_locked || !_canUpdateStatus(order)) return;
    final status = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        final dark = theme.brightness == Brightness.dark;
        final accent = scheme.primary;
        final ink = scheme.onSurface;
        final surface = dark ? const Color(0xFF14251C) : const Color(0xFFCADBDD);
        final inner = dark ? const Color(0xFF203329) : const Color(0xFFE9F1F1);
        final pendingColor = dark ? const Color(0xFFF5C66B) : const Color(0xFF946019);
        final completedColor = dark ? const Color(0xFF6DDB99) : const Color(0xFF087B38);

        Widget statusTile({
          required String value,
          required String title,
          required String subtitle,
          required IconData icon,
          required Color color,
        }) {
          return Material(
            color: inner,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: color.withValues(alpha: .20)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.pop(ctx, value),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: color, size: 25),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text(subtitle, style: TextStyle(color: ink.withValues(alpha: .72), fontSize: 12, height: 1.3)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(Icons.chevron_right_rounded, color: color, size: 22),
                  ],
                ),
              ),
            ),
          );
        }

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          backgroundColor: surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: accent.withValues(alpha: .20)),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(Icons.edit_note_rounded, color: accent, size: 28),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Update Order Status', style: TextStyle(color: ink, fontSize: 19, fontWeight: FontWeight.w900)),
                              const SizedBox(height: 4),
                              Text('${order.displayNumber} • Offline', style: TextStyle(color: ink.withValues(alpha: .70), fontSize: 12)),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(Icons.close_rounded, color: ink),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: inner,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: accent.withValues(alpha: .16)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline_rounded, color: accent, size: 19),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'Local status only. Completed and Cancelled are final offline. The verified factory status takes priority online.',
                              style: TextStyle(color: ink.withValues(alpha: .80), fontSize: 12, height: 1.4),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    statusTile(
                      value: 'pending', title: 'Pending',
                      subtitle: 'Keep this order pending (current status).',
                      icon: Icons.schedule_rounded, color: pendingColor,
                    ),
                    const SizedBox(height: 10),
                    statusTile(
                      value: 'completed', title: 'Completed',
                      subtitle: 'Mark the products as received.',
                      icon: Icons.check_circle_outline_rounded, color: completedColor,
                    ),
                    const SizedBox(height: 10),
                    statusTile(
                      value: 'cancelled', title: 'Cancelled',
                      subtitle: 'Record a local cancellation only.',
                      icon: Icons.cancel_outlined, color: scheme.error,
                    ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        style: _outlineStyle,
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: const Text('Back'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (!mounted || status == null || c.online || _locked) return;
    if (!await _confirm('Update order status?', status == 'cancelled'
        ? 'This records a final local cancellation. It does not cancel an order already sent to the factory.'
        : status == 'completed'
        ? 'Mark this order Completed? This is final offline and does not verify server receipt.'
        : 'Keep this order Pending locally?')) return;
    if (!mounted || c.online || _locked) return;
    setState(() => _saving = true);
    try { await c.updateLocalStatus(order.uuid, status); _notice('Local status updated.'); }
    catch (error) { _notice(error is StateError ? error.message.toString() : 'Status could not be saved.'); }
    finally { if (mounted) setState(() => _saving = false); }
  }
  void _clear() { _items.clear(); _quantity.clear(); _remarks.clear(); _selected = null; _draft = null; _uuid = const Uuid().v4(); _unit = 'LTR'; }
  Future<void> _loadOrder(FactoryOrder order, {required bool repeat}) async {
    if (_locked) return;
    if (repeat && ['pending','sending','verify','qr_unverified'].contains(order.state) &&
        !await _confirm('Repeat an unconfirmed order?', 'This creates a new order number. The original may still be received by the factory. Continue only if you intend a second order.')) return;
    if (!mounted || _locked) return;
    if (!repeat && order.userName != c.userName) { _notice('Only the original user may edit this draft.'); return; }
    if ((_items.isNotEmpty || _remarks.text.isNotEmpty || _selected != null) &&
        !await _confirm('Replace current entry?', 'Unsaved changes in the New Order tab will be discarded.')) return;
    if (!mounted || _locked) return;
    setState(() { _clear(); _items.addAll(order.items); _remarks.text = order.remarks;
    if (!repeat) { _draft = order; _uuid = order.uuid; } _tab = 0; });
  }
  Future<void> _mapProducts(FactoryOrder order) async {
    if (_locked) return;
    final options = c.products.where((p) => p.factoryVerified).toList();
    final missing = {for (final i in order.items) if (!i.product.factoryVerified) i.product.key: i.product};
    final mapping = <String, FactoryProduct>{};
    for (final item in missing.values) {
      if (!mounted) return;
      final selected = await showDialog<FactoryProduct>(context: context, builder: (_) => _ProductPicker(products: options, title: 'Map ${item.name} to factory product'));
      if (selected == null || !mounted) return;
      mapping[item.key] = selected;
    }
    if (!await _confirm('Confirm product mapping?', 'Only confirm if all selected factory products match the original order items.')) return;
    if (!mounted || _locked) return;
    setState(() => _saving = true);
    try { await c.repository.mapProducts(order.uuid, mapping); await c.refresh(); _notice('Factory products mapped. Order remains queued until confirmed by server.'); }
    catch (_) { _notice('Unable to map products. Order remains saved.'); }
    finally { if (mounted) setState(() => _saving = false); }
  }
  Future<void> _cancel(FactoryOrder order) async {
    if (_locked || !await _confirm('Cancel ${order.number}?', 'This only cancels an unsent local order. It cannot cancel an order already received by the factory.')) return;
    if (!mounted || _locked) return;
    setState(() => _saving = true);
    try { await c.cancel(order.uuid); _notice('Order cancelled.'); }
    catch (_) { _notice('Order could not be cancelled. Refresh its status.'); }
    finally { if (mounted) setState(() => _saving = false); }
  }
  Widget _previewDialog(BuildContext ctx, {required String title, required String number,
    required DateTime date, required String location, required String user, required List<FactoryOrderItem> items,
    required String remarks, bool confirm = false, FactoryOrder? order}) => Dialog(
    insetPadding: const EdgeInsets.all(16), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680, maxHeight: 650), child: _panel(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _heading(title, number, Icons.assignment_turned_in_outlined), const SizedBox(height: 16),
      Flexible(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _panel(LayoutBuilder(builder: (context, bounds) => Wrap(spacing: 12, runSpacing: 12, children: [
          for (final meta in <(String, String)>[('Order From', location), ('Order To', 'Factory'), ('Ordered By', user), ('Date', _date(date)), if (order != null) ...[('Status', _displayStatus(order)), ('Submission', order.statusLabel)]])
            SizedBox(width: bounds.maxWidth >= 340 ? (bounds.maxWidth - 12) / 2 : bounds.maxWidth, child: _meta(meta.$1, meta.$2)),
        ])), inner: true), const SizedBox(height: 12),
        _sectionTitle('Order Items', Icons.inventory_2_outlined, trailing: '${items.length} lines'), const SizedBox(height: 8),
        for (final item in items) Padding(padding: const EdgeInsets.only(bottom: 6), child: _panel(Row(children: [
          Expanded(child: Text(item.product.name, style: const TextStyle(fontWeight: FontWeight.w600))),
          const SizedBox(width: 12), Flexible(child: Text('${item.quantity} ${item.unitLabel}', textAlign: TextAlign.end, style: TextStyle(color: _accent, fontWeight: FontWeight.w800))),
        ]), inner: true, padding: const EdgeInsets.all(12))),
        const SizedBox(height: 8), _sectionTitle('Quantity Summary', Icons.straighten_rounded), const SizedBox(height: 8), _summary(items),
        if(remarks.isNotEmpty) ...[const SizedBox(height: 8), _meta('Instructions', remarks)],
        if(order?.error != null) ...[const SizedBox(height: 8), Text(order!.error!, style: TextStyle(color: Theme.of(context).colorScheme.error))],
        if(order != null && order.history.isNotEmpty) ...[const SizedBox(height: 12), const Text('Status history', style: TextStyle(fontWeight: FontWeight.w700)),
          for(final event in order.history.reversed) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${event['state']} • ${event['at']}${event['by'] == null ? '' : ' • ${event['by']}'}', style: const TextStyle(fontSize: 11)))],
      ]))), const SizedBox(height: 12),
      if(confirm) ...[Text(c.online ? (ApiConfig.factoryApiReady ? 'The order is saved locally before direct API submission.' : 'Factory API is disabled. Order will be saved locally.') : 'Offline: scan the Mobile QR, submit the order and confirm Success to add it to history.', style: const TextStyle(fontSize: 12)), const SizedBox(height: 12)],
      Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
        OutlinedButton(style: _outlineStyle, onPressed: () => Navigator.pop(ctx, false), child: Text(confirm ? 'Back to Edit' : 'Close')),
        if (confirm && !c.online) FilledButton.icon(style: _filledStyle, onPressed: () => Navigator.pop(ctx, 'qr'),
            icon: const Icon(Icons.qr_code_rounded, size: 18), label: const Text('Send via Mobile QR')),
        if(confirm && c.online) FilledButton.icon(style: _filledStyle, onPressed: () => Navigator.pop(ctx, true), icon: const Icon(Icons.send_rounded, size: 18), label: const Text('Confirm & Send')),
      ]),
    ]))),
  );
  Widget _newOrder() => ListView(padding: const EdgeInsets.only(bottom: 8), children: [
    _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _sectionTitle('Add Product', Icons.add_box_outlined), const SizedBox(height: 12),
      LayoutBuilder(builder: (context, bounds) {
        final pick = OutlinedButton.icon(style: _outlineStyle.copyWith(backgroundColor: WidgetStatePropertyAll(_inner)),
            onPressed: _locked ? null : _chooseProduct, icon: const Icon(Icons.search_rounded, size: 20),
            label: Align(alignment: Alignment.centerLeft, child: Text(_selected?.name ?? 'Search / select product', maxLines: 1, overflow: TextOverflow.ellipsis)));
        final qty = TextField(controller: _quantity, focusNode: _qtyFocus, enabled: !_locked,
            decoration: _dec('Quantity'), keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')), LengthLimitingTextInputFormatter(11)], onSubmitted: (_) => _add());
        final unit = DropdownButtonFormField<String>(key: ValueKey(_unit), initialValue: _unit, isExpanded: true,
            decoration: _dec('Unit'), items: factoryUnits.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: _locked ? null : (v) { if (v != null) setState(() => _unit = v); });
        final add = FilledButton.icon(style: _filledStyle, onPressed: _locked ? null : _add, icon: const Icon(Icons.add, size: 20), label: const Text('Add Product'));
        final clear = IconButton(tooltip: 'Clear entry', onPressed: _locked ? null : () => setState(() { _selected = null; _quantity.clear(); }), icon: const Icon(Icons.clear));
        return bounds.maxWidth >= 780
            ? Row(children: [Expanded(flex: 3, child: pick), const SizedBox(width: 12), Expanded(child: qty), const SizedBox(width: 12), Expanded(child: unit), const SizedBox(width: 12), add, clear])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [pick, const SizedBox(height: 12),
          if (bounds.maxWidth >= 320) Row(children: [Expanded(child: qty), const SizedBox(width: 12), Expanded(child: unit)])
          else ...[qty, const SizedBox(height: 12), unit],
          const SizedBox(height: 12), Row(children: [Expanded(child: add), clear])]);
      }),
    ])), const SizedBox(height: 12),
    _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _sectionTitle('Order Items', Icons.inventory_2_outlined, trailing: '${_items.length} lines'), const SizedBox(height: 12),
      if (_items.isEmpty) _panel(Center(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
        Icon(Icons.inventory_2_outlined, size: 32, color: _accent.withValues(alpha: .65)), const SizedBox(height: 8),
        const Text('No products added yet.'),
      ]))), inner: true),
      for (var i = 0; i < _items.length; i++) ...[
        _panel(Row(children: [
          Container(width: 32, height: 32, alignment: Alignment.center, decoration: BoxDecoration(color: _accent.withValues(alpha: .10), borderRadius: BorderRadius.circular(9)),
              child: Text('${i + 1}', style: TextStyle(color: _accent, fontWeight: FontWeight.w800))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_items[i].product.name, style: const TextStyle(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(_items[i].product.code, style: TextStyle(fontSize: 11, color: _ink.withValues(alpha: .65))),
          ])), const SizedBox(width: 8),
          Flexible(child: Text('${_items[i].quantity} ${_items[i].unitLabel}', textAlign: TextAlign.end, style: TextStyle(color: _accent, fontWeight: FontWeight.w800))),
          IconButton(tooltip: 'Edit quantity', onPressed: _locked ? null : () => _editItem(i), icon: const Icon(Icons.edit_outlined, size: 19)),
          IconButton(tooltip: 'Remove product', onPressed: _locked ? null : () => setState(() => _items.removeAt(i)), icon: Icon(Icons.delete_outline, size: 19, color: _locked ? null : Theme.of(context).colorScheme.error)),
        ]), inner: true, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
        const SizedBox(height: 7),
      ],
      if (_items.isNotEmpty) ...[const SizedBox(height: 5), _sectionTitle('Quantity Summary', Icons.straighten_rounded), const SizedBox(height: 8), _summary(_items)],
      const SizedBox(height: 12), TextField(controller: _remarks, enabled: !_locked, maxLines: 2, maxLength: 500, decoration: _dec('Instructions (optional)', icon: Icons.notes_rounded)),
      Wrap(alignment: WrapAlignment.end, spacing: 12, runSpacing: 8, children: [
        OutlinedButton.icon(style: _outlineStyle, onPressed: _locked || _items.isEmpty ? null : () => _save(draft: true), icon: const Icon(Icons.save_outlined, size: 19), label: const Text('Save Draft')),
        FilledButton.icon(style: _filledStyle, onPressed: _locked || _items.isEmpty ? null : () => _save(draft: false), icon: const Icon(Icons.send_rounded, size: 19), label: const Text('Send Order')),
      ]),
    ])),
  ]);
  Widget _infoStrip(String message, {bool error = false}) {
    final color = error ? Theme.of(context).colorScheme.error : _accent;
    return Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: _inner, borderRadius: BorderRadius.circular(10), border: Border.all(color: color.withValues(alpha: .18))),
        child: Row(children: [Icon(error ? Icons.error_outline : Icons.info_outline, color: color, size: 18), const SizedBox(width: 9),
          Expanded(child: Text(message, style: TextStyle(color: error ? color : _ink.withValues(alpha: .82), fontSize: 12)))]));
  }
  String _displayStatus(FactoryOrder order) => c.online ? order.statusLabel : order.businessLabel(false);
  // Use the same business status shown on the history card, not the sync state.
  // Keep the explicit Pending check even if an older model is accidentally used.
  bool _canUpdateStatus(FactoryOrder order) => !c.online &&
      _displayStatus(order) == 'Pending' && order.canUpdateLocalStatus;
  Color _statusColor(FactoryOrder o) => switch (_displayStatus(o)) {
    'Completed' || 'Delivered' => const Color(0xFF087B38),
    'Cancelled' => Theme.of(context).colorScheme.error,
    'Draft' => _ink.withValues(alpha: .7),
    _ => const Color(0xFFB7791F),
  };
  bool _matches(FactoryOrder o) {
    final q = _search.text.trim().toLowerCase();
    final d = o.createdAt.toLocal();
    final day = DateTime(d.year,d.month,d.day);
    return (q.isEmpty || o.displayNumber.toLowerCase().contains(q) || o.number.toLowerCase().contains(q) || o.items.any((i)=>i.product.name.toLowerCase().contains(q))) &&
        (_status==null || _displayStatus(o)==_status) && (_product==null || o.items.any((i)=>i.product.name==_product)) &&
        (_range==null || (!day.isBefore(_range!.start) && !day.isAfter(_range!.end)));
  }
  Future<void> _dates() async {
    final range = await showDialog<DateTimeRange>(context:context,builder:(_)=>_DateRangeDialog(initialRange:_range));
    if(mounted&&range!=null) setState(()=>_range=range);
  }
  Widget _historyCard(FactoryOrder o) => _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [
      Container(width: 36, height: 36, decoration: BoxDecoration(color: _accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)), child: Icon(Icons.assignment_outlined, size: 20, color: _accent)),
      const SizedBox(width: 9), Expanded(child: Text(o.displayNumber, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
      const SizedBox(width: 6), Flexible(child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(color: _statusColor(o).withValues(alpha: .12), borderRadius: BorderRadius.circular(8)),
          child: Text(_displayStatus(o), textAlign: TextAlign.center, style: TextStyle(color: _statusColor(o), fontWeight: FontWeight.w800, fontSize: 11)))),
    ]),
    const SizedBox(height: 10), Row(children: [Icon(Icons.calendar_today_outlined, size: 14, color: _ink.withValues(alpha: .65)), const SizedBox(width: 6),
      Expanded(child: Text('${_date(o.createdAt)} • ${o.userName}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: _ink.withValues(alpha: .75))))]),
    const SizedBox(height: 8), Divider(height: 1, color: _accent.withValues(alpha: .18)), const SizedBox(height: 10),
    Text('${o.items.length} product lines', style: TextStyle(fontSize: 12, color: _ink.withValues(alpha: .7))), const SizedBox(height: 5),
    Text(o.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: _accent, fontSize: 18, fontWeight: FontWeight.w800)),
    if (o.state == 'pending' && o.items.any((i) => !i.product.factoryVerified)) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Awaiting factory product mapping', style: TextStyle(fontSize: 11))),
    if (!o.editable) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
        o.state == 'sent' ? 'Last server status • ${o.statusLabel}${!c.online && o.localStatus != null ? ' • Local override' : ''}' :
        o.submissionType == 'qr' ? 'Mobile QR • ${o.statusLabel}' : o.statusLabel,
        style: const TextStyle(fontSize: 11))),
    if (o.error != null) Text(o.error!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 11)),
    const SizedBox(height: 12), Wrap(spacing: 6, runSpacing: 5, alignment: WrapAlignment.end, children: [
      if (o.state == 'pending' && o.items.any((i) => !i.product.factoryVerified) && c.products.any((p) => p.factoryVerified))
        TextButton(onPressed: _locked ? null : () => _mapProducts(o), child: const Text('Map products')),
      if (o.editable) IconButton(tooltip: 'Cancel unsent order', onPressed: _locked ? null : () => _cancel(o), icon: const Icon(Icons.cancel_outlined, size: 19)),
      if (_canUpdateStatus(o)) OutlinedButton.icon(style: _outlineStyle,
          onPressed: _locked ? null : () => _updateStatus(o), icon: const Icon(Icons.edit_note_rounded, size: 18), label: const Text('Update Status')),
      OutlinedButton.icon(style: _outlineStyle, onPressed: _locked ? null : () => _loadOrder(o, repeat: !o.editable), icon: Icon(o.editable ? Icons.edit_outlined : Icons.replay_rounded, size: 17), label: Text(o.editable ? 'Edit' : 'Repeat')),
      FilledButton.icon(style: _filledStyle, onPressed: _locked ? null : () => showDialog<bool>(context: context, builder: (ctx) => _previewDialog(ctx, title: 'Order Details', number: o.displayNumber, date: o.createdAt, location: o.locationName, user: o.userName, items: o.items, remarks: o.remarks, order: o)), icon: const Icon(Icons.description_outlined, size: 17), label: const Text('Details')),
    ]),
  ]));
  Widget _metric(String label, String value, IconData icon, Color color) => _panel(Row(children: [
    Container(width: 40, height: 40, decoration: BoxDecoration(color: color.withValues(alpha: .13), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: color, size: 22)),
    const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: _ink.withValues(alpha: .75))),
      const SizedBox(height: 4), Text(value, style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.w900)),
    ])),
  ]), padding: const EdgeInsets.all(12));
  Widget _history() {
    final all = c.visibleOrders;
    final visible=all.where(_matches).toList();
    final statuses=all.map(_displayStatus).toSet().toList()..sort();
    final products=all.expand((o)=>o.items).map((i)=>i.product.name).toSet().toList()..sort();
    if(_status!=null&&!statuses.contains(_status)) statuses.add(_status!);
    if(_product!=null&&!products.contains(_product)) products.add(_product!);
    return ScrollConfiguration(behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false), child: Scrollbar(controller: _historyScroll, thumbVisibility: true, child: ListView(controller:_historyScroll,padding:const EdgeInsets.only(bottom:8, right: 10),children:[

      _panel(LayoutBuilder(builder:(context,bounds){final width=bounds.maxWidth>=800?(bounds.maxWidth-30)/4:bounds.maxWidth>=420?(bounds.maxWidth-10)/2:bounds.maxWidth;
      return Wrap(spacing:10,runSpacing:10,crossAxisAlignment:WrapCrossAlignment.center,children:[
        SizedBox(width:width,child:OutlinedButton.icon(style: _outlineStyle, onPressed:_dates,icon:const Icon(Icons.calendar_month_outlined),label:Text(_range==null?'All dates':'${_date(_range!.start)} – ${_date(_range!.end)}',overflow:TextOverflow.ellipsis))),
        SizedBox(width:width,child:DropdownButtonFormField<String>(key:ValueKey('status-$_status'),initialValue:_status??'',isExpanded:true,decoration:_dec('Status'),items:[const DropdownMenuItem(value:'',child:Text('All statuses')),...statuses.map((s)=>DropdownMenuItem(value:s,child:Text(s,overflow:TextOverflow.ellipsis)))],onChanged:(v)=>setState(()=>_status=v==''?null:v))),
        SizedBox(width:width,child:DropdownButtonFormField<String>(key:ValueKey('product-$_product'),initialValue:_product??'',isExpanded:true,decoration:_dec('Product'),items:[const DropdownMenuItem(value:'',child:Text('All products')),...products.map((s)=>DropdownMenuItem(value:s,child:Text(s,overflow:TextOverflow.ellipsis)))],onChanged:(v)=>setState(()=>_product=v==''?null:v))),
        TextButton.icon(onPressed:()=>setState((){_search.clear();_status=null;_product=null;_range=null;}),icon:const Icon(Icons.filter_alt_off_outlined),label:const Text('Reset filters')),
      ]);
      })),const SizedBox(height:10),
      _panel(_sectionTitle('Order History', Icons.history_rounded, trailing: '${visible.length} orders'), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)), const SizedBox(height: 10),
      if(visible.isEmpty) _panel(const Padding(padding:EdgeInsets.all(24),child:Center(child:Text('No matching orders.')))),
      LayoutBuilder(builder:(context,bounds){final columns=bounds.maxWidth>=1050?3:bounds.maxWidth>=650?2:1;
      final width=(bounds.maxWidth-(columns-1)*10)/columns;
      return Wrap(spacing:10,runSpacing:10,children:[for(final o in visible) SizedBox(width:width,child:_historyCard(o))]);}),
    ])));
  }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor:Colors.transparent,body:Stack(children:[const LiquidBackground(),SafeArea(child:Padding(padding:const EdgeInsets.fromLTRB(16,12,16,10),child:ListenableBuilder(listenable:c,builder:(context,_){
    if(c.loading) return const Center(child:CircularProgressIndicator());
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[_header(),const SizedBox(height:12),_tabs(),const SizedBox(height:12),
      if(c.refreshing) const LinearProgressIndicator(),
      if(c.error!=null) _infoStrip(c.error!, error: true),
      Expanded(child:_tab==0?_newOrder():_history()),
    ]);
  })))]));
}

class _ProductPicker extends StatefulWidget {
  const _ProductPicker({required this.products, this.title = 'Select Product'}); final List<FactoryProduct> products; final String title;
  @override State<_ProductPicker> createState()=>_ProductPickerState();
}
class _ProductPickerState extends State<_ProductPicker> {
  String query='';
  @override
  Widget build(BuildContext context) {
    final items = widget.products.where((p) => '${p.name} ${p.code}'.toLowerCase().contains(query)).toList();
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final dark = theme.brightness == Brightness.dark;
    return Dialog(insetPadding: const EdgeInsets.all(16), backgroundColor: dark ? const Color(0xFF14251C) : const Color(0xFFCADBDD),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(width: 580, height: 480, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [Container(width: 42, height: 42, decoration: BoxDecoration(color: accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)), child: Icon(Icons.inventory_2_outlined, color: accent)),
            const SizedBox(width: 12), Expanded(child: Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))]),
          const SizedBox(height: 14), TextField(autofocus: true, onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
              decoration: InputDecoration(prefixIcon: Icon(Icons.search, color: accent), hintText: 'Search by product name or code', filled: true,
                  fillColor: dark ? const Color(0xFF203329) : const Color(0xFFE9F1F1), border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)))),
          const SizedBox(height: 10), Text('${items.length} products', style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 12)), const SizedBox(height: 8),
          Expanded(child: items.isEmpty ? const Center(child: Text('No matching products')) : ListView.separated(
              itemCount: items.length, separatorBuilder: (_, i) => const SizedBox(height: 6), itemBuilder: (ctx, i) => Material(
            color: dark ? const Color(0xFF203329) : const Color(0xFFE9F1F1), borderRadius: BorderRadius.circular(12),
            child: ListTile(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: Icon(Icons.local_drink_outlined, color: accent), title: Text(items[i].name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(items[i].code), trailing: Icon(Icons.chevron_right, color: accent), onTap: () => Navigator.pop(context, items[i])),
          ))),
        ]))));
  }

}
class _QuantityDialog extends StatefulWidget {
  const _QuantityDialog({required this.item}); final FactoryOrderItem item;
  @override State<_QuantityDialog> createState()=>_QuantityDialogState();
}
class _QuantityDialogState extends State<_QuantityDialog> {
  late final TextEditingController qty=TextEditingController(text:widget.item.quantity);
  String? error;
  void save(){final milli=parseFactoryQuantity(qty.text,widget.item.unit);if(milli==null){setState(()=>error='Enter a valid positive quantity.');return;}Navigator.pop(context,milli);}
  @override void dispose(){qty.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)), icon: Icon(Icons.edit_outlined, color: Theme.of(context).colorScheme.primary), title:Text(widget.item.product.name),content:TextField(controller:qty,autofocus:true,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Quantity (${widget.item.unitLabel})',errorText:error, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),onSubmitted:(_)=>save()),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:save,child:const Text('Update'))]);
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
      backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF14251C) : const Color(0xFFCADBDD),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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

