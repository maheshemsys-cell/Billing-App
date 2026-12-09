import '../bills/bill_master_repository.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' as d;
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart' as db;
import 'dart:ui';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../core/theme/app_colors.dart';
import '../../models/pos_product.dart';
import '../../models/pos_bill.dart';
import '../../core/widgets/glass_card.dart';
import '../../core/widgets/liquid_background.dart';
import '../bills/bill_repository.dart';
import '../bills/bill_live_view.dart';
import '../products/product_repository.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/print_queue_service.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/sync/sync_service.dart';

class POSHomeScreen extends StatefulWidget {
  const POSHomeScreen({
    super.key,
    required this.userName,
    required this.onOpenSettings,
    this.modeButtonBuilder,
    this.isActive,
    this.onOrderEntryChanged,
  });

  final String userName;
  final void Function({Future<void> Function()? onManageTables}) onOpenSettings;
  final WidgetBuilder? modeButtonBuilder;
  final bool Function()? isActive;
  final ValueChanged<bool>? onOrderEntryChanged;

  @override
  State<POSHomeScreen> createState() => _POSHomeScreenState();
}

class _OrderLine {
  _OrderLine(this.product, this.qty, this.taste, this.kotNo);
  final POSProduct product;
  int qty;
  bool quantityDraftInvalid = false;
  final String taste;
  final int kotNo;
  _OrderLine copy() => _OrderLine(product, qty, taste, kotNo);
  double get amount => product.price * qty;
}

class _TableOrder {
  _TableOrder({required this.lines, required this.inTime, required this.kotNo,
    required this.customer, required this.payment,
    required this.gst, required this.remarks, this.cashAmount, this.onlineAmount, this.manualOutTime, this.invoiceReserved = false});
  final List<_OrderLine> lines;
  final DateTime inTime;
  final int kotNo;
  final String customer, payment, remarks;
  final double gst;
  final double? cashAmount, onlineAmount;
  final DateTime? manualOutTime;
  final bool invoiceReserved;
  _TableOrder copy() => _TableOrder(lines: lines.map((e) => e.copy()).toList(),
      inTime: inTime, kotNo: kotNo, customer: customer, payment: payment,
      gst: gst, remarks: remarks,
      cashAmount: cashAmount, onlineAmount: onlineAmount, manualOutTime: manualOutTime, invoiceReserved: invoiceReserved);
  _TableOrder withInvoice(int number) => _TableOrder(
      lines: lines.map((l) => _OrderLine(l.product, l.qty, l.taste, number)).toList(),
      inTime: inTime, kotNo: number, customer: customer, payment: payment,
      gst: gst, remarks: remarks, cashAmount: cashAmount,
      onlineAmount: onlineAmount, manualOutTime: manualOutTime, invoiceReserved: true);
}

class _POSHomeScreenState extends State<POSHomeScreen> {
  static const List<String> _tasteOptions = POSBill.tasteOptions;

  final _paymentMaster = BillMasterRepository.instance;
  static const bool _showSplitPayment = false;
  int? _selectedPaymentId;
  bool? _paymentWasOnline;
  int? get _currentPaymentId {
    final id=_selectedPaymentId;
    if(id!=null) return _paymentMaster.payments[id]==_payment ? id : null;
    return _paymentMaster.paymentId(_payment);
  }
  void _paymentMasterChanged() { if(mounted) setState(() {}); }
  void _paymentModeChanged() {
    final online=AppModeService.instance.isOnline;
    if(mounted && !_sessionLocked && !AppModeService.instance.isSwitching && _paymentWasOnline!=online) {
      _paymentWasOnline=online;
      unawaited(_paymentMaster.load(refresh:online));
    }
  }
  String _restoredPayment(String value) {
    final id=_paymentMaster.paymentId(value);
    if(id!=null) return _paymentMaster.payments[id]!;
    // Do not silently turn old Online/Cash, Online or Credit Card into another mode.
    return value;
  }

  final List<String> _tables = [];
  final _db = db.AppDatabase.businessDatabase;
  bool get _sessionLocked =>
      !db.AppDatabase.hasActiveLocation ||
          db.AppDatabase.isSwitchingLocation ||
          !identical(_db, db.AppDatabase.businessDatabase) ||
          AuthService.isLoggingOut ||
          AppModeService.instance.isSwitching ||
          SyncService.instance.isDrainingForLogout;
  final Map<String, int> _tableIds = {};
  bool _ready = false;
  String? _loadError;
  String? _billUuid;

  Future<void> _loadLocal() async {
    if (_sessionLocked) return;
    try {
      await _db.initialize();
      final tables = await (_db.select(_db.restaurantTables)
        ..orderBy([(t) => d.OrderingTerm.asc(t.sortOrder), (t) => d.OrderingTerm.asc(t.id)])).get();
      final orders = await _db.select(_db.kotOrders).get();
      final items = await (_db.select(_db.kotItems)..orderBy([(t) => d.OrderingTerm.asc(t.id)])).get();
      final products = await _db.select(_db.products).get();
      final productMap = {for (final p in products) p.id: p};
      final restored = <String, _TableOrder>{};
      for (final order in orders) {
        final table = tables.firstWhere((t) => t.id == order.tableId);
        final raw = await _db.getSetting('kot_meta_${order.uuid}');
        final meta = raw == null ? <String, dynamic>{} : jsonDecode(raw) as Map<String, dynamic>;
        final details = (meta['lines'] as List?) ?? [];
        final rows = items.where((i) => i.kotId == order.id).toList();
        final lines = <_OrderLine>[];
        for (var n = 0; n < rows.length; n++) {
          final row = rows[n];
          final detail = n < details.length && details[n] is Map
              ? Map<String, dynamic>.from(details[n] as Map)
              : <String, dynamic>{};
          final local = productMap[row.productId];
          final savedUuid = detail['uuid']?.toString() ?? '';
          final savedServerId = int.tryParse(detail['serverId']?.toString() ?? '');
          final savedItemNo = detail['itemNo']?.toString() ?? '';
          final matches = local != null &&
              (savedUuid.isEmpty || savedUuid == local.uuid) &&
              (savedServerId == null || local.serverId == null || savedServerId == local.serverId);
          final product = POSProduct(
            id: row.productId,
            name: row.productName,
            price: row.price,
            uuid: savedUuid.isNotEmpty ? savedUuid : (matches ? local!.uuid : ''),
            serverId: savedServerId ?? (matches ? local!.serverId : null),
            itemNo: savedItemNo.isNotEmpty ? savedItemNo : (matches ? local!.itemNo ?? '' : ''),
          );
          lines.add(_OrderLine(product, row.quantity,
              detail['taste']?.toString() ?? 'regular',
              int.tryParse(detail['kotNo']?.toString() ?? '') ?? order.kotNumber));
        }
        restored[table.name] = _TableOrder(
            lines: lines,
            inTime: order.createdAt, kotNo: order.kotNumber, customer: order.customer,
            payment: order.payment, gst: order.taxRate,
            remarks: meta['remarks'] as String? ?? '',
            cashAmount: (meta['cashAmount'] as num?)?.toDouble(),
            onlineAmount: (meta['onlineAmount'] as num?)?.toDouble(),
            manualOutTime: DateTime.tryParse(meta['manualOutTime']?.toString() ?? ''),
            invoiceReserved: meta['invoiceReserved'] == true);
      }
      final next = int.tryParse(await _db.getSetting('next_kot_number') ?? '') ?? 1;
      final invoice = await BillRepository.instance.getNextInvoiceNumber();
      if (!mounted || _sessionLocked) return;
      setState(() {
        _tables..clear()..addAll(tables.map((t) => t.name));
        _tableIds..clear()..addEntries(tables.map((t) => MapEntry(t.name, t.id)));
        _saved..clear()..addAll(restored);
        _nextKot = next; _invoiceNo = invoice; _ready = true; _loadError = null;
      });
    } catch (_) {
      if (mounted) setState(() => _loadError = 'Unable to load local tables.');
    }
  }

  Future<void> _deleteKot(int tableId) async {
    final order = await (_db.select(_db.kotOrders)..where((t) => t.tableId.equals(tableId))).getSingleOrNull();
    if (order == null) return;
    await (_db.delete(_db.kotItems)..where((t) => t.kotId.equals(order.id))).go();
    await (_db.delete(_db.kotOrders)..where((t) => t.id.equals(order.id))).go();
    await (_db.delete(_db.appSettings)..where((t) => t.key.equals('kot_meta_${order.uuid}'))).go();
  }

  Future<void> _writeKot(String table, _TableOrder order) async {
    final tableId = _tableIds[table]!;
    await _deleteKot(tableId);
    final uuid = const Uuid().v4();
    final id = await _db.into(_db.kotOrders).insert(db.KotOrdersCompanion.insert(
        uuid: uuid, kotNumber: order.kotNo, tableId: tableId,
        customer: d.Value(order.customer), payment: d.Value(order.payment),
        taxRate: d.Value(order.gst),
        createdAt: d.Value(order.inTime)));
    for (final line in order.lines) {
      await _db.into(_db.kotItems).insert(db.KotItemsCompanion.insert(
          kotId: id, productId: line.product.id, productName: line.product.name,
          price: line.product.price, quantity: line.qty));
    }
    await _db.saveSetting('kot_meta_$uuid', jsonEncode({'remarks': order.remarks, 'invoiceReserved': order.invoiceReserved,
      'cashAmount': order.cashAmount, 'onlineAmount': order.onlineAmount,
      'manualOutTime': order.manualOutTime?.toIso8601String(),
      'lines': [for (final line in order.lines) {'taste': line.taste, 'kotNo': line.kotNo,
        'itemNo': line.product.itemNo, 'serverId': line.product.serverId,
        'uuid': line.product.uuid}]}));
    final oldCounter = int.tryParse(await _db.getSetting('next_kot_number') ?? '') ?? 1;
    if (order.kotNo >= oldCounter) await _db.saveSetting('next_kot_number', '${order.kotNo + 1}');
  }

  final Map<String, _TableOrder> _saved = {};
  final _code = TextEditingController();
  final _search = TextEditingController();
  final _qty = TextEditingController(text: '1');
  final _customer = TextEditingController();
  final _codeFocus = FocusNode();
  final _qtyFocus = FocusNode();
  final _searchFocus = FocusNode();
  final _customerFocus = FocusNode();
  final _tasteFocus = FocusNode();
  final _paymentFocus = FocusNode();
  final _gstFocus = FocusNode();
  Timer? _clock;
  DateTime _now = DateTime.now();
  DateTime _inTime = DateTime.now();
  DateTime _outTime = DateTime.now();
  bool _manualOutTime = false;
  bool _showTables = true;
  bool _billing = false;
  String _table = '0';
  String _taste = 'regular';
  String _payment = '';
  double _gst = 5;
  double? _cashAmount, _onlineAmount;
  bool _splitDialogOpen = false;
  int _paymentFieldRevision = 0;
  int _nextKot = 1;
  int _kotNo = 1;
  int _invoiceNo = 1042;
  POSProduct? _chosen;
  List<_OrderLine> _lines = [];
  _TableOrder? _original;

  List<POSProduct> get _products => ProductRepository.instance.all;
  double get _subtotal => _lines.fold(0.0, (s, l) => s + l.amount);
  double get _gstAmount => _subtotal * _gst / 100;
  // Round the payable amount once to the displayed currency precision.
  double get _total => double.parse((_subtotal + _gstAmount).toStringAsFixed(2));
  int get _totalQty => _lines.fold(0, (s, l) => s + l.qty);
  // Display local time in 12-hour format, including AM/PM.
  String _time(DateTime d) {
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final period = d.hour < 12 ? 'AM' : 'PM';
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(hour)}:${two(d.minute)}:${two(d.second)} $period';
  }
  String _date(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  // Local KOT/table duration only. Never use this to build the bill API date.
  String _orderElapsed(DateTime startedAt) {
    final elapsed = _now.difference(startedAt);
    final minutes = elapsed.isNegative ? 0 : elapsed.inMinutes;
    final hours = minutes ~/ 60;
    final remainder = minutes % 60;
    return hours == 0 ? '${remainder}m' : '${hours}h ${remainder}m';
  }

  @override
  void initState() {
    super.initState();
    _loadLocal();
    _paymentWasOnline=AppModeService.instance.isOnline;
    _paymentMaster.addListener(_paymentMasterChanged);
    AppModeService.instance.addListener(_paymentModeChanged);
    unawaited(_paymentMaster.load(refresh:AppModeService.instance.isOnline));
    ProductRepository.instance.addListener(_productsChanged);
    HardwareKeyboard.instance.addHandler(_globalBillingShortcuts);
    FocusManager.instance.addEarlyKeyEventHandler(_entryNavigation);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }
  void _productsChanged() { if (mounted) setState(() {}); }
  @override
  void dispose() {
    _clock?.cancel();
    _paymentMaster.removeListener(_paymentMasterChanged);
    AppModeService.instance.removeListener(_paymentModeChanged);
    ProductRepository.instance.removeListener(_productsChanged);
    HardwareKeyboard.instance.removeHandler(_globalBillingShortcuts);
    FocusManager.instance.removeEarlyKeyEventHandler(_entryNavigation);
    for (final c in [_code, _search, _qty, _customer]) { c.dispose(); }
    for (final f in [
      _codeFocus, _searchFocus, _tasteFocus, _qtyFocus, _paymentFocus,
      _customerFocus, _gstFocus,
    ]) { f.dispose(); }
    super.dispose();
  }

  void _notice(String message) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _open(String table) {
    if (!_ready || _billing || _sessionLocked) return;
    _billUuid = null;
    if (_paymentMaster.payments.isEmpty) unawaited(_paymentMaster.load(refresh:AppModeService.instance.isOnline));
    final saved = _saved[table];
    setState(() {
      _table = table;
      _original = saved?.copy();
      _lines = saved?.lines.map((l) => l.copy()).toList() ?? [];
      _inTime = saved?.inTime ?? DateTime.now();
      _outTime = saved?.manualOutTime ?? DateTime.now();
      _manualOutTime = saved?.manualOutTime != null;
      _kotNo = saved?.kotNo ?? _nextKot;
      _customer.text = saved?.customer.trim().toLowerCase() == 'guest' ? '' : (saved?.customer ?? '');
      _gst = saved?.gst ?? 5;
      _cashAmount = saved?.cashAmount;
      _onlineAmount = saved?.onlineAmount;
      _payment = _restoredPayment(saved?.payment ?? '');
      _selectedPaymentId = _paymentMaster.paymentId(_payment);
      _code.clear(); _search.clear(); _qty.text = '1';
      _chosen = null; _taste = 'regular'; _showTables = false;
    });
    widget.onOrderEntryChanged?.call(true);
    // The order screen starts with Item Code focused for keyboard-only use.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_showTables) _codeFocus.requestFocus();
    });
  }

  _TableOrder _snapshot() => _TableOrder(
      lines: _lines.map((e) => e.copy()).toList(), inTime: _inTime,
      kotNo: _kotNo, customer: _customer.text.trim(), payment: _payment,
      gst: _gst, remarks: _original?.remarks ?? '',
      cashAmount: _payment == POSBill.mixedPayment ? _cashAmount : null,
      onlineAmount: _payment == POSBill.mixedPayment ? _onlineAmount : null,
      manualOutTime: _manualOutTime ? _outTime : null,
      invoiceReserved: _original?.invoiceReserved ?? false);


  bool _checkQuantityDrafts() {
    if (_lines.any((line) => line.quantityDraftInvalid)) {
      _notice('Enter a valid quantity before continuing.');
      return false;
    }
    return true;
  }

  List<Map<String, dynamic>> _kitchenChanges(List<_OrderLine> previous, List<_OrderLine> current) {
    final changes = <String, Map<String, dynamic>>{};
    void add(_OrderLine line, int sign) {
      final key = jsonEncode([line.product.id, line.taste]);
      final item = changes.putIfAbsent(key, () => {'name': line.product.name, 'taste': line.taste, 'qty': 0});
      item['qty'] = (item['qty'] as int) + sign * line.qty;
    }
    for (final line in previous) { add(line, -1); }
    for (final line in current) { add(line, 1); }
    return changes.values.where((item) => item['qty'] != 0).toList();
  }

  // A saved, unchanged kitchen order is reprinted only from Print Manager.
  // Compare against the persisted snapshot using the same item/taste/quantity
  // delta as the kitchen ticket, independent of the actual print status.
  bool get _showKotCheck {
    final saved = _original;
    return saved == null || _kitchenChanges(saved.lines, _lines).isNotEmpty;
  }

  Future<void> _saveAndReturn() async {
    if (_showTables || _billing || _sessionLocked || !_showKotCheck ||
        !_checkQuantityDrafts()) return;

    // KOT Check requires at least one item.
    if (_lines.isEmpty) {
      _notice('Please add at least one item before KOT Check.');
      _codeFocus.requestFocus();
      return;
    }

    var snapshot = _snapshot();
    setState(() => _billing = true);
    try {
      await _db.transaction(() async {
        if (_original == null) {
          snapshot = snapshot.withInvoice(await BillRepository.instance.reserveInvoiceNumber(_db));
        }
        await _writeKot(_table, snapshot);
        final previous = _original?.lines ?? <_OrderLine>[];
        final changes = _kitchenChanges(previous, snapshot.lines);
        await PrintQueueService.instance.enqueueKitchen(_db, number: snapshot.kotNo, table: _table,
            title: previous.isEmpty ? 'NEW KOT' : 'KOT UPDATE (+ / - QTY)', items: changes);
      });
      unawaited(PrintQueueService.instance.dispatchKitchen(_db));
      if (!mounted) return;
      setState(() {
        _saved[_table] = snapshot;
        _kotNo = snapshot.kotNo;
        if (_kotNo >= _nextKot) _nextKot = _kotNo + 1;
        _showTables = true;
      });
      widget.onOrderEntryChanged?.call(false);
      FocusManager.instance.primaryFocus?.unfocus();
      _notice('KOT saved successfully for $_table');
    } catch (_) {
      if (mounted) _notice('Unable to save KOT. Order retained.');
    } finally { if (mounted) setState(() => _billing = false); }
  }


  void _returnToTables() {
    if (_showTables || _billing || _sessionLocked) return;
    // Editing is isolated from the saved order until Return/KOT Check.
    setState(() => _showTables = true);
    widget.onOrderEntryChanged?.call(false);
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _chooseCode() {
    if (_sessionLocked || _billing || _showTables) return;

    final itemNo = _code.text.trim();

    setState(() {
      _chosen = null;
      _search.clear();
    });

    if (_products.isEmpty) {
      _notice(
        'No products available. Please switch to Online Mode '
            'and download the latest products.',
      );
      return;
    }

    if (itemNo.isEmpty) {
      _notice('Please enter an item code.');
      _codeFocus.requestFocus();
      return;
    }

    final matches = _products.where(
          (product) =>
      product.itemNo.trim().toLowerCase() ==
          itemNo.toLowerCase(),
    ).toList();

    if (matches.length != 1) {
      _notice(matches.isEmpty
          ? 'Item code $itemNo not found.'
          : 'Duplicate item code found: $itemNo');

      _codeFocus.requestFocus();
      return;
    }

    final product = matches.single;

    setState(() {
      _chosen = product;
      _code.text = product.itemNo;
      _search.text = product.name;
    });

    _qtyFocus.requestFocus();

    _qty.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _qty.text.length,
    );
  }

  void _addItem() {
    if (_sessionLocked || _billing) return;
    if (_chosen == null) {
      _chooseCode();
      if (_chosen == null) return;
    }
    final amount = int.tryParse(_qty.text.trim()) ?? 0;
    if (amount <= 0) { _notice('Quantity must be greater than zero.'); _qtyFocus.requestFocus(); return; }
    setState(() {
      final existing = _lines.where((l) => l.product.id == _chosen!.id && l.taste == _taste).toList();
      if (existing.isNotEmpty) { existing.first.qty += amount; }
      else { _lines.add(_OrderLine(_chosen!, amount, _taste, _kotNo)); }
      _code.clear(); _search.clear(); _qty.text = '1'; _chosen = null; _taste = 'regular';
    });
    _codeFocus.requestFocus();
  }

  Future<void> _itemPicker() async {
    if (!mounted ||
        _showTables ||
        _billing ||
        !_ready ||
        _sessionLocked ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    if (_products.isEmpty) {
      _notice(
        'No products available. Please download '
            'the latest product list in Online Mode.',
      );
      return;
    }

    final currentTable = _table;

    final selected = await _searchDialog<POSProduct>(
      title: 'Select an item',
      icon: Icons.restaurant_menu,
      hint: 'Search by Item No or Name',
      results: (query) {
        final matches = _products.where((product) {
          return product.name.toLowerCase().contains(query) ||
              product.itemNo.toLowerCase().contains(query);
        }).toList();

        matches.sort((a, b) {
          final aExact = a.itemNo.toLowerCase() == query;
          final bExact = b.itemNo.toLowerCase() == query;

          if (aExact != bExact) {
            return aExact ? -1 : 1;
          }

          return 0;
        });

        return matches;
      },
      row: (product, select) {
        return ListTile(
          leading: _dialogBadge(
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(product.displayItemNo),
            ),
          ),
          title: Text(product.name),
          trailing: Text(
            '₹${product.price.toStringAsFixed(2)}',
            style: const TextStyle(
              fontWeight: FontWeight.w700,
            ),
          ),
          onTap: select,
        );
      },
    );

    if (selected == null ||
        !mounted ||
        _sessionLocked ||
        _billing ||
        _showTables ||
        _table != currentTable) {
      return;
    }

    final matches = _products.where(
          (product) => product.id == selected.id,
    ).toList();

    if (matches.length != 1) {
      _notice('Selected product is no longer available.');
      return;
    }

    final product = matches.single;

    setState(() {
      _chosen = product;
      _code.text = product.itemNo;
      _search.text = product.name;
    });

    _qtyFocus.requestFocus();

    _qty.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _qty.text.length,
    );
  }

  Future<void> _shift() async {
    if (!mounted || _showTables || _billing || !_ready || _sessionLocked ||
        ModalRoute.of(context)?.isCurrent != true) return;
    if (!_checkQuantityDrafts()) return;
    if (_lines.isEmpty) { _notice('Add items before shifting a table.'); return; }
    final destinations = _tables.where((t) => t != _table).toList();
    final dest = await _searchDialog<String>(
      title: 'Shift order from $_table', icon: Icons.swap_horiz_rounded,
      hint: 'Find destination table',
      results: (query) => destinations.where((t) => t.toLowerCase().contains(query)).toList(),
      row: (table, select) {
        final busy = _saved.containsKey(table);
        return ListTile(
          leading: _dialogBadge(Icon(busy ? Icons.schedule : Icons.table_restaurant_outlined)),
          title: Text(table), subtitle: Text(busy ? 'Busy • merge orders' : 'Available'),
          trailing: const Icon(Icons.chevron_right), onTap: select,
        );
      },
    );
    if (dest == null || !mounted || _sessionLocked) return;
    if (_saved.containsKey(dest)) {
      final merge = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.merge_rounded),
        title: Text('Merge into $dest?'),
        content: Text('Table $dest already has an order. Add the items from $_table to that order?'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Merge'))],
      ));
      if (merge != true || !mounted || _sessionLocked) return;
    }
    var current = _snapshot();
    final old = _saved[dest];
    var merged = old == null ? current : _TableOrder(
        lines: [...old.lines.map((l) => l.copy()), ...current.lines.map((l) => l.copy())],
        inTime: old.inTime, kotNo: old.kotNo, customer: old.customer.isNotEmpty ? old.customer : current.customer,
        payment: old.payment, gst: old.gst, remarks: old.remarks,
        invoiceReserved: old.invoiceReserved);
    setState(() => _billing = true);
    try {
      await _db.transaction(() async {
        // New, unsaved source shifted into an empty table reserves its first invoice.
        if (_original == null && old == null) {
          current = current.withInvoice(await BillRepository.instance.reserveInvoiceNumber(_db));
          merged = current;
        }
        await _writeKot(dest, merged);
        await _deleteKot(_tableIds[_table]!);
        final changes = _kitchenChanges(_original?.lines ?? <_OrderLine>[], current.lines);
        await PrintQueueService.instance.enqueueKitchen(_db, number: merged.kotNo, table: dest,
            title: old == null ? 'TABLE TRANSFER' : 'TABLE MERGE', items: changes,
            note: 'From $_table to $dest; existing items are transferred, not a new order.',
            relatedKotNumbers: [if (_original != null || old == null) current.kotNo, merged.kotNo]);
      });
    } catch (_) {
      if (mounted) { setState(() => _billing = false); _notice('Unable to shift order.'); }
      return;
    }
    if (!mounted) return;
    setState(() {
      _billing = false;
      _saved[dest] = merged;
      _saved.remove(_table);
      if (merged.kotNo >= _nextKot) _nextKot = merged.kotNo + 1;
      _table = dest;
      final shifted = _saved[dest]!;
      _lines = shifted.lines.map((l) => l.copy()).toList();
      _original = shifted.copy();
      _inTime = shifted.inTime;
      _outTime = shifted.manualOutTime ?? DateTime.now();
      _manualOutTime = shifted.manualOutTime != null;
      _kotNo = shifted.kotNo;
      _customer.text = shifted.customer.trim().toLowerCase() == 'guest' ? '' : shifted.customer;
      _payment = _restoredPayment(shifted.payment);
      _selectedPaymentId = _paymentMaster.paymentId(_payment);
      _cashAmount = shifted.cashAmount;
      _onlineAmount = shifted.onlineAmount;
      _gst = shifted.gst;
      _showTables = false;
    });
    _notice('Order shifted to $dest');
    unawaited(PrintQueueService.instance.dispatchKitchen(_db));
  }

  int get _totalPaise => (_total * 100).round();

  bool get _validSplit {
    final cash = _cashAmount;
    final online = _onlineAmount;
    return cash != null && online != null && cash.isFinite && online.isFinite &&
        cash > 0 && online > 0 &&
        (cash * 100).round() + (online * 100).round() == _totalPaise;
  }

  Future<bool> _editSplitPayment() async {
    if (_splitDialogOpen || _sessionLocked || _showTables) return false;
    if (_totalPaise < 2) {
      _notice('Add items before selecting Online/Cash.');
      return false;
    }
    final totalPaise = _totalPaise;
    final table = _table;
    _splitDialogOpen = true;
    try {
      final result = await showDialog<({double cash, double online})>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => _SplitPaymentDialog(
          totalPaise: totalPaise,
          cashAmount: _cashAmount,
          onlineAmount: _onlineAmount,
        ),
      );
      if (!mounted || _sessionLocked || _showTables || _table != table ||
          result == null || _totalPaise != totalPaise) return false;
      setState(() {
        _payment = POSBill.mixedPayment;
        _cashAmount = result.cash;
        _onlineAmount = result.online;
      });
      return true;
    } finally {
      _splitDialogOpen = false;
    }
  }

  Future<void> _selectPayment(String? value) async {
    if (value == null || _billing || _sessionLocked) return;
    if (value == POSBill.mixedPayment) {
      // The dropdown commits its own state before the dialog opens. Rebuild
      // it after cancellation so it shows the actual payment selection.
      await _editSplitPayment();
      if (!mounted || _showTables) return;
      setState(() => _paymentFieldRevision++);
    } else {
      setState(() {
        _payment = value;
        _cashAmount = null;
        _onlineAmount = null;
      });
    }
    if (mounted && !_showTables) _focusAfterDropdown(_customerFocus);
  }

  Future<void> _pickOrderTime({required bool isIn}) async {
    if (_billing || _sessionLocked || _showTables) return;
    final original = isIn ? _inTime : (_manualOutTime ? _outTime : DateTime.now());
    final table = _table;
    final chosen = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(original),
      helpText: isIn ? 'Select In Time' : 'Select Out Time',
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: false),
        child: child!,
      ),
    );
    if (!mounted || chosen == null || _sessionLocked || _showTables ||
        _table != table || _billing) return;
    // An out-time earlier on the clock than in-time is the next day.
    final base = isIn ? original : _inTime;
    var candidate = DateTime(base.year, base.month, base.day, chosen.hour, chosen.minute);
    if (!isIn && candidate.isBefore(_inTime)) {
      // Choosing the same displayed minute must not shift the date by a day.
      if (chosen.hour == _inTime.hour && chosen.minute == _inTime.minute) {
        candidate = _inTime;
      } else {
        candidate = DateTime(base.year, base.month, base.day + 1, chosen.hour, chosen.minute);
      }
    }
    if (isIn && candidate.isAfter(_manualOutTime ? _outTime : DateTime.now())) {
      _notice('In time cannot be after out time. Change out time first.');
      return;
    }
    setState(() {
      if (isIn) { _inTime = candidate; }
      else { _outTime = candidate; _manualOutTime = true; }
    });
  }

  Widget _editableTime({required bool isIn}) {
    final value = isIn ? _inTime : (_manualOutTime ? _outTime : _now);
    return _mouseOnlyButtons(InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _pickOrderTime(isIn: isIn),
      child: _readOnly(_time(value), showTimeIcon: true),
    ));
  }

  Future<void> _bill() async {
    if (_sessionLocked) return;
    if (_showTables || _lines.isEmpty || _billing) { if (!_showTables) _notice('Add an item before billing.'); return; }
    if (_splitDialogOpen || !_checkQuantityDrafts()) return;
    setState(() => _billing = true);
    try {
      if (_currentPaymentId == null || _paymentMaster.payments[_currentPaymentId] == null) {
        _notice('Select a payment mode from the payment master. Refresh online if unavailable.');
        _paymentFocus.requestFocus(); return;
      }
      if (!mounted || _sessionLocked) return;
      if (!_manualOutTime) _outTime = DateTime.now();
      if (_outTime.isBefore(_inTime)) {
        _notice('Out time cannot be before in time.');
        return;
      }
      final bill = POSBill(
        number: _original?.invoiceReserved == true ? _original!.kotNo : _invoiceNo, table: _table,
        uuid: _billUuid ??= const Uuid().v4(),
        customer: _customer.text.trim(),
        payment: _paymentMaster.payments[_currentPaymentId]!, paymentModeId:_currentPaymentId, date: _outTime,
        cashAmount: _payment == POSBill.mixedPayment ? _cashAmount : null,
        onlineAmount: _payment == POSBill.mixedPayment ? _onlineAmount : null,
        inTime: _inTime, outTime: _outTime,
        lines: _lines.map((l) => POSBillLine(l.product, l.qty, itemVariant: l.taste)).toList(),
        subtotal: _subtotal, tax: _gstAmount,
        total: _total, taxRate: _gst / 100,
      );
      final savedBill = await BillRepository.instance.add(bill, tableId: _tableIds[_table]!);
      if (!mounted) return;
      _billUuid = null;
      if (AppModeService.instance.isOnline && !savedBill.isSynced) _notice('Bill saved locally; server confirmation pending or requires review. Check sync status.');
      // Bill is committed before preview, so closing preview cannot lose it.
      setState(() { _saved.remove(_table); _showTables = true; if (savedBill.number >= _invoiceNo) _invoiceNo = savedBill.number + 1; });
      widget.onOrderEntryChanged?.call(false);
      await showDialog<void>(context: context, barrierDismissible: false,
          builder: (_) => BillPreviewDialog(bill: savedBill));
    } catch (error) {
      if (mounted) _notice(error is StateError ? error.message.toString() : 'Unable to complete billing. Check saved bills before retrying.');
    } finally { if (mounted) setState(() => _billing = false); }
  }

  // Runs before focused TextFields, dropdowns, buttons, and focus traversal.
  // Only the visible order-entry route may perform billing actions.
  bool _globalBillingShortcuts(KeyEvent event) {
    if (!mounted || _sessionLocked || widget.isActive?.call() == false || event is! KeyDownEvent) return false;
    if (!HardwareKeyboard.instance.isAltPressed) return false;

    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.keyR &&
        key != LogicalKeyboardKey.keyB) return false;

    // Do not intercept shortcuts on other screens or while a dialog is open.
    if (_showTables || _billing || ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }

    if (key == LogicalKeyboardKey.keyR) {
      // Consume Alt+R without saving when the KOT action is hidden.
      if (_showKotCheck) _saveAndReturn();
    } else {
      _bill();
    }
    return true;
  }


  KeyEventResult _entryNavigation(KeyEvent event) {
    if (!mounted ||
        _sessionLocked ||
        widget.isActive?.call() == false ||
        _showTables ||
        _billing ||
        ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }

    if (event is! KeyDownEvent &&
        event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;

    // ESC works even when no field has focus.
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) {
        _returnToTables();
      }
      return KeyEventResult.handled;
    }

    if (keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        (keyboard.isShiftPressed &&
            key != LogicalKeyboardKey.tab)) {
      return KeyEventResult.ignored;
    }

    // Handle item and shifting shortcuts independently of field focus.
    if (key == LogicalKeyboardKey.f2 || key == LogicalKeyboardKey.f8) {
      if (event is KeyDownEvent) {
        if (key == LogicalKeyboardKey.f2) {
          unawaited(_itemPicker());
        } else {
          unawaited(_shift());
        }
      }
      return KeyEventResult.handled;
    }

    final backwards =
        key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowLeft ||
            (key == LogicalKeyboardKey.tab &&
                keyboard.isShiftPressed);

    final forwards =
        key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.tab;

    // Row quantity fields are mouse-only targets; Tab exits to entry fields.
    if (key == LogicalKeyboardKey.tab &&
        FocusManager.instance.primaryFocus?.debugLabel == 'order-line-quantity') {
      (backwards ? _gstFocus : _codeFocus).requestFocus();
      return KeyEventResult.handled;
    }
    if ((backwards || forwards) &&
        _traverseEntryFields(backwards: backwards)) {
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }


  // Tab/Shift+Tab travel through ONLY the eight order-entry fields.
  // This also wraps from GST to Item Code (and vice versa).
  bool _traverseEntryFields({required bool backwards}) {
    final fields = <FocusNode>[
      _codeFocus, _searchFocus, _tasteFocus, _qtyFocus, _paymentFocus,
      _customerFocus, _gstFocus,
    ];
    final current = FocusManager.instance.primaryFocus;
    final index = fields.indexWhere((field) =>
    current == field || (current?.ancestors.contains(field) ?? false));
    if (index < 0) return false;
    final nextIndex = (index + (backwards ? fields.length - 1 : 1)) % fields.length;
    fields[nextIndex].requestFocus();
    return true;
  }

  // Dropdown selection commits after its popup is dismissed. Defer focus
  // until the dropdown finishes closing, including Enter selection.
  void _focusAfterDropdown(FocusNode target) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_showTables) target.requestFocus();
    });
  }

  // Keep action buttons clickable but exclude them from keyboard traversal.
  Widget _mouseOnlyButtons(Widget child) => Focus(
    skipTraversal: true,
    descendantsAreTraversable: false,
    canRequestFocus: false,
    descendantsAreFocusable: false,
    child: child,
  );

  KeyEventResult _keyboard(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // Alt+R and Alt+B are handled globally, independently of field focus.

    if (_showTables) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.f3) { _codeFocus.requestFocus(); return KeyEventResult.handled; }
    if (key == LogicalKeyboardKey.f4) { _customerFocus.requestFocus(); return KeyEventResult.handled; }
    // Enter and numpad Enter are handled by each input's onSubmitted.
    return KeyEventResult.ignored;
  }

  // Desktop order-entry fields only. No changes to business logic.
  Widget _field(
      String label,
      Widget child, {
        int flex = 1,
      }) {
    final colors = Theme.of(context).colorScheme;

    return Expanded(
      flex: flex,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(
              left: 2,
              bottom: 5,
            ),
            child: Text(
              label,
              style: TextStyle(
                color: colors.onSurface,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }

  Widget _readOnly(String value, {bool showTimeIcon = false}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(
        minHeight: 43,
      ),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [
            Colors.white.withValues(alpha: 0.09),
            Colors.white.withValues(alpha: 0.04),
          ]
              : [
            Colors.white.withValues(alpha: 0.85),
            Colors.white.withValues(alpha: 0.48),
          ],
        ),
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: 0.14)
              : AppColors.primary.withValues(alpha: 0.18),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: dark ? 0.08 : 0.025,
            ),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Tooltip(
        message: value,
        child: Row(children: [
          Expanded(child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          )),
          if (showTimeIcon) ...[
            const SizedBox(width: 6),
            Icon(Icons.schedule_rounded, size: 17, color: colors.primary),
          ],
        ]),
      ),
    );
  }
  InputDecoration _dec(String hint) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;

    final accent = dark
        ? const Color(0xFF6EE7A0)
        : AppColors.primary;

    OutlineInputBorder outline(
        Color color,
        double width,
        ) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: color,
          width: width,
        ),
      );
    }

    final normalBorder = dark
        ? Colors.white.withValues(alpha: 0.15)
        : AppColors.primary.withValues(alpha: 0.20);

    return InputDecoration(
      hintText: hint,

      hintStyle: TextStyle(
        color: colors.onSurfaceVariant.withValues(
          alpha: 0.80,
        ),
        fontSize: 13,
        fontWeight: FontWeight.w400,
      ),

      isDense: true,

      filled: true,

      fillColor: dark
          ? Colors.white.withValues(alpha: 0.07)
          : Colors.white.withValues(alpha: 0.72),

      contentPadding: const EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 12,
      ),

      border: outline(normalBorder, 1),

      enabledBorder: outline(normalBorder, 1),

      focusedBorder: outline(accent, 1.8),

      disabledBorder: outline(
        normalBorder.withValues(alpha: 0.45),
        1,
      ),

      errorBorder: outline(colors.error, 1.2),

      focusedErrorBorder: outline(colors.error, 1.8),
    );
  }



  Widget _desktopOrderPanel(Widget child) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;

    final radius = BorderRadius.circular(24);

    return Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: dark ? 0.28 : 0.12,
            ),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: 20,
            sigmaY: 20,
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(
              14,
              10,
              14,
              12,
            ),
            decoration: BoxDecoration(
              borderRadius: radius,

              color: dark
                  ? const Color(0xFF14251C)
                  : const Color(0xFFCADBDD),

              border: Border.all(
                color: dark
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.75),
                width: 1.2,
              ),
            ),

            child: Theme(
              data: theme.copyWith(
                inputDecorationTheme:
                theme.inputDecorationTheme.copyWith(
                  labelStyle: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),

                textTheme: theme.textTheme.copyWith(
                  bodyLarge: theme.textTheme.bodyLarge
                      ?.copyWith(
                    color: colors.onSurface,
                    fontSize: 14,
                  ),
                  bodyMedium: theme.textTheme.bodyMedium
                      ?.copyWith(
                    color: colors.onSurface,
                    fontSize: 13,
                  ),
                ),
              ),

              child: child,
            ),
          ),
        ),
      ),
    );
  }


  Widget _section(Widget child) => _GlassPanel(child: child);

  Widget _dialogBadge(Widget child) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 42, height: 38, alignment: Alignment.center,
      decoration: BoxDecoration(color: colors.secondaryContainer, borderRadius: BorderRadius.circular(10)),
      child: IconTheme(data: IconThemeData(color: colors.onSecondaryContainer, size: 20),
          child: DefaultTextStyle(style: TextStyle(color: colors.onSecondaryContainer,
              fontWeight: FontWeight.w700), child: child)),
    );
  }

  Widget _listDialog(BuildContext ctx, String title, IconData icon, Widget body) {
    final theme = Theme.of(ctx);
    final colors = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.outlineVariant)),
      child: SizedBox(width: 540, height: 490, child: Column(children: [
        ColoredBox(color: colors.surfaceContainerHigh, child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Row(children: [
            _dialogBadge(Icon(icon)), const SizedBox(width: 12),
            Expanded(child: Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
          ]),
        )),
        const Divider(height: 1),
        Expanded(child: Padding(padding: const EdgeInsets.all(14), child: body)),
      ])),
    );
  }

  Future<T?> _searchDialog<T extends Object>({
    required String title, required IconData icon, required String hint,
    required List<T> Function(String) results,
    required Widget Function(T, VoidCallback) row,
  }) {
    var query = '';
    return showDialog<T>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
      final matches = results(query);
      void select(T value) => Navigator.pop(ctx, value);
      return _listDialog(ctx, title, icon, Column(children: [
        TextField(autofocus: true,
          decoration: InputDecoration(labelText: hint, prefixIcon: const Icon(Icons.search),
              filled: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
          onChanged: (text) => refresh(() => query = text.trim().toLowerCase()),
          onSubmitted: (_) { if (matches.isNotEmpty) select(matches.first); },
        ),
        const SizedBox(height: 10),
        Expanded(child: matches.isEmpty ? const Center(child: Text('No matches'))
            : ListView.separated(key: ValueKey(query), itemCount: matches.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) => row(matches[i], () => select(matches[i])))),
      ]));
    }));
  }

  Future<String?> _tableNameDialog(BuildContext ctx, {String? original}) {
    var value = original ?? '';
    String? error;
    return showDialog<String>(context: ctx, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
      void submit() {
        final name = value.trim();
        if (name.isEmpty || _tables.any((t) => t != original && t.toLowerCase() == name.toLowerCase())) {
          refresh(() => error = 'Enter a unique table name.');
          return;
        }
        Navigator.pop(ctx, name);
      }
      return AlertDialog(
        icon: Icon(original == null ? Icons.add_circle_outline : Icons.edit_outlined),
        title: Text(original == null ? 'Add table' : 'Rename $original'),
        content: TextFormField(initialValue: original, autofocus: true,
            decoration: InputDecoration(labelText: 'Table name', errorText: error, border: const OutlineInputBorder()),
            onChanged: (v) => value = v, onFieldSubmitted: (_) => submit()),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: submit, child: Text(original == null ? 'Add table' : 'Save name'))],
      );
    }));
  }

  Future<void> _manageTables() async {
    if (_sessionLocked || !_ready || _billing) return;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
      final busyCount = _tables.where(_saved.containsKey).length;
      return _listDialog(ctx, 'Manage tables', Icons.table_restaurant_outlined, Column(children: [
        Row(children: [
          Expanded(child: Text('${_tables.length - busyCount} available • $busyCount busy')),
          FilledButton.icon(icon: const Icon(Icons.add), label: const Text('Add table'), onPressed: () async {
            final name = await _tableNameDialog(ctx);
            if (name == null || !mounted || !ctx.mounted || _sessionLocked) return;
            try {
              final id = await _db.into(_db.restaurantTables).insert(db.RestaurantTablesCompanion.insert(
                  name: name, sortOrder: d.Value(_tables.length)));
              if (!mounted || !ctx.mounted || _sessionLocked) return;
              setState(() { _tables.add(name); _tableIds[name] = id; });
            } catch (_) { if (mounted) _notice('Unable to add table.'); return; }
            refresh(() {});
          }),
        ]),
        const SizedBox(height: 10),
        Expanded(child: ListView.separated(itemCount: _tables.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final table = _tables[i];
              final busy = _saved.containsKey(table);
              return ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: _dialogBadge(Icon(busy ? Icons.schedule : Icons.table_restaurant_outlined)),
                title: Text(table), subtitle: Text(busy ? 'Busy • editing locked' : 'Available'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(tooltip: 'Rename $table', icon: const Icon(Icons.edit_outlined), onPressed: busy ? null : () async {
                    final name = await _tableNameDialog(ctx, original: table);
                    if (name == null || !mounted || !ctx.mounted || _sessionLocked) return;
                    try {
                      await (_db.update(_db.restaurantTables)..where((t) => t.id.equals(_tableIds[table]!))).write(db.RestaurantTablesCompanion(name: d.Value(name)));
                    } catch (_) { if (mounted) _notice('Unable to rename table.'); return; }
                    if (!mounted || !ctx.mounted || _sessionLocked) return;
                    setState(() {
                      _tableIds[name] = _tableIds.remove(table)!;
                      _tables[i] = name;
                      if (_table == table) _table = name;
                    });
                    refresh(() {});
                  }),
                  IconButton(tooltip: 'Delete $table', icon: const Icon(Icons.delete_outline), onPressed: busy ? null : () async {
                    final yes = await showDialog<bool>(context: ctx, builder: (confirm) => AlertDialog(
                      icon: Icon(Icons.delete_outline, color: Theme.of(confirm).colorScheme.error),
                      title: Text('Delete $table?'), content: const Text('Remove this table from the table screen?'),
                      actions: [TextButton(onPressed: () => Navigator.pop(confirm), child: const Text('Keep table')),
                        FilledButton(onPressed: () => Navigator.pop(confirm, true), child: const Text('Delete'))],
                    ));
                    if (yes != true || !mounted || !ctx.mounted || _sessionLocked) return;
                    try {
                      await (_db.delete(_db.restaurantTables)..where((t) => t.id.equals(_tableIds[table]!))).go();
                    } catch (_) { if (mounted) _notice('Unable to delete table.'); return; }
                    if (!mounted || !ctx.mounted || _sessionLocked) return;
                    setState(() { _tables.remove(table); _tableIds.remove(table); });
                    refresh(() {});
                  }),
                ]),
              );
            })),
      ]));
    }));
  }

  Widget _tableGrid() {
    final scheme = Theme.of(context).colorScheme;
    final busyCount = _tables.where(_saved.containsKey).length;
    final regular = <String>[];
    final parcel = <String>[];
    final tTables = <String>[];
    for (final table in _tables) {
      final name = table.toUpperCase();
      if (name.startsWith('PR')) {
        parcel.add(table);
      } else if (RegExp(r'^T\d+$').hasMatch(name)) {
        tTables.add(table);
      } else {
        regular.add(table);
      }
    }
    return _GlassPanel(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(spacing: 16, runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('${_tables.length} tables   •   ${_tables.length - busyCount} available   •   $busyCount busy'),
            ]),
        const Divider(),
        Expanded(child: Padding(
          padding: const EdgeInsets.all(6),
          child: LayoutBuilder(builder: (context, bounds) {
            if (_tables.isEmpty) {
              return const Center(child: Text('Add a table in Settings > Manage Tables.'));
            }
            const gap = 10.0;
            const tileWidth = 100.0;
            const tileHeight = 54.0;
            final height = bounds.maxHeight;
            final width = bounds.maxWidth;
            if (height <= 0 || width <= 0) return const SizedBox.shrink();
            // Keep the existing 100 x 54 rectangle and 10 px gaps.
            // Try the original row count first, then find the layout that
            // fits the most readable uniform scale in both dimensions.
            final preferredRows = ((height + gap) / (tileHeight + gap))
                .floor().clamp(1, 11).toInt();

            List<List<String>> split(
                List<String> items, int minimumColumns, int rows) {
              if (items.isEmpty) return [];
              final requiredColumns = (items.length + rows - 1) ~/ rows;
              final count = requiredColumns.clamp(
                  minimumColumns.clamp(1, items.length).toInt(),
                  items.length).toInt();
              final perColumn = (items.length / count).ceil();
              return [for (int i = 0; i < items.length; i += perColumn)
                items.skip(i).take(perColumn).toList()];
            }

            List<List<String>> columnsFor(int rows) => [
              ...split(regular, 2, rows),
              ...split(parcel, 1, rows),
              ...split(tTables, 2, rows),
            ];

            double layoutWidth(List<List<String>> columns) =>
                columns.length * tileWidth + (columns.length - 1) * gap;

            double layoutHeight(List<List<String>> columns) {
              final longest = columns.fold<int>(0,
                      (maxRows, column) => column.length > maxRows
                      ? column.length : maxRows);
              return longest * tileHeight + (longest - 1) * gap;
            }

            double fitScale(List<List<String>> columns) {
              final sx = width / layoutWidth(columns);
              final sy = height / layoutHeight(columns);
              return (sx < sy ? sx : sy).clamp(0.0, 1.0).toDouble();
            }

            var columns = columnsFor(preferredRows);
            var bestScale = fitScale(columns);
            for (var rows = 1; rows <= 11; rows++) {
              final candidate = columnsFor(rows);
              final scale = fitScale(candidate);
              if (scale > bestScale + 0.000001) {
                columns = candidate;
                bestScale = scale;
              }
            }

            final ordered = columns.expand((c) => c).toList();
            // Scale the complete grid uniformly; no horizontal scrollbar,
            // stretched tiles, or clipped columns when the window shrinks.
            return FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: layoutWidth(columns),
                height: layoutHeight(columns),
                child: FocusTraversalGroup(
                  policy: OrderedTraversalPolicy(),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var c = 0; c < columns.length; c++) ...[
                        if (c > 0) const SizedBox(width: gap),
                        SizedBox(width: tileWidth, child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var r = 0; r < columns[c].length; r++) ...[
                              if (r > 0) const SizedBox(height: gap),
                              FocusTraversalOrder(
                                order: NumericFocusOrder(
                                    ordered.indexOf(columns[c][r]).toDouble()),
                                child: _tableTile(columns[c][r], scheme, tileHeight),
                              ),
                            ],
                          ],
                        )),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }),
        )),
      ],
    ));
  }

  Widget _tableTile(String table, ColorScheme scheme, double tileHeight) {
    final order = _saved[table];
    final status = order == null ? Colors.green : Colors.orange;
    final total = order == null ? null : order.lines.fold<double>(0, (sum, line) => sum + line.amount)
        * (1 + order.gst / 100);
    final detail = total == null ? 'Available' : '₹${total.toStringAsFixed(2)}';
    final inTime = order?.inTime.toLocal();
    final elapsed = inTime == null ? null : _orderElapsed(inTime);
    return Tooltip(
      message: inTime == null
          ? 'Table $table • $detail'
          : 'Table $table • Busy • $detail\n'
          'In Time: ${_date(inTime)} ${_time(inTime)}\n'
          'Elapsed: $elapsed',
      child: SizedBox(height: tileHeight, width: double.infinity,
        child: OutlinedButton(
          onPressed: () => _open(table),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: Size.zero,
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: status.withValues(alpha: .09),
            side: BorderSide(color: status.withValues(alpha: .55)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                top: 5,
                left: 2,
                child: Icon(Icons.circle, size: 8, color: status),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(table, style: TextStyle(color: scheme.onSurface,
                            fontWeight: FontWeight.bold, fontSize: 14)),
                        const SizedBox(height: 3),
                        Text(detail, style: TextStyle(fontSize: 11,
                            color: scheme.onSurfaceVariant)),
                        if (elapsed != null) ...[
                          const SizedBox(height: 1),
                          Text('$elapsed elapsed', style: TextStyle(fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _orderGrid({bool embedded = false}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget cell(Widget child, {bool header = false, AlignmentGeometry? alignment}) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Align(
          alignment: alignment ?? Alignment.centerLeft,
          child: header
              ? DefaultTextStyle.merge(
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
            child: child,
          )
              : child,
        ),
      );
    }

    // The table grows for every added item: no internal vertical or
    // horizontal scrolling. The whole order screen can scroll if needed.
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('ORDER ITEMS',
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
            const Spacer(),
            Text('${_lines.length} lines • $_totalQty qty'),
          ],
        ),
        const Divider(),
        if (_lines.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: Text('No items added. Enter item code and press Enter.')),
          )
        else
          Table(
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            columnWidths: const {
              0: FixedColumnWidth(52), // Sr. No. (1, 2, 3...)
              1: FixedColumnWidth(82), // Item Code
              2: FlexColumnWidth(3.5), // Item Name
              3: FixedColumnWidth(92), // Rate
              4: FixedColumnWidth(110), // Qty
              5: FixedColumnWidth(106), // Amount
              6: FlexColumnWidth(2.2), // Taste
              7: FixedColumnWidth(44), // Delete
            },
            children: [
              TableRow(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: .45),
                  border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
                ),
                children: [
                  cell(const Text('Sr. No.'), header: true),
                  cell(const Text('Code'), header: true),
                  cell(const Text('Item'), header: true),
                  cell(const Text('Rate'), header: true),
                  cell(const Text('Qty'), header: true, alignment: Alignment.center),
                  cell(const Text('Amount'), header: true),
                  cell(const Text('Taste'), header: true),
                  cell(const Text(''), header: true),
                ],
              ),
              for (final entry in _lines.asMap().entries)
                TableRow(
                  decoration: BoxDecoration(
                    color: entry.key.isEven
                        ? scheme.surfaceContainerHighest.withValues(alpha: .12)
                        : Colors.transparent,
                    border: Border(
                      bottom: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: .45),
                      ),
                    ),
                  ),
                  children: [
                    cell(Text('${entry.key + 1}')),
                    cell(Tooltip(message: entry.value.product.displayItemNo,
                        child: Text(entry.value.product.displayItemNo,
                            maxLines: 1, overflow: TextOverflow.ellipsis))),
                    cell(Text(entry.value.product.name,
                        maxLines: 2, overflow: TextOverflow.ellipsis)),
                    cell(Text('₹${entry.value.product.price.toStringAsFixed(2)}')),
                    cell(_LineQuantityField(
                      key: ObjectKey(entry.value),
                      quantity: entry.value.qty,
                      decoration: _dec('Qty'),
                      onChanged: (quantity) {
                        if (!mounted || _billing || _sessionLocked || !_lines.contains(entry.value)) return;
                        final line = entry.value;
                        if (line.quantityDraftInvalid == (quantity == null) &&
                            (quantity == null || quantity == line.qty)) return;
                        setState(() {
                          line.quantityDraftInvalid = quantity == null;
                          if (quantity != null) line.qty = quantity;
                        });
                      },
                    ), alignment: Alignment.center),
                    cell(Text('₹${entry.value.amount.toStringAsFixed(2)}')),
                    cell(Text(entry.value.taste,
                        maxLines: 2, overflow: TextOverflow.ellipsis)),
                    cell(
                      _mouseOnlyButtons(IconButton(
                        tooltip: 'Remove item',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () => setState(() => _lines.removeAt(entry.key)),
                      )),
                      alignment: Alignment.center,
                    ),
                  ],
                ),
            ],
          ),
      ],
    );
    return embedded ? content : _section(content);
  }

  Widget _entryScreen() {
    final theme = Theme.of(context);
    // One unified glass workspace; original fields and business logic retained.
    Widget inlineSection(Widget child) => Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: child);
    Widget horizontalFields(Widget content, double minimumWidth) =>
        LayoutBuilder(builder: (context, bounds) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: bounds.maxWidth > minimumWidth ? bounds.maxWidth : minimumWidth,
              child: content),
        ));

    final tableCard = inlineSection(
      horizontalFields(
        Row(
          children: [
            _field(
              'Table No.',
              _readOnly(_table),
            ),

            const SizedBox(width: 10),

            _field(
              'In Time',
              _readOnly(_time(_inTime.toLocal()), showTimeIcon: true),
            ),

            const SizedBox(width: 10),

            _field(
              'Out Time',
              _editableTime(isIn: false),
            ),

            const SizedBox(width: 10),

            _field(
              'Date',
              _readOnly(_date(_manualOutTime ? _outTime : _now)),
            ),
          ],
        ),
        680,
      ),
    );
    final entryCard = inlineSection(horizontalFields(Column(children: [
      Row(children: [
        _field(
          'Item Code',
          FocusTraversalOrder(
            order: const NumericFocusOrder(1.0),
            child: TextField(
              controller: _code,
              focusNode: _codeFocus,
              keyboardType: TextInputType.text,
              onChanged: (_) {
                setState(() {
                  _chosen = null;
                  _search.clear();
                });
              },
              onSubmitted: (_) => _chooseCode(),
              decoration: _dec('Item No'),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _field(
          'Item Search',
          FocusTraversalOrder(
            order: const NumericFocusOrder(2.0),
            child: TextField(
              controller: _search,
              focusNode: _searchFocus,
              onChanged: (value) {
                final query = value.trim().toLowerCase();

                final matches = _products.where(
                      (product) =>
                  query.isNotEmpty &&
                      (product.name.toLowerCase() == query ||
                          product.itemNo.toLowerCase() == query),
                ).toList();

                setState(() {
                  _chosen = matches.length == 1
                      ? matches.single
                      : null;

                  _code.text = _chosen?.itemNo ?? '';
                });
              },
              onSubmitted: (_) {
                if (_chosen != null) {
                  _qtyFocus.requestFocus();
                } else {
                  _itemPicker();
                }
              },
              decoration: _dec('Item No or Name'),
            ),
          ),
          flex: 4,
        ),
        const SizedBox(width: 8),
        _field('Taste / Size', FocusTraversalOrder(
            order: const NumericFocusOrder(3.0),
            child: DropdownButtonFormField<String>(
                key: ValueKey('taste-$_taste'),
                focusNode: _tasteFocus,
                initialValue: _taste,
                isExpanded: true,
                items: _tasteOptions.map((v) => DropdownMenuItem<String>(
                    value: v, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _taste = v);
                  _focusAfterDropdown(_qtyFocus);
                },
                decoration: _dec('Taste')))), const SizedBox(width: 8),
        _field('Qty', FocusTraversalOrder(
            order: const NumericFocusOrder(4.0),
            child: TextField(controller: _qty, focusNode: _qtyFocus,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onSubmitted: (_) => _addItem(), decoration: _dec('Qty')))), const SizedBox(width: 8),
        _mouseOnlyButtons(
          Padding(
            padding: const EdgeInsets.only(top: 19),
            child: FilledButton(
              onPressed: _addItem,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size(76, 42),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                ),
                elevation: 0,
                tapTargetSize:
                MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                'OK',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ]),
    ]), 720));
    final billingCard = inlineSection(horizontalFields(Column(children: [
      Row(children: [
        _field('Payment Mode', FocusTraversalOrder(
            order: const NumericFocusOrder(5.0),
            child: DropdownButtonFormField<int>(
                key: ValueKey('payment-$_currentPaymentId-${_paymentMaster.payments.keys.join(',')}-$_paymentFieldRevision'),
                focusNode: _paymentFocus,
                initialValue: _currentPaymentId,
                isExpanded: true,
                hint: Text(_paymentMaster.loading ? 'Loading modes...' : 'Select payment'),
                items: _paymentMaster.payments.entries.map((e) => DropdownMenuItem<int>(
                    value: e.key, child: Text(e.value, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
                onChanged: _billing || _sessionLocked ? null : (id) {
                  final name=_paymentMaster.payments[id];
                  if(name==null) return;
                  _selectedPaymentId=id;
                  _selectPayment(name);
                },
                decoration: _dec('Payment')))),
        const SizedBox(width: 10),
        _field('Customer (optional)', FocusTraversalOrder(
            order: const NumericFocusOrder(6.0),
            child: TextField(controller: _customer, focusNode: _customerFocus,
                decoration: _dec('Customer name')))),
        const SizedBox(width: 10),
        _field('GST %', FocusTraversalOrder(
            order: const NumericFocusOrder(8.0),
            child: DropdownButtonFormField<double>(
                key: ValueKey('gst-$_gst'),
                focusNode: _gstFocus,
                initialValue: _gst,
                items: [0.0, 5.0, 10.0, 12.0, 18.0].map((v) =>
                    DropdownMenuItem(value: v, child: Text('${v.toStringAsFixed(0)}%'))).toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _gst = v);
                  _focusAfterDropdown(_codeFocus);
                },
                decoration: _dec('GST')))),
      ]),
      const SizedBox(height: 10),
      if (_paymentMaster.error != null || (_paymentMaster.payments.isEmpty && !_paymentMaster.loading))
        Row(children: [Expanded(child: Text(_paymentMaster.error ?? 'No payment modes cached. Connect online to download.', style: TextStyle(color: theme.colorScheme.error, fontSize:12))), TextButton(onPressed: _billing ? null : () => _paymentMaster.load(refresh:true), child: const Text('Refresh'))]),
      if (_showSplitPayment && _payment == POSBill.mixedPayment)
        Row(children: [
          Expanded(child: Text(
            _validSplit
                ? 'Cash ₹${_cashAmount!.toStringAsFixed(2)}  •  Online ₹${_onlineAmount!.toStringAsFixed(2)}'
                : 'Payment total changed — update Cash / Online amounts.',
            style: TextStyle(color: _validSplit ? theme.colorScheme.primary : theme.colorScheme.error),
          )),
          _mouseOnlyButtons(TextButton.icon(
            onPressed: _billing ? null : () async { await _editSplitPayment(); },
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit Payment'),
          )),
        ]),
      Align(
        alignment: Alignment.centerRight,
        child: Wrap(spacing: 18, runSpacing: 5, alignment: WrapAlignment.end, children: [
          Text('Subtotal ₹${_subtotal.toStringAsFixed(2)}'),
          Text('GST ₹${_gstAmount.toStringAsFixed(2)}'),
          Text('NET ₹${_total.toStringAsFixed(2)}', style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w900, color: theme.colorScheme.primary)),
        ]),
      ),
    ]), 680));

    final actionArea = Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final dark = theme.brightness == Brightness.dark;
        final accent = dark ? colors.primary : AppColors.primary;

        Widget actionButton({
          required String label,
          required IconData icon,
          required VoidCallback? onPressed,
          bool highlighted = false,
          bool primary = false,
        }) {
          final foreground = primary ? colors.onPrimary : accent;
          return OutlinedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 20),
            label: Text(label, style: const TextStyle(
              fontSize: 14, fontWeight: FontWeight.w700,
            )),
            style: OutlinedButton.styleFrom(
              foregroundColor: foreground,
              disabledForegroundColor: colors.onSurface.withValues(alpha: .35),
              backgroundColor: primary ? colors.primary : highlighted
                  ? accent.withValues(alpha: dark ? .20 : .12)
                  : Colors.white.withValues(alpha: dark ? .05 : .65),
              disabledBackgroundColor: colors.onSurface.withValues(alpha: .05),
              minimumSize: const Size(0, 46),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              side: BorderSide(color: accent.withValues(alpha: highlighted || primary ? .65 : .35)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
            ),
          );
        }

        Widget group(List<Widget> children, {bool emphasized = false}) {
          return Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: emphasized ? accent.withValues(alpha: .08)
                  : Colors.white.withValues(alpha: dark ? .035 : .26),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: accent.withValues(alpha: emphasized ? .35 : .14)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: 14),
                children[i],
              ],
            ]),
          );
        }

        final returnGroup = group([
          actionButton(label: 'Return (Esc)', icon: Icons.keyboard_return,
              onPressed: _billing ? null : _returnToTables),
        ]);
        final itemGroup = group([
          actionButton(label: 'Shifting (F8)', icon: Icons.swap_horiz,
              onPressed: _billing ? null : _shift),
          actionButton(label: 'Item (F2)', icon: Icons.list,
              onPressed: _billing ? null : _itemPicker),
        ]);
        final showKotCheck = _showKotCheck;
        final kotGroup = showKotCheck ? group([
          actionButton(label: 'KOT Check (Alt+R)', icon: Icons.save,
              onPressed: _billing ? null : _saveAndReturn, highlighted: true),
        ], emphasized: true) : null;
        final billGroup = group([
          actionButton(label: 'Bill (Alt+B)', icon: Icons.receipt_long,
              onPressed: _billing ? null : _bill, primary: true),
        ], emphasized: true);

        // Three groups for a saved, unchanged KOT; four for a new or changed
        // order. Small windows wrap at group boundaries without empty gaps.
        return LayoutBuilder(builder: (context, bounds) {
          if (bounds.maxWidth >= 1050 && MediaQuery.textScalerOf(context).scale(14) <= 16) {
            return Row(children: [
              returnGroup,
              const Spacer(),
              itemGroup,
              if (kotGroup != null) ...[
                const SizedBox(width: 18),
                kotGroup,
              ],
              const Spacer(),
              billGroup,
            ]);
          }
          // Wrap only at group boundaries; scale a single group if needed.
          Widget fitGroup(Widget child) => ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bounds.maxWidth),
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: child),
          );
          return Wrap(
            spacing: 14, runSpacing: 10, alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [returnGroup, itemGroup, if (kotGroup != null) kotGroup, billGroup]
                .map(fitGroup).toList(),
          );
        });
      },
    );


    // Scale the complete single-card workspace as the window shrinks.
    // The viewport is bounded and scrolls vertically only when the minimum
    // readable scale would otherwise make controls too small.
    return LayoutBuilder(builder: (context, bounds) {
      const designWidth = 1120.0;
      final viewportWidth = bounds.maxWidth;
      final viewportHeight = bounds.maxHeight;
      final widthScale = (viewportWidth / designWidth).clamp(0.35, 1.0);
      // Preserve readable controls on narrow windows. Below this scale the
      // page becomes vertically scrollable rather than shrinking indefinitely.
      final scale = widthScale.clamp(0.68, 1.0);
      final logicalWidth = viewportWidth / scale;
      final compactHeight = viewportHeight < 690;
      final gap = compactHeight ? 5.0 : 9.0;
      Widget separator() => SizedBox(height: gap, child: Divider(
        height: gap,
        color: theme.colorScheme.outlineVariant.withValues(alpha: .55),
      ));
      final content = _desktopOrderPanel(FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _mouseOnlyButtons(Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  tooltip: 'Back to tables',
                  onPressed: _billing ? null : _returnToTables,
                  icon: const Icon(Icons.arrow_back_rounded),
                  visualDensity: VisualDensity.compact,
                ),
              )),
              tableCard,
              separator(),
              entryCard,
              separator(),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),

                decoration: BoxDecoration(
                  color: theme.brightness == Brightness.dark
                      ? Colors.white.withValues(alpha: 0.035)
                      : Colors.white.withValues(alpha: 0.40),

                  borderRadius: BorderRadius.circular(14),

                  border: Border.all(
                    color: theme.colorScheme.outlineVariant
                        .withValues(alpha: 0.55),
                  ),
                ),

                child: _orderGrid(embedded: true),
              ),
              separator(),
              billingCard,
              separator(),
              _mouseOnlyButtons(actionArea),
            ],
          )));

      // Width is derived from the viewport, so the workspace always fits
      // horizontally. The scroll view retains access to billing/action buttons.
      return SingleChildScrollView(
        primary: false,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const ClampingScrollPhysics(),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: viewportWidth,
            child: FittedBox(
              alignment: Alignment.topCenter,
              fit: BoxFit.scaleDown,
              child: SizedBox(width: logicalWidth, child: content),
            ),
          ),
        ),
      );
    });
  }

  Widget _modernHeader(ThemeData theme, bool compact) {
    final scheme = theme.colorScheme;
    final primary = theme.brightness == Brightness.dark
        ? scheme.primary
        : AppColors.primary;
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 18, vertical: compact ? 10 : 13),
          decoration: BoxDecoration(
            color: theme.brightness == Brightness.dark
                ? const Color(0xFF14251C)
                : const Color(0xFFCADBDD),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: .55)),
            boxShadow: [BoxShadow(color: scheme.shadow.withValues(alpha: .08), blurRadius: 18)],
          ),
          child: LayoutBuilder(builder: (context, constraints) {
            final narrow = constraints.maxWidth < 650;
            final clock = Row(mainAxisSize: MainAxisSize.min, children: [
              if (!_showTables)
                IconButton(tooltip: 'Back to tables', onPressed: _returnToTables,
                    icon: const Icon(Icons.arrow_back_rounded)),
              Flexible(child: Column(mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_time(_now), maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w800, color: primary)),
                    Text(_date(_now), style: theme.textTheme.bodySmall?.copyWith(color: primary)),
                  ])),
            ]);
            final title = Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Samarth Billing', textAlign: TextAlign.center, maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900, color: primary)),
              Text(_showTables ? 'Table overview & management' : 'Table $_table • Order entry',
                  textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ]);
            final actions = Row(mainAxisSize: MainAxisSize.min, children: [
              if (widget.modeButtonBuilder != null) widget.modeButtonBuilder!(context),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Settings',
                icon: Icon(Icons.settings_rounded, color: scheme.onSurface),
                onPressed: () => widget.onOpenSettings(
                  onManageTables: _manageTables,
                ),
              ),
            ]);
            if (narrow) {
              return Column(mainAxisSize: MainAxisSize.min, children: [
                title, const SizedBox(height: 6),
                Row(children: [Expanded(child: clock), actions]),
              ]);
            }
            return Row(children: [
              Expanded(child: Align(alignment: Alignment.centerLeft, child: clock)),
              Expanded(child: title),
              Expanded(child: Align(alignment: Alignment.centerRight, child: actions)),
            ]);
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return Scaffold(body: Center(child: _loadError == null
        ? const CircularProgressIndicator() : Column(mainAxisSize: MainAxisSize.min, children: [
      Text(_loadError!), FilledButton(onPressed: () { setState(() => _loadError = null); _loadLocal(); }, child: const Text('Retry'))])));
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final compact = screenWidth < 600;
    final padding = screenWidth < 400 ? 7.0 : compact ? 10.0 : 16.0;
    return Focus(
      autofocus: true,
      onKeyEvent: _keyboard,
      child: Scaffold(
        backgroundColor: theme.colorScheme.surface,
        body: Stack(children: [
          // LiquidBackground already returns a Positioned widget. Do not wrap it.
          const LiquidBackground(),
          SafeArea(child: Center(child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _showTables ? 1600 : double.infinity),
            child: Padding(
              padding: EdgeInsets.all(padding),
              child: Column(children: [
                if (_showTables) ...[
                  _modernHeader(theme, compact),
                  const SizedBox(height: 7),
                ],
                Expanded(child: AbsorbPointer(absorbing: _billing, child: _showTables ? _tableGrid() : _entryScreen())),
              ]),
            ),
          ))),
        ]),
      ),
    );
  }
}


