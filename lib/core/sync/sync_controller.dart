import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/app_mode_service.dart';
import '../services/auth_service.dart';
import '../database/app_database.dart';

import 'sync_service.dart';
import 'sync_status.dart';

class SyncController extends ChangeNotifier {
  SyncController() {
    _service.addListener(_forward);

    _mode.addListener(_forward);

    _bindStatistics();
  }

  bool _disposed = false;
  AppDatabase? _boundDatabase;
  int _generation = 0;
  bool _statisticsReady = false;
  bool _manualSync = false;

  bool get isSessionLocked => _disposed ||
      !AppDatabase.hasActiveLocation ||
      AppDatabase.isSwitchingLocation ||
      AuthService.isLoggingOut ||
      _mode.isSwitching || _service.isDrainingForLogout;

  bool get canManualSync => !isSessionLocked &&
      _service.canRun && !isRunning && !_isRetrying && !_manualSync;

  void _bindStatistics() {
    if (_disposed) return;
    final database = AppDatabase.hasActiveLocation &&
        !AppDatabase.isSwitchingLocation && _service.isInitialized
        ? AppDatabase.businessDatabase : null;
    if (identical(database, _boundDatabase)) return;
    final generation = ++_generation;
    _subscription?.cancel();
    _subscription = null;
    _boundDatabase = database;
    _statistics = const SyncStatistics();
    _statisticsReady = false;
    _statisticsError = null;
    if (database == null) return;
    _subscription = _service.watchStatistics().listen((statistics) {
      if (_disposed || generation != _generation) return;
      _statistics = statistics;
      _statisticsReady = true;
      _statisticsError = null;
      notifyListeners();
    }, onError: (Object error) {
      if (_disposed || generation != _generation) return;
      _statisticsReady = false;
      _statisticsError = 'Unable to load sync statistics.';
      notifyListeners();
    });
  }

  final SyncService _service =
      SyncService.instance;

  final AppModeService _mode =
      AppModeService.instance;

  StreamSubscription<SyncStatistics>? _subscription;

  SyncStatistics _statistics =
  const SyncStatistics();

  String? _statisticsError;

  bool _isRetrying = false;

  // ====================================================
  // GETTERS
  // ====================================================

  SyncStatistics get statistics => _statistics;

  int get pending => _statistics.pending;

  int get inProgress => _statistics.inProgress;

  int get failed => _statistics.failed;

  int get synced => _statistics.synced;

  int get total => _statistics.total;

  int get remaining => _statistics.remaining;

  double get progress => _statistics.progress;

  double get percentage => _statistics.percentage;

  bool get isOnline => _mode.isOnline;

  bool get isOffline => _mode.isOffline;

  bool get isRunning => _service.isRunning;

  bool get isRetrying => _isRetrying;

  bool get isAuthBlocked => _service.isAuthBlocked;

  bool get hasFailed => _statistics.hasFailed;

  DateTime? get lastSyncAt => _service.lastSyncAt;

  String? get lastError =>
      _statisticsError ?? _service.lastError;

  // ====================================================
  // STATUS LABEL
  // ====================================================

  String get statusLabel {
    if (isSessionLocked) return 'Session unavailable or busy';
    if (isOffline) {
      return 'Sync paused';
    }

    if (isAuthBlocked) {
      return 'Authentication required';
    }

    if (isRunning || inProgress > 0) {
      return 'Synchronization in progress';
    }

    if (failed > 0) {
      return 'Some records failed';
    }

    if (pending > 0) {
      return 'Waiting to synchronize';
    }

    if (_statisticsError != null) return 'Sync statistics unavailable';
    if (!_statisticsReady) return 'Loading sync statistics';
    if (!_service.canRun) return 'Synchronization unavailable';
    if (total == 0) {
      return 'No records to synchronize';
    }

    return 'All records synchronized';
  }

  // ====================================================
  // MANUAL SYNC
  // ====================================================

  Future<void> syncNow() async {
    if (!canManualSync) return;
    _manualSync = true;
    notifyListeners();
    try {
      await _service.syncNow();
    } finally {
      _manualSync = false;
      if (!_disposed) notifyListeners();
    }
  }

  // ====================================================
  // RETRY FAILED
  // ====================================================

  Future<void> retryFailed() async {
    if (!canManualSync || !hasFailed) return;

    _isRetrying = true;

    notifyListeners();

    try {
      await _service.retryFailed();
    } finally {
      _isRetrying = false;

      if (!_disposed) notifyListeners();
    }
  }

  // ====================================================
  // FORWARD CHANGES
  // ====================================================

  void _forward() {
    if (_disposed) return;
    _bindStatistics();
    notifyListeners();
  }

  // ====================================================
  // DISPOSE
  // ====================================================

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _subscription?.cancel();

    _service.removeListener(_forward);

    _mode.removeListener(_forward);

    super.dispose();
  }
}