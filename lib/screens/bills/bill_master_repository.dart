import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../core/database/app_database.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_config.dart';
import '../../core/network/api_endpoints.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/services/auth_service.dart';
import 'bill_api_contract.dart';

/// Location-scoped payment master. Uses the existing settings table, no schema change.
class BillMasterRepository extends ChangeNotifier {
  BillMasterRepository._();
  static final instance = BillMasterRepository._();
  static const cacheKey = 'billing_payment_modes_v1';
  AppDatabase? _database;
  Map<int,String> _payments = {};
  String? error;
  bool loading = false;
  Future<void>? _active;
  bool _activeRefresh=false;
  Future<void> waitUntilIdle() async { final task=_active; if(task!=null) await task; }
  bool get _current => AppDatabase.hasActiveLocation && !AppDatabase.isSwitchingLocation && identical(_database,AppDatabase.businessDatabase);
  Map<int,String> get payments => _current ? Map.unmodifiable(_payments) : const {};
  int? paymentId(String name) {
    final matches = payments.entries.where((e)=>e.value.trim().toLowerCase()==name.trim().toLowerCase()).toList();
    return matches.length==1 ? matches.single.key : null;
  }
  Future<void> load({bool refresh = false}) async {
    if (!AppDatabase.hasActiveLocation || AppDatabase.isSwitchingLocation || AuthService.isLoggingOut) return;
    final db = AppDatabase.businessDatabase;
    if (_active != null) {
      final wasRefreshing=_activeRefresh;
      await _active;
      if (identical(db,_database) && (!refresh || wasRefreshing)) return;
      if (_active != null) { await _active; return; }
    }
    if (!AppDatabase.hasActiveLocation || AppDatabase.isSwitchingLocation || AuthService.isLoggingOut || !identical(db,AppDatabase.businessDatabase)) return;
    _activeRefresh=refresh;
    final task = _load(db,refresh);
    _active = task;
    try { await task; } finally { if (identical(_active,task)) _active=null; }
  }
  Future<void> _load(AppDatabase db, bool refresh) async {
    if (!identical(_database,db)) { _database=db; _payments={}; }
    loading=true; error=null; notifyListeners();
    try {
      await db.initialize();
      final raw = await db.getSetting(cacheKey);
      if (!_current) return;
      if (raw != null) _payments = _parse(jsonDecode(raw));
      if (refresh && AppModeService.instance.isOnline && ApiClient.instance.isNetworkEnabled && !AuthService.isLoggingOut) {
        final response=await ApiClient.instance.post(ApiEndpoints.getPaymentMode,body:{'locationId':db.locationId},headers:ApiConfig.itemHeaders,isBackground:true);
        final rows=BillApiContract.records(response);
        final modes=_parse(rows);
        if (!_current || !AppModeService.instance.isOnline || AuthService.isLoggingOut) return;
        await db.saveSetting(cacheKey,jsonEncode(rows));
        if (_current) _payments=modes;
      }
    } catch(e) { if (_current) error='Payment master unavailable: $e'; }
    finally { loading=false; notifyListeners(); }
  }
  Map<int,String> _parse(dynamic rows) {
    if (rows is! List) throw const FormatException('Invalid payment master.');
    final result=<int,String>{};
    for(final row in rows) {
      if(row is! Map) throw const FormatException('Invalid payment mode.');
      final id=BillApiContract.integer(row['PaymentModeId']); final name='${row['Name']??''}'.trim();
      if(id<=0 || name.isEmpty || result.containsKey(id)) throw const FormatException('Invalid payment mode ID/name.');
      result[id]=name;
    }
    return result;
  }
}