class _SplitPaymentDialog extends StatefulWidget {
  const _SplitPaymentDialog({required this.totalPaise, this.cashAmount, this.onlineAmount});
  final int totalPaise;
  final double? cashAmount, onlineAmount;

  @override
  State<_SplitPaymentDialog> createState() => _SplitPaymentDialogState();
}

class _SplitPaymentDialogState extends State<_SplitPaymentDialog> {
  late final TextEditingController _cash;
  late final TextEditingController _online;

  @override
  void initState() {
    super.initState();
    _cash = TextEditingController(text: widget.cashAmount?.toStringAsFixed(2) ?? '');
    _online = TextEditingController(text: widget.onlineAmount?.toStringAsFixed(2) ?? '');
  }

  @override
  void dispose() {
    _cash.dispose();
    _online.dispose();
    super.dispose();
  }

  int? _paise(String text) {
    final value = text.trim();
    if (!RegExp(r'^\d{1,12}(\.\d{0,2})?$').hasMatch(value)) return null;
    final parts = value.split('.');
    final whole = int.tryParse(parts.first);
    if (whole == null) return null;
    final cents = parts.length == 2 ? int.tryParse(parts.last.padRight(2, '0')) ?? 0 : 0;
    return whole * 100 + cents;
  }

  String _money(int paise) => '₹${(paise / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cash = _paise(_cash.text);
    final online = _paise(_online.text);
    final entered = (cash ?? 0) + (online ?? 0);
    final remaining = widget.totalPaise - entered;
    final valid = cash != null && online != null && cash > 0 && online > 0 && remaining == 0;
    Widget amountField(String label, IconData icon, TextEditingController controller, {bool autofocus = false}) {
      return TextField(
        controller: controller,
        autofocus: autofocus,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textInputAction: autofocus ? TextInputAction.next : TextInputAction.done,
        inputFormatters: [TextInputFormatter.withFunction((old, next) =>
        RegExp(r'^\d{0,12}(\.\d{0,2})?$').hasMatch(next.text) ? next : old)],
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon, color: scheme.primary),
          prefixText: '₹ ',
          filled: true,
          fillColor: scheme.surface.withValues(alpha: .75),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (autofocus) { FocusScope.of(context).nextFocus(); }
          else if (valid) { Navigator.pop(context, (cash: cash! / 100, online: online! / 100)); }
        },
      );
    }
    return Dialog(
      backgroundColor: dark ? const Color(0xFF14251C) : const Color(0xFFCADBDD),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      insetPadding: const EdgeInsets.all(18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.payments_outlined, color: scheme.primary, size: 28),
              const SizedBox(width: 12),
              Expanded(child: Text('Split Payment', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: scheme.onSurface))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ]),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .10), borderRadius: BorderRadius.circular(14)),
              child: Column(children: [
                const Text('Total bill amount'),
                const SizedBox(height: 4),
                Text(_money(widget.totalPaise), style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900, color: scheme.primary)),
              ]),
            ),
            const SizedBox(height: 20),
            amountField('Cash amount', Icons.payments_outlined, _cash, autofocus: true),
            const SizedBox(height: 12),
            amountField('Online amount', Icons.qr_code_rounded, _online),
            const SizedBox(height: 16),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              const Text('Entered total'), Text(_money(entered), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(remaining < 0 ? 'Excess' : 'Remaining'),
              Text(_money(remaining.abs()), style: TextStyle(color: valid ? scheme.primary : scheme.error, fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 10),
            Text(valid ? 'Payment amounts match the bill.' : 'Enter positive amounts in both fields. Their sum must equal the bill total.',
                style: TextStyle(fontSize: 12, color: valid ? scheme.primary : scheme.onSurfaceVariant)),
            const SizedBox(height: 20),
            Wrap(alignment: WrapAlignment.end, spacing: 12, runSpacing: 8, children: [
              OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(context, (cash: cash! / 100, online: online! / 100)) : null,
                style: FilledButton.styleFrom(minimumSize: const Size(140, 44)),
                child: const Text('Confirm Payment'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final panel = ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 13, sigmaY: 13),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surface.withValues(alpha: dark ? .94 : .88),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: .55)),
            boxShadow: [BoxShadow(color: scheme.shadow.withValues(alpha: dark ? .14 : .055), blurRadius: 20, offset: const Offset(0, 7))],
          ),
          child: Material(
            color: Colors.transparent,
            child: Padding(padding: const EdgeInsets.all(10), child: child),
          ),
        ),
      ),
    );
    if (onTap == null) return panel;
    return Material(color: Colors.transparent, child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(18), child: panel));
  }
}

