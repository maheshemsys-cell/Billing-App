
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../database/app_database.dart';
import '../network/api_client.dart';
import '../network/api_config.dart';
import '../network/api_endpoints.dart';
import '../network/api_exception.dart';

import 'app_mode.dart';

typedef ModePreparation = Future<void> Function();

class AppModeService extends ChangeNotifier {
  AppModeService._();

  static final AppModeService instance =
  AppModeService._();

  final ApiClient _api = ApiClient.instance;

  static const String _modeKey = 'app_mode';

  // ====================================================
  // APPLICATION STATE
  // ====================================================

  AppMode _mode = AppMode.offline;

  bool _initialized = false;
  bool _isSwitching = false;
  bool _isCheckingConnection = false;

  String? _lastError;

  int? _initializedLocationId;

  Future<void>? _initializationFuture;

  ModePreparation? _offlinePreparation;
  ModePreparation? _onlinePreparation;

  // ====================================================
  // DATABASE
  // ====================================================

  AppDatabase get _database =>
      AppDatabase.hasActiveLocation
          ? AppDatabase.businessDatabase
          : AppDatabase.globalDatabase;

  // ====================================================
  // GETTERS
  // ====================================================

  AppMode get mode => _mode;

  bool get isOnline => _mode.isOnline;

  bool get isOffline => _mode.isOffline;

  bool get isInitialized =>
      _initialized &&
          _initializedLocationId ==
              AppDatabase.activeLocationId;

  bool get isSwitching => _isSwitching;

  bool get isCheckingConnection =>
      _isCheckingConnection;

  String get modeLabel => _mode.label;

  String? get lastError => _lastError;

  int? get locationId =>
      AppDatabase.activeLocationId;

  bool get canSync =>
      isInitialized &&
          AppDatabase.hasActiveLocation &&
          isOnline &&
          !_isSwitching;

  bool get canBackupRestore =>
      isInitialized &&
          AppDatabase.hasActiveLocation &&
          isOffline &&
          !_isSwitching;

  // ====================================================
  // MODE CHANGE STREAM
  // ====================================================

  final StreamController<AppMode> _modeController =
  StreamController<AppMode>.broadcast();

  Stream<AppMode> get modeChanges =>
      _modeController.stream;

  // ====================================================
  // REGISTER MODE PREPARATION
  // ====================================================

  void configurePreparation({
    required ModePreparation beforeOffline,
    required ModePreparation beforeOnline,
  }) {
    if (_isSwitching) {
      throw StateError(
        'Mode switching is in progress.',
      );
    }

    _offlinePreparation = beforeOffline;
    _onlinePreparation = beforeOnline;
  }

  void clearPreparation() {
    if (_isSwitching) {
      throw StateError(
        'Mode switching is in progress.',
      );
    }

    _offlinePreparation = null;
    _onlinePreparation = null;
  }

  // ====================================================
  // INITIALIZE APPLICATION MODE
  // ====================================================

  Future<void> initialize() {
    if (isInitialized) {
      return Future<void>.value();
    }

    return _initializationFuture ??=
        _initializeInternal();
  }

  Future<void> _initializeInternal() async {
    final currentLocation =
        AppDatabase.activeLocationId;

    final database = _database;

    try {
      await database.initialize();

      final savedMode =
      await database.getSetting(_modeKey);

      if (currentLocation !=
          AppDatabase.activeLocationId) {
        throw StateError(
          'Location changed during initialization.',
        );
      }

      _mode = currentLocation == null
          ? AppMode.offline
          : AppModeExtension.fromStorage(
        savedMode,
      );

      _initializedLocationId =
          currentLocation;

      _initialized = true;
      _lastError = null;

      _api.setNetworkEnabled(
        _mode.isOnline,
      );

      _modeController.add(_mode);

      notifyListeners();

      _log(
        'Initialized: ${_mode.label}, '
            'Location: $currentLocation',
      );
    } catch (_) {
      _api.setNetworkEnabled(false);

      _initialized = false;

      _lastError =
      'Unable to initialize application mode.';

      notifyListeners();

      rethrow;
    } finally {
      _initializationFuture = null;
    }
  }

  // ====================================================
  // FRESH LOGIN MODE
  // ====================================================

  Future<void> initializeForLogin({
    bool development = false,
    bool offline = false,
  }) async {
    if (!AppDatabase.hasActiveLocation) {
      throw StateError(
        'Location database is not initialized.',
      );
    }

    if (_isSwitching ||
        _isCheckingConnection) {
      throw StateError(
        'Mode operation is in progress.',
      );
    }

    final pendingInitialization =
        _initializationFuture;

    if (pendingInitialization != null) {
      await pendingInitialization;
    }

    final database =
        AppDatabase.businessDatabase;

    final currentLocation =
        AppDatabase.activeLocationId;

    final initialMode = development || offline
        ? AppMode.offline
        : AppMode.online;

    _isSwitching = true;

    notifyListeners();

    try {
      await database.saveSetting(
        _modeKey,
        initialMode.storageValue,
      );

      _mode = initialMode;

      _initializedLocationId =
          currentLocation;

      _initialized = true;

      _lastError = null;

      _api.setNetworkEnabled(
        initialMode.isOnline,
      );

      _modeController.add(_mode);

      _log(
        'Login mode: ${_mode.label}, '
            'Location: $currentLocation',
      );
    } catch (_) {
      _initialized = false;

      _api.setNetworkEnabled(false);

      rethrow;
    } finally {
      _isSwitching = false;

      notifyListeners();
    }
  }

  // ====================================================
  // CHANGE APPLICATION MODE
  // ====================================================

