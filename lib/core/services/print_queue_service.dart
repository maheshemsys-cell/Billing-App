import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:uuid/uuid.dart';

import '../../models/pos_bill.dart';
import '../database/app_database.dart';
import 'auth_service.dart';

/// Local-only outbox. Each job is an immutable document snapshot in app_settings.
/// AppSettings already has a unique primary key, so no generated schema changes.
/// A successful printing plugin result is submission, NOT physical completion.
class PrintQueueService {
  PrintQueueService._();
  static final instance = PrintQueueService._();
  static const prefix = 'print_job_v1_';
  static const kitchenKey = 'printer_kitchen_v1';
  static const customerKey = 'printer_customer_v1';
  static const format = PdfPageFormat.roll80;
  final _active = <String, Future<void>>{};
  bool get busy => _active.isNotEmpty;
  bool busyFor(String type) => _active.containsKey(type);
  bool _paused = false;
  bool _dispatching = false;
  bool get paused => _paused;
  void pause() => _paused = true;
  void resume() => _paused = false;
  bool _current(AppDatabase db) => AppDatabase.hasActiveLocation &&
      identical(db, AppDatabase.businessDatabase);

  Future<void> waitUntilIdle() async { await Future.wait(_active.values.toList()); }

  static String billKey(POSBill bill) => '$prefix' 'bill_${bill.uuid.isNotEmpty ? bill.uuid : 'server_${bill.serverId ?? bill.id ?? bill.number}'}';

  Future<String> enqueueBill(AppDatabase db, POSBill bill) async {
    final key = billKey(bill);
    if (await db.getSetting(key) == null) {
      await _store(db, key, {'type': 'bill', 'number': bill.invoiceLabel,
        'table': bill.table, 'payload': bill.toJson(), 'state': 'pending',
        'attempts': 0, 'created': DateTime.now().toUtc().toIso8601String(), 'history': []});
    }
    return key;
  }

  /// Called within the KOT transaction. No network or printer work here.
  Future<void> enqueueKitchen(AppDatabase db, {required int number, required String table,
    required String title, required List<Map<String, dynamic>> items, String? note, List<int> relatedKotNumbers = const []}) async {
    if (items.isEmpty && note == null) return;
    final ticketId = const Uuid().v4();
    final key = '${prefix}kot_$ticketId';
    await _store(db, key, {'type': 'kot', 'number': 'KOT-$number', 'table': table,
      'payload': {'title': title, 'items': items, 'note': note},
      'related': [for (final value in relatedKotNumbers) 'KOT-$value'], 'ticket': ticketId.substring(0, 8), 'state': 'pending',
      'attempts': 0, 'created': DateTime.now().toUtc().toIso8601String(), 'history': []});
  }

  Future<void> holdClosedKitchenOrder(AppDatabase db, int number) async {
    final rows = await (db.select(db.appSettings)..where((t) => t.key.like('$prefix%'))).get();
    final jobs = <({String key, Map<String, dynamic> job})>[];
    for (final row in rows) {
      if (!row.key.startsWith(prefix)) continue;
      final job = _decodeJob(row.value);
      if (job != null && job['type'] == 'kot') jobs.add((key: row.key, job: job));
    }
    final related = <String>{'KOT-$number'};
    bool grew;
    do {
      final previousCount = related.length;
      for (final entry in jobs) {
        final links = _linkedOrders(entry.job);
        if (links.any(related.contains)) related.addAll(links);
      }
      grew = related.length != previousCount;
    } while (grew);
    for (final entry in jobs) {
      final job = entry.job;
      if (related.contains(job['number']) && job['state'] == 'pending') {
        job['state'] = 'restored';
        job['error'] = 'Bill closed while kitchen ticket was pending. Verify order before printing.';
        await _store(db, entry.key, job);
      }
    }
  }

  Set<String> _linkedOrders(Map<String, dynamic> job) => {
    '${job['number']}',
    ...((job['related'] as List?) ?? const []).map((value) => value.toString()),
  };

  Future<void> _store(AppDatabase db, String key, Map<String, dynamic> job) => db.saveSetting(key, jsonEncode(job));
  Future<Map<String, dynamic>?> read(AppDatabase db, String key) async {
    final raw = await db.getSetting(key);
    if (raw == null) return null;
    return _decodeJob(raw);
  }
  Map<String, dynamic>? _decodeJob(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) { return null; }
  }

  Stream<List<({String key, Map<String, dynamic> job})>> watch(AppDatabase db) =>
    (db.select(db.appSettings).join([
      leftOuterJoin(db.bills, db.appSettings.key.equalsExp(
          const CustomExpression<String>("'print_job_v1_bill_' || bills.uuid"))),
    ])..where(db.appSettings.key.like('$prefix%'))).watch().map((rows) {
      final result = <({String key, Map<String, dynamic> job})>[];
      for (final joined in rows) {
        final row = joined.readTable(db.appSettings);
        if (!row.key.startsWith(prefix)) continue;
        try {
          final value = jsonDecode(row.value);
          if (value is Map<String, dynamic>) {
            // Display current server identity without rewriting the durable
            // print snapshot or its original printed reference/history.
            final bill = joined.readTableOrNull(db.bills);
            if (value['type'] == 'bill' && bill != null) {
              final serverId = bill.serverId;
              value['displayNumber'] = (serverId ?? 0) > 0 ? 'INV-$serverId' : 'LOCAL-${bill.number}';
              if ((serverId ?? 0) > 0 && serverId != bill.number && !bill.uuid.startsWith('remote-bill-')) {
                value['localReference'] = 'KOT-${bill.number}';
              }
            }
            result.add((key: row.key, job: value));
          }
        } catch (_) { /* Preserve malformed records for manual database review. */ }
      }
      result.sort((a,b) => '${a.job['created']}'.compareTo('${b.job['created']}'));
      return result;
    });

  Future<void> recover(AppDatabase db) async {
    await db.transaction(() async {
      final rows = await (db.select(db.appSettings)..where((t) => t.key.like('$prefix%'))).get();
      for (final row in rows) {
        if (!row.key.startsWith(prefix)) continue;
        final job = _decodeJob(row.value);
        if (job != null && job['state'] == 'submitting') {
          job['state'] = 'unknown';
          job['error'] = 'Previous session interrupted. Check paper and Windows queue before reprinting.';
          await _store(db, row.key, job);
        }
      }
    });
  }

  Future<List<Printer>> printers() => Printing.listPrinters().timeout(const Duration(seconds: 8));
  Future<Printer?> configuredPrinter(AppDatabase db, String type) async {
    final url = await db.getSetting(type == 'kot' ? kitchenKey : customerKey);
    if (url == null || url.isEmpty) return null;
    for (final printer in await printers()) {
      if (printer.url == url && printer.isAvailable) return printer;
    }
    return null;
  }

  /// Claims the job before submission, and never automatically resends an
  /// interrupted or already submitted job. A manual reprint needs confirmation.
  Future<String> submit(AppDatabase db, String key, {
    required FutureOr<bool> Function(Map<String, dynamic> job) send,
    bool allowReprint = false,
    String? printerName,
  }) async {
    final type = key.startsWith('${prefix}kot_') ? 'kot' : 'bill';
    if (_paused || busyFor(type) || !_current(db) || AuthService.isLoggingOut) return 'Printing is busy or paused.';
    final done = Completer<void>();
    _active[type] = done.future;
    try {
      Map<String, dynamic>? claimed;
      await db.transaction(() async {
        final job = await read(db, key);
        if (job == null || job['state'] == 'submitting') return;
        if (job['state'] != 'pending' && !allowReprint) return;
        job['state'] = 'submitting';
        job['attempts'] = (job['attempts'] as int? ?? 0) + 1;
        job['error'] = null;
        job['printer'] = printerName;
        await _store(db, key, job);
        claimed = job;
      });
      final job = claimed;
      if (job == null) return 'Check existing print status before retrying.';
      try {
        // Timeout cannot prove that the native driver stopped; keep UNKNOWN.
        final accepted = await Future<bool>.sync(() => send(job)).timeout(const Duration(seconds: 90));
        job['state'] = accepted ? 'submitted' : 'unknown';
        job['error'] = accepted ? null : 'Print cancelled or interrupted; physical result is unknown.';
      } catch (_) {
        job['state'] = 'unknown';
        job['error'] = 'Printing failed or was interrupted. Check the Windows queue and paper.';
      }
      final history = (job['history'] as List? ?? []).toList();
      history.add({'attempt': job['attempts'], 'state': job['state'], 'printer': job['printer'], 'at': DateTime.now().toUtc().toIso8601String()});
      job['history'] = history;
      await _store(db, key, job);
      return job['state'] == 'submitted' ? 'Submitted to printer. Verify the receipt if interrupted.' : job['error'] as String;
    } finally {
      _active.remove(type);
      done.complete();
    }
  }

  Future<void> confirm(AppDatabase db, String key, {required bool printed}) async {
    final type = key.startsWith('${prefix}kot_') ? 'kot' : 'bill';
    if (busyFor(type) || _paused || !_current(db)) return;
    await db.transaction(() async {
      final job = await read(db, key);
      if (job == null || job['state'] == 'submitting') return;
      job['state'] = printed ? 'confirmed' : 'cancelled';
      job['error'] = null;
      final history = (job['history'] as List? ?? []).toList();
      history.add({'state': job['state'], 'at': DateTime.now().toUtc().toIso8601String(), 'operator': 'manual'});
      job['history'] = history;
      await _store(db, key, job);
    });
  }

  Future<String> printKitchen(AppDatabase db, String key, {bool reprint = false}) async {
    if (_paused || busyFor('kot') || !_current(db)) return 'Printing is busy or paused.';
    if (!(await Printing.info().timeout(const Duration(seconds: 8))).directPrint) return 'Direct printing is not supported by this Windows printer setup. Job remains pending.';
    final printer = await configuredPrinter(db, 'kot');
    if (printer == null) return 'Configure or reconnect the Kitchen Printer. Job remains saved.';
    return submit(db, key, allowReprint: reprint, printerName: printer.name, send: (job) => Printing.directPrintPdf(
      printer: printer, format: PdfPageFormat(80 * PdfPageFormat.mm, 200 * PdfPageFormat.mm), name: '${job['number']}_$key',
      onLayout: (_) => kitchenPdf(job, recovery: reprint || (job['attempts'] as int? ?? 0) > 1),
    ));
  }

  /// Only never-submitted kitchen jobs auto-dispatch. Customer invoice retains
  /// its existing preview/Print Invoice action. No silent physical-print claim.
  Future<void> dispatchKitchen(AppDatabase db) async {
    if (_paused || _dispatching || busyFor('kot') || !_current(db) || AuthService.isLoggingOut) return;
    _dispatching = true;
    try {
      final configured = await db.getSetting(kitchenKey);
      if (configured == null || configured.isEmpty) return;
      final rows = await (db.select(db.appSettings)..where((t) => t.key.like('$prefix%'))).get();
      final jobs = <({String key, Map<String, dynamic> job})>[];
      for (final row in rows) {
        if (!row.key.startsWith(prefix)) continue;
        final job = _decodeJob(row.value);
        if (job != null && job['type'] == 'kot') jobs.add((key: row.key, job: job));
      }
      jobs.sort((a,b) => '${a.job['created']}'.compareTo('${b.job['created']}'));
      for (final entry in jobs) {
        if (_paused || busyFor('kot') || !_current(db) || AuthService.isLoggingOut) return;
        // An ambiguous kitchen revision blocks later automatic tickets for that order.
        if (entry.job['state'] == 'pending' && !jobs.any((prior) =>
          _linkedOrders(prior.job).any(_linkedOrders(entry.job).contains) &&
          '${prior.job['created']}'.compareTo('${entry.job['created']}') < 0 &&
          ['unknown', 'submitting', 'restored'].contains(prior.job['state']))) {
          await printKitchen(db, entry.key);
          return;
        }
      }
    } catch (_) { /* Keep persisted jobs; no blind retries after submission. */ }
    finally { _dispatching = false; }
  }

  Future<Uint8List> kitchenPdf(Map<String, dynamic> job, {bool recovery = false}) async {
    final payload = Map<String, dynamic>.from(job['payload'] as Map);
    final items = (payload['items'] as List).whereType<Map>().toList();
    final document = pw.Document();
    List<pw.Widget> content(pw.Context context) => [
        pw.Row(children: [
          pw.Expanded(child: pw.Text('${job['number']}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12))),
          pw.Expanded(child: pw.Text('Table: ${job['table']}', textAlign: pw.TextAlign.right, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12))),
        ]),
        // Keep only safety-critical labels for non-original tickets.
        if (recovery) pw.Text('REPRINT - CHECK PREVIOUS', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9)),
        if (payload['note'] != null) pw.Text('${payload['note']}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9)),
        pw.Divider(height: 7, thickness: 0.6),
        for (final item in items) pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 1), child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(child: pw.Text('${item['name']}${item['taste'] == null || item['taste'] == '' || item['taste'] == 'regular' ? '' : ' (${item['taste']})'}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11))),
          pw.SizedBox(width: 8),
          pw.Text(payload['title'] == 'NEW KOT' || (item['qty'] as num) < 0 ? '${item['qty']}' : '+${item['qty']}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
        ])),
      ];
    const margin = pw.EdgeInsets.fromLTRB(8, 8, 8, 3);
    if (items.length <= 100) {
      document.addPage(pw.Page(pageFormat: PdfPageFormat.roll80, margin: margin,
        build: (context) => pw.Column(mainAxisSize: pw.MainAxisSize.min,
          crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: content(context))));
    } else {
      document.addPage(pw.MultiPage(pageFormat: PdfPageFormat(80 * PdfPageFormat.mm, 200 * PdfPageFormat.mm),
        margin: margin, maxPages: 100, build: content));
    }
    return document.save();
  }
}
