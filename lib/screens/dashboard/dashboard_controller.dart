import '../bills/bill_api_contract.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/database/app_database.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/sync/sync_service.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/api_config.dart';
import '../bills/bill_repository.dart';

import 'dashboard_repository.dart';
import 'dashboard_summary.dart';

class DashboardController extends ChangeNotifier {
  DashboardController() {
    _bills.addListener(_changed);
    _mode.addListener(_modeChanged);
    _lastOnline=_mode.isOnline;
    _lastSeenSync=_sync.lastSyncAt;
    _sync.addListener(_syncChanged);

    unawaited(refresh());
  }

  final BillRepository _bills =
      BillRepository.instance;

  final AppModeService _mode =
      AppModeService.instance;

  final SyncService _sync =
      SyncService.instance;

  final DashboardRepository _repository =
  DashboardRepository();

  DateTime? _from=BillApiContract.today();
  DateTime? _to=BillApiContract.today();
  DashboardSummary? _onlineSummary;
  bool? _lastOnline;
  DateTime? _lastSeenSync;
  void _syncChanged() {
    if (_disposed) return;
    if (!_sync.isRunning && _lastSeenSync!=_sync.lastSyncAt && _mode.isOnline && !isSessionLocked) {
      _lastSeenSync=_sync.lastSyncAt;
      unawaited(_refreshSelectedRange());
    }
    _notify();
  }
  void _modeChanged() {
    if (_disposed || _mode.isSwitching) return;
    if (_lastOnline != _mode.isOnline) {
      _lastOnline=_mode.isOnline; _onlineSummary=null;
      unawaited(_refreshSelectedRange());
    }
    _notify();
  }

  bool _disposed = false;

  bool loading = false;

  String? error;

  Future<void>? _refreshFuture;

  // ====================================================
  // LOCATION SESSION
  // ====================================================

  bool get isSessionLocked =>
      _disposed ||
          !AppDatabase.hasActiveLocation ||
          AppDatabase.isSwitchingLocation ||
          _mode.isSwitching ||
          _sync.isDrainingForLogout;

  // ====================================================
  // DATE FILTER
  // ====================================================

  DateTime? get fromDate => _from;

  DateTime? get toDate => _to;

  bool get hasDateFilter =>
      _from != null && _to != null;

  // ====================================================
  // DASHBOARD SUMMARY
  // ====================================================

  DashboardSummary get summary {
    if (_mode.isOnline && _onlineSummary != null && error==null) return _onlineSummary!;
    return _repository.getLocalSummary(
      from: _from,
      to: _to,
    );
  }

  String get source {
    if (!AppDatabase.hasActiveLocation) {
      return 'No active location';
    }

    if (_mode.isOffline) {
      return _bills.all.any((b)=>b.isFailed && b.serverId==null) ? 'Local database (unverified bills may overlap server records)' : 'Local database';
    }

    if (!ApiConfig.billingApiReady) return 'Local database (billing API not enabled)';
    if (error != null) {
      return 'Local database (cached)';
    }

    return _onlineSummary==null ? 'Local database (awaiting refresh)' : 'Server bills';
  }

  bool get isOnline => _mode.isOnline;

  bool get isOffline => _mode.isOffline;

  // ====================================================
  // DATABASE AND MODE LISTENER
  // ====================================================

  void _changed() {
    if (_disposed) return;

    // Database changes automatically update
    // dashboard totals.
    //
    // Do not trigger repeated API calls
    // from database listeners.

    _notify();
  }

  // ====================================================
  // SET DATE RANGE
  // ====================================================