  Future<bool> setMode(
      AppMode newMode,
      ) async {
    if (!isInitialized) {
      await initialize();
    }

    if (!AppDatabase.hasActiveLocation) {
      _lastError =
      'Please login before changing mode.';

      notifyListeners();

      return false;
    }

    if (_isSwitching ||
        _isCheckingConnection) {
      return false;
    }

    if (_mode == newMode) {
      return true;
    }

    final database =
        AppDatabase.businessDatabase;

    final currentLocation =
        AppDatabase.activeLocationId;

    final previousMode = _mode;

    _isSwitching = true;

    _lastError = null;

    notifyListeners();

    try {
      // ================================================
      // ONLINE TO OFFLINE
      // ================================================

      if (newMode.isOffline) {
        final prepare = _offlinePreparation;

        if (prepare == null) {
          throw StateError(
            'Offline preparation is not configured.',
          );
        }

        // Keep network enabled during preparation.
        //
        // Preparation must:
        // 1. Wait for active synchronization.
        // 2. Download latest product master.
        // 3. Download today's server bills.
        // 4. Merge records without duplicates.
        // 5. Save local synchronization metadata.

        await prepare();

        // Prevent new API requests only after
        // offline preparation completes.

        _api.setNetworkEnabled(false);
      }

      // ================================================
      // OFFLINE TO ONLINE
      // ================================================

      if (newMode.isOnline) {
        final prepare = _onlinePreparation;

        if (prepare == null) {
          throw StateError(
            'Online preparation is not configured.',
          );
        }

        // Temporarily enable network to verify
        // connectivity and authentication.

        _api.setNetworkEnabled(true);

        await prepare();
      }

      // Verify location has not changed.

      if (currentLocation !=
          AppDatabase.activeLocationId) {
        throw StateError(
          'Location changed during mode switching.',
        );
      }

      // Save mode for the authenticated location.

      await database.saveSetting(
        _modeKey,
        newMode.storageValue,
      );

      _mode = newMode;

      _api.setNetworkEnabled(
        newMode.isOnline,
      );

      _modeController.add(_mode);

      _log(
        'Mode changed: ${_mode.label}, '
            'Location: $currentLocation',
      );

      return true;
    } on ApiException catch (error) {
      _mode = previousMode;

      _api.setNetworkEnabled(
        previousMode.isOnline,
      );

      _lastError = error.message;

      _log(
        'Mode change failed: ${error.message}',
      );

      return false;
    } catch (error) {
      _mode = previousMode;

      _api.setNetworkEnabled(
        previousMode.isOnline,
      );

      _lastError = error is StateError
          ? error.message.toString()
          : 'Unable to change application mode.';

      _log(
        'Mode change failed: $_lastError',
      );

      return false;
    } finally {
      _isSwitching = false;

      notifyListeners();
    }
  }

  // ====================================================
  // SWITCH TO ONLINE
  // ====================================================

  Future<bool> switchToOnline() {
    return setMode(AppMode.online);
  }

  // ====================================================
  // SWITCH TO OFFLINE
  // ====================================================

  Future<bool> switchToOffline() {
    return setMode(AppMode.offline);
  }

  // ====================================================
  // TOGGLE MODE
  // ====================================================

  Future<bool> toggleMode() {
    return setMode(
      isOnline
          ? AppMode.offline
          : AppMode.online,
    );
  }

  // ====================================================
  // CHECK SERVER CONNECTION
  // ====================================================

  Future<bool> checkServerConnection() async {
    if (!isInitialized) {
      await initialize();
    }

    // Never make normal API requests
    // while operating in Offline Mode.

    if (isOffline ||
        _isSwitching ||
        _isCheckingConnection) {
      return false;
    }

    _isCheckingConnection = true;

    _lastError = null;

    notifyListeners();

    try {
      final requestedLocation = locationId;
      final response = await _api.get(
        ApiEndpoints.getItem,
        queryParameters: ApiConfig.itemLocationQuery(requestedLocation),
        headers: ApiConfig.itemHeaders,
        requiresAuth: false,
        isBackground: true,
      );

      if (response is! Map || response['APIStatus'].toString() != '0' ||
          response['Data'] is! List) {
        throw const FormatException('Invalid item response');
      }

      if (requestedLocation != locationId || _isSwitching || isOffline) {
        return false;
      }

      _log(
        'Server connection successful',
      );

      return true;
    } on ApiException catch (error) {
      _lastError = error.message;

      _log(
        'Server connection failed',
      );

      return false;
    } catch (_) {
      _lastError =
      'Unable to connect to the server.';

      return false;
    } finally {
      _isCheckingConnection = false;

      notifyListeners();
    }
  }

  // ====================================================
  // RESET AFTER LOGOUT
  // ====================================================

  Future<void> resetSession() async {
    if (_isSwitching ||
        _isCheckingConnection) {
      throw StateError(
        'Mode operation is in progress.',
      );
    }

    final pendingInitialization =
        _initializationFuture;

    if (pendingInitialization != null) {
      await pendingInitialization;
    }

    _offlinePreparation = null;
    _onlinePreparation = null;

    _initializedLocationId = null;

    _initialized = false;

    _mode = AppMode.offline;

    _lastError = null;

    _api.setNetworkEnabled(false);

    _modeController.add(_mode);

    notifyListeners();

    _log('Session mode reset');
  }

  // ====================================================
  // CLEAR ERROR
  // ====================================================

  void clearError() {
    if (_lastError == null) {
      return;
    }

    _lastError = null;

    notifyListeners();
  }

  // ====================================================
  // DEBUG LOGS
  // ====================================================

  void _log(String message) {
    if (kDebugMode) {
      debugPrint(
        '[APP MODE] $message',
      );
    }
  }

  // ====================================================
  // DISPOSE
  // ====================================================

  @override
  void dispose() {
    _modeController.close();

    super.dispose();
  }
}