// A quantity field is not a keyboard traversal target. Empty input is
// temporary; blur restores the last accepted positive quantity.
class _LineQuantityField extends StatefulWidget {
  const _LineQuantityField({super.key, required this.quantity,
    required this.decoration, required this.onChanged});
  final int quantity;
  final InputDecoration decoration;
  final ValueChanged<int?> onChanged;

  @override
  State<_LineQuantityField> createState() => _LineQuantityFieldState();
}

class _LineQuantityFieldState extends State<_LineQuantityField> {
  late final TextEditingController _controller;
  final FocusNode _focus = FocusNode(skipTraversal: true, debugLabel: 'order-line-quantity');
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.quantity}');
    _focus.addListener(_focusChanged);
  }
  void _focusChanged() {
    if (!_focus.hasFocus) {
      final wasEmpty = _controller.text.isEmpty;
      _controller.text = '${widget.quantity}';
      if (wasEmpty) widget.onChanged(widget.quantity);
    } else {
      _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
    }
  }
  @override
  void didUpdateWidget(covariant _LineQuantityField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.quantity != widget.quantity &&
        int.tryParse(_controller.text) != widget.quantity) {
      _controller.text = '${widget.quantity}';
    }
  }
  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 82,
    child: TextField(
      controller: _controller,
      focusNode: _focus,
      textAlign: TextAlign.center,
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.done,
      inputFormatters: [
        TextInputFormatter.withFunction((oldValue, newValue) {
          if (newValue.text.isEmpty) return newValue;
          final value = int.tryParse(newValue.text);
          return RegExp(r'^[0-9]{1,9}$').hasMatch(newValue.text) &&
              value != null && value > 0 ? newValue : oldValue;
        }),
      ],
      decoration: widget.decoration.copyWith(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      ),
      onChanged: (text) {
        final quantity = int.tryParse(text);
        widget.onChanged(quantity != null && quantity > 0 ? quantity : null);
      },
      onSubmitted: (_) => _focus.unfocus(),
      onTapOutside: (_) => _focus.unfocus(),
    ),
  );
}

class BillPreviewDialog extends StatelessWidget {
  const BillPreviewDialog({super.key, required this.bill, this.isReprint = false});

  final POSBill bill;
  final bool isReprint;

  @override
  Widget build(BuildContext context) => BillLiveView(bill: bill,
      builder: (_, current) => _BillPreviewContent(bill: current, isReprint: isReprint));
}

class _BillPreviewContent extends StatelessWidget {
  const _BillPreviewContent({required this.bill, required this.isReprint});
  final POSBill bill;
  final bool isReprint;

  // Replace this static placeholder with the shop's verified full address.
  static const String _shopAddress = 'Address: To be updated';
  static const PdfPageFormat _receiptFormat = PdfPageFormat.roll80;

  Future<Uint8List> _buildPdf(PdfPageFormat format, {bool recovery = false}) async {
    final document = pw.Document();

    // PdfPreview can pass a roll format with infinite height. MultiPage requires
    // a finite page height, so normalize the format before creating the PDF.
    final bool isNarrowRoll = format.width <= (58 * PdfPageFormat.mm) + 1;
    final PdfPageFormat safeFormat =
    (!format.height.isFinite || format.height <= 0)
        ? PdfPageFormat(
      isNarrowRoll ? 58 * PdfPageFormat.mm : 80 * PdfPageFormat.mm,
      200 * PdfPageFormat.mm,
    )
        : format;

    // Build the same receipt content for original and recovery copies.
    List<pw.Widget> receiptContent(pw.Context context) => [
      pw.Center(
        child: pw.Text(
          'Samarth Juice',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
      ),
      pw.SizedBox(height: 2),
      pw.Center(
        child: pw.Text(
          'SALES INVOICE',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
            letterSpacing: 1,
          ),
        ),
      ),
      pw.SizedBox(height: 2),
      pw.Center(
        child: pw.Text(
          _shopAddress,
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
        ),
      ),
      pw.SizedBox(height: 3),
      _receiptRule(),
      if (isReprint || recovery) pw.Center(child: pw.Text(recovery ? 'RECOVERY REPRINT' : 'REPRINT', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8))),
      _receiptInfoRow('Invoice No.', bill.invoiceLabel),
      if (bill.hasSeparateLocalReference) _receiptInfoRow('Local / KOT Ref.', 'KOT-${bill.number}'),
      if (!bill.hasServerBillId) _receiptInfoRow('Server Bill ID', 'Awaiting sync'),
      _receiptInfoRow('Date', _formatDate(bill.displayOutTime)),
      _receiptInfoRow('Out Time', _formatBillOutTime(bill.displayOutTime)),
      _receiptInfoRow('Table / Token', bill.table),
      if (bill.hasCustomerName) _receiptInfoRow('Customer', bill.customer),
      _receiptInfoRow('Payment', bill.isMixedPayment
          ? 'ONLINE/CASH' : bill.payment.toUpperCase()),
      _receiptRule(),
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 3),
        child: pw.Row(
          children: [
            pw.Expanded(
              flex: 5,
              child: pw.Text(
                'ITEM',
                style: pw.TextStyle(
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.SizedBox(
              width: 22,
              child: pw.Text(
                'QTY',
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.SizedBox(
              width: 48,
              child: pw.Text(
                'AMOUNT',
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
      _receiptRule(),
      ...bill.lines.map(
            (line) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 3),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Text(
                line.displayProductName,
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Row(
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      'Rs. ${line.product.price.toStringAsFixed(2)} x ${line.qty}',
                      style: const pw.TextStyle(fontSize: 7.5),
                    ),
                  ),
                  pw.SizedBox(
                    width: 22,
                    child: pw.Text(
                      '${line.qty}',
                      textAlign: pw.TextAlign.right,
                      style: const pw.TextStyle(fontSize: 7.5),
                    ),
                  ),
                  pw.SizedBox(
                    width: 48,
                    child: pw.Text(
                      'Rs. ${line.total.toStringAsFixed(2)}',
                      textAlign: pw.TextAlign.right,
                      style: const pw.TextStyle(fontSize: 7.5),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      pw.SizedBox(height: 2),
      _receiptRule(),
      _receiptTotal('Subtotal', bill.subtotal),
      _receiptTotal(
        'GST (${(bill.taxRate * 100).toStringAsFixed(0)}%)',
        bill.tax,
      ),
      pw.SizedBox(height: 3),
      _receiptRule(),
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(
              child: pw.Text(
                'TOTAL (${bill.totalQty} items)',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.Text(
              'Rs. ${bill.total.toStringAsFixed(2)}',
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    ];
    final theme = pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold());
    const margin = pw.EdgeInsets.fromLTRB(7, 10, 7, 3);
    if (!format.height.isFinite && bill.lines.length <= 100) {
      // Roll page height follows actual content rather than padding to 200 mm.
      document.addPage(pw.Page(pageFormat: format, margin: margin, theme: theme,
          build: (context) => pw.Column(mainAxisSize: pw.MainAxisSize.min,
              crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: receiptContent(context))));
    } else {
      // Keep finite driver page sizes and pagination for long receipts.
      document.addPage(pw.MultiPage(pageFormat: safeFormat, margin: margin,
          theme: theme, build: receiptContent));
    }

    return document.save();
  }

  pw.Widget _receiptRule() => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Container(
      height: 0.6,
      color: PdfColors.black,
    ),
  );

  pw.Widget _receiptInfoRow(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 0.45),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          flex: 4,
          child: pw.Text('$label:', style: const pw.TextStyle(fontSize: 7)),
        ),
        pw.SizedBox(width: 4),
        pw.Expanded(
          flex: 6,
          child: pw.Text(value, textAlign: pw.TextAlign.right,
              style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
        ),
      ],
    ),
  );

  pw.Widget _receiptTotal(String label, double value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Row(
      children: [
        pw.Expanded(
          child: pw.Text(
            label,
            style: const pw.TextStyle(fontSize: 8),
          ),
        ),
        pw.Text(
          '${value < 0 ? '-' : ''}Rs. ${value.abs().toStringAsFixed(2)}',
          textAlign: pw.TextAlign.right,
          style: const pw.TextStyle(fontSize: 8),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenSize = MediaQuery.sizeOf(context);
    final compact = screenSize.width < 600;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.all(compact ? 8 : 16),
      child: GlassCard(
        radius: compact ? 18 : 26,
        padding: EdgeInsets.all(compact ? 10 : 16),
        child: SizedBox(
          width: (screenSize.width - (compact ? 36 : 64)).clamp(0.0, 680.0),
          height: screenSize.height * (compact ? .90 : .82),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Invoice Preview',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          'Invoice No. ${bill.invoiceLabel}',
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (bill.hasSeparateLocalReference)
                          Text('Local / KOT Ref. KOT-${bill.number}', style: theme.textTheme.bodySmall),
                        if (!bill.hasServerBillId)
                          Text('Server Bill ID awaiting sync', style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: PdfPreview(
                  key: ValueKey(bill.invoiceLabel),
                  build: _buildPdf,
                  pdfFileName: 'samarth_rk_invoice_${bill.invoiceLabel}.pdf',
                  initialPageFormat: _receiptFormat,
                  canChangeOrientation: false,
                  canChangePageFormat: false,
                  canDebug: false,
                  allowPrinting: false, // All print actions must pass through the durable queue.
                  allowSharing: true,
                  pdfPreviewPageDecoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                  ),
                  loadingWidget: const Center(
                    child: CircularProgressIndicator(),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                      child: Text(isReprint ? 'Close' : 'Next Bill'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () async {
                        if (!db.AppDatabase.hasActiveLocation) return;
                        final database = db.AppDatabase.businessDatabase;
                        final service = PrintQueueService.instance;
                        try {
                          final key = await database.transaction(() => service.enqueueBill(database, bill));
                          final job = await service.read(database, key);
                          if (!context.mounted || job == null) return;
                          final recovery = job['state'] != 'pending';
                          if (recovery) {
                            final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
                              title: const Text('Reprint invoice?'),
                              content: const Text('Check the previous receipt and cancel any unfinished Windows print job first. Reprinting does not create another bill.'),
                              actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reprint'))],
                            ));
                            if (yes != true || !context.mounted) return;
                          }
                          final configured = await database.getSetting(PrintQueueService.customerKey);
                          final printer = await service.configuredPrinter(database, 'bill');
                          if (!context.mounted) return;
                          if (configured != null && configured.isNotEmpty && printer == null) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Customer printer unavailable. Bill remains in Print Manager.')));
                            return;
                          }
                          if (printer != null && !(await Printing.info().timeout(const Duration(seconds: 8))).directPrint) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Direct printing unavailable. Check printer settings.')));
                            return;
                          }
                          final message = await service.submit(database, key, allowReprint: recovery,
                              printerName: printer?.name ?? 'Windows print dialog',
                              send: (_) => printer == null ? Printing.layoutPdf(
                                onLayout: (format) => _buildPdf(format, recovery: recovery), format: _receiptFormat,
                                name: 'samarth_rk_invoice_${bill.invoiceLabel}.pdf',
                              ) : Printing.directPrintPdf(printer: printer,
                                onLayout: (format) => _buildPdf(format, recovery: recovery), format: _receiptFormat,
                                name: 'samarth_rk_invoice_${bill.invoiceLabel}.pdf',
                              ));
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                        } catch (_) {
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Print not confirmed. Check Print Manager.')));
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: theme.colorScheme.onPrimary,
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                      child: const Text('Print Invoice'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatDate(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final period = date.hour < 12 ? 'AM' : 'PM';
  return '${two(date.day)}/${two(date.month)}/${date.year} '
      '${two(hour)}:${two(date.minute)} $period';
}





String _formatBillOutTime(DateTime value) {
  final d = value.toLocal();
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$hour:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}