  void setRange(
      DateTime? from,
      DateTime? to,
      ) {
    if (_disposed) return;

    final localFrom = from?.toLocal();
    final localTo = to?.toLocal();

    final start = localFrom == null
        ? null
        : DateTime(
      localFrom.year,
      localFrom.month,
      localFrom.day,
    );

    final end = localTo == null
        ? null
        : DateTime(
      localTo.year,
      localTo.month,
      localTo.day,
    );

    if (start != null &&
        end != null &&
        end.isBefore(start)) {
      error = 'Invalid date range.';

      _notify();

      return;
    }

    _from = start ?? BillApiContract.today();
    _to = end ?? _from;
    _onlineSummary=null;

    error = null;

    _notify();

    unawaited(_refreshSelectedRange());
  }

  Future<void> _refreshSelectedRange() async {
    final activeRefresh = _refreshFuture;

    if (activeRefresh != null) {
      await activeRefresh;
    }

    if (_disposed || isSessionLocked) {
      return;
    }

    await refresh();
  }

  // ====================================================
  // TODAY FILTER
  // ====================================================

  void filterToday() {
    final now = DateTime.now();

    final today = DateTime(
      now.year,
      now.month,
      now.day,
    );

    setRange(today, today);
  }

  // ====================================================
  // CLEAR DATE FILTER
  // ====================================================

  void clearDateRange() {
    setRange(null, null);
  }

  // ====================================================
  // REFRESH DASHBOARD
  // ====================================================

  Future<void> refresh() {
    if (isSessionLocked) {
      return Future<void>.value();
    }

    return _refreshFuture ??=
        _refreshInternal();
  }

  Future<void> _refreshInternal() async {
    loading = true;

    error = null;

    _notify();

    try {
      final database =
          AppDatabase.businessDatabase;

      final from = _from;
      final to = _to;

      await _bills.initialize();

      if (!_isCurrentLocation(database)) {
        return;
      }

      if (isSessionLocked) {
        return;
      }

      final wasOnline=_mode.isOnline;
      final result=await _repository.fetch(from:from,to:to);
      if(wasOnline && _mode.isOnline && from==_from && to==_to && _isCurrentLocation(database)) _onlineSummary=result;

      if (!_isCurrentLocation(database)) {
        return;
      }

      error = null;
    } catch (exception) {
      if (!_disposed) {
        error = _formatError(exception);
      }
    } finally {
      loading = false;

      _refreshFuture = null;

      _notify();
    }
  }

  // ====================================================
  // ACTIVE LOCATION VALIDATION
  // ====================================================

  bool _isCurrentLocation(
      AppDatabase database,
      ) {
    return !_disposed &&
        AppDatabase.hasActiveLocation &&
        !AppDatabase.isSwitchingLocation &&
        identical(
          database,
          AppDatabase.businessDatabase,
        );
  }

  // ====================================================
  // RELOAD LOCAL DATA
  // ====================================================

  Future<void> reloadLocal() async {
    if (isSessionLocked) return;

    try {
      await _bills.initialize();

      if (isSessionLocked) return;

      await _bills.reloadLocal();

      error = null;
    } catch (exception) {
      error = _formatError(exception);
    } finally {
      _notify();
    }
  }

  // ====================================================
  // ERROR HANDLING
  // ====================================================

  String _formatError(Object exception) {
    if (exception is ApiException) {
      return '${exception.message}. '
          'Showing local bills.';
    }

    if (exception is FormatException) {
      return '${exception.message}. '
          'Showing local bills.';
    }

    if (exception is StateError) {
      return exception.message;
    }

    if (kDebugMode) {
      debugPrint(
        '[DASHBOARD CONTROLLER] $exception',
      );
    }

    return 'Dashboard refresh unavailable. '
        'Showing local bills.';
  }

  void clearError() {
    error = null;

    _notify();
  }

  // ====================================================
  // NOTIFY LISTENERS
  // ====================================================

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // ====================================================
  // DISPOSE
  // ====================================================

  @override
  void dispose() {
    _disposed = true;

    _bills.removeListener(_changed);
    _mode.removeListener(_modeChanged);
    _sync.removeListener(_syncChanged);

    super.dispose();
  }
}