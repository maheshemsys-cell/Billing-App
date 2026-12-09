import 'bills/bill_master_repository.dart';
import '../core/services/print_queue_service.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_shell.dart';

import '../core/database/app_database.dart';
import '../core/network/api_client.dart';
import '../core/network/api_config.dart';
import '../core/network/api_endpoints.dart';
import '../core/network/api_exception.dart';
import '../core/services/app_mode_service.dart';
import '../core/services/auth_service.dart';
import '../core/sync/sync_service.dart';
import '../core/widgets/liquid_background.dart';

import 'products/product_repository.dart';
import 'bills/bill_repository.dart';

import 'auth/login_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    required this.isDark,
    required this.onToggleTheme,
  });

  final bool isDark;

  final VoidCallback onToggleTheme;

  @override
  State<SplashScreen> createState() =>
      _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  final AppDatabase _db =
      AppDatabase.globalDatabase;

  final AppModeService _mode =
      AppModeService.instance;

  final SyncService _sync =
      SyncService.instance;

  final ApiClient _api =
      ApiClient.instance;

  final ProductRepository _products =
      ProductRepository.instance;

  final BillRepository _bills =
      BillRepository.instance;

  bool _checking = true;
  bool _loggedIn = false;
  bool _loggingOut = false;
  bool _initializing = false;
  bool _openingSession = false;
  bool _wasOnline = false;

  Future<void>? _refreshFuture;

  String _userName = '';

  String _status = 'Starting application...';

  String? _error;

  double _progress = 0;

  int _sessionVersion = 0;

  // ====================================================
  // INITIALIZATION
  // ====================================================

  @override
  void initState() {
    super.initState();

    _mode.addListener(_onModeChanged);

    unawaited(_initializeApp());
  }

  // ====================================================
  // STARTUP STATUS
  // ====================================================

  void _updateStatus(
      String message,
      double progress,
      ) {
    if (!mounted) return;

    setState(() {
      _status = message;
      _progress = progress;
    });
  }

  // ====================================================
  // INITIALIZE APPLICATION
  // ====================================================

  Future<void> _initializeApp() async {
    if (_initializing || _loggingOut) return;

    _initializing = true;

    if (mounted) {
      setState(() {
        _checking = true;
        _error = null;
        _progress = 0;
      });
    }

    try {
      // STEP 1: GLOBAL DATABASE

      _updateStatus(
        'Initializing local database...',
        0.10,
      );

      await _db.initialize();

      // STEP 2: APPLICATION MODE

      _updateStatus(
        'Preparing application settings...',
        0.25,
      );

      await _mode.initialize();

      // STEP 3: RESTORE AUTHENTICATION
      // AuthService activates location database.

      _updateStatus(
        'Checking login session...',
        0.40,
      );

      final authenticated =
      await AuthService.restoreSession();

      if (!authenticated) {
        await _closeLocationSession();

        if (!mounted) return;

        setState(() {
          _loggedIn = false;
          _userName = '';
          _checking = false;
        });

        return;
      }

      final username =
      await AuthService.getUserName();

      if (username == null ||
          username.trim().isEmpty) {
        throw StateError(
          'Invalid login session.',
        );
      }

      // STEP 4: OPEN LOCATION WORKSPACE

      await _prepareLocationSession(
        username,
      );
    } catch (error) {
      debugPrint(
        '[APP STARTUP] $error',
      );

      if (!mounted) return;

      setState(() {
        _checking = false;
        _loggedIn = false;

        _error = _formatError(
          error,
          'Unable to initialize the application. '
              'Please try again.',
        );
      });
    } finally {
      _initializing = false;
    }
  }

  // ====================================================
  // PREPARE ACTIVE LOCATION
  // ====================================================


  Future<void> _prepareLocationSession(
      String username,
      ) async {
    if (!AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation) {
      throw StateError(
        'Location database is unavailable.',
      );
    }

    final database = AppDatabase.businessDatabase;

    _updateStatus(
      'Opening location database...',
      0.50,
    );

    await database.initialize();
    await PrintQueueService.instance.recover(database);
    PrintQueueService.instance.resume();
    await _mode.initialize();

    _ensureLocation(database);

    _updateStatus(
      'Loading local products...',
      0.60,
    );

    await _products.initialize();

    _ensureLocation(database);

    if (_mode.isOnline) {
      _updateStatus(
        'Downloading latest products...',
        0.70,
      );

      try {
        await _products.refreshFromServer();
      } catch (error) {
        debugPrint(
          '[APP] Product download failed: $error',
        );
      }
    }

    _ensureLocation(database);

    await _products.reloadLocal();

    _ensureLocation(database);

    _updateStatus(
      'Loading local bills...',
      0.80,
    );

    await _bills.initialize();

    _updateStatus(
      'Preparing synchronization...',
      0.90,
    );

    await _sync.initialize();

    _ensureLocation(database);

    _configureModePreparation();

    _wasOnline = _mode.isOnline;

    _updateStatus(
      'Application ready',
      1.0,
    );

    if (!mounted) return;

    setState(() {
      _sessionVersion++;
      _userName = username;
      _loggedIn = true;
      _checking = false;
      _error = null;
    });

    if (_mode.isOnline) {
      unawaited(
        _refreshOnlineData(
          refreshProducts: false,
        ),
      );
    }
  }


  // ====================================================
  // CONFIGURE ONLINE / OFFLINE PREPARATION
  // ====================================================

  void _configureModePreparation() {
    _mode.configurePreparation(
      beforeOffline: _prepareOfflineMode,
      beforeOnline: _prepareOnlineMode,
    );
  }

  // ====================================================
  // PREPARE OFFLINE MODE
  // ====================================================


  Future<void> _prepareOfflineMode() async {
    if (!_loggedIn ||
        _loggingOut ||
        !AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation) {
      throw StateError(
        'No active location session.',
      );
    }

    final database = AppDatabase.businessDatabase;

    await _waitForRepositoryOperations();
    await _sync.waitUntilIdle();

    _ensureLocation(database);

    if (_api.isNetworkEnabled) {
      try {
        await _products.refreshFromServer();
      } catch (error) {
        debugPrint(
          '[APP] Offline preparation: '
              'Product download failed: $error',
        );
      }
    }

    _ensureLocation(database);

    await _products.reloadLocal();

    _ensureLocation(database);

    if (_products.all.isEmpty) {
      throw StateError(
        'No products have been downloaded '
            'for this location. Please download '
            'the latest product list before '
            'switching to Offline Mode.',
      );
    }

    if (ApiConfig.billingApiReady && _api.isNetworkEnabled) {
      await BillMasterRepository.instance.load(refresh:true);
      _ensureLocation(database);
      if (BillMasterRepository.instance.payments.isEmpty) throw StateError('No payment modes cached. Download payment modes online before switching to Offline mode.');
      try {
        await _bills.refreshTodayFromServer();
      } catch (error) {
        debugPrint(
          '[APP] Offline preparation: '
              'Bill download failed: $error',
        );
      }
    }

    _ensureLocation(database);

    await _bills.reloadLocal();

    _ensureLocation(database);

    debugPrint(
      '[APP] Offline preparation completed.',
    );
  }


  // ====================================================
  // PREPARE ONLINE MODE
  // ====================================================

  Future<void> _prepareOnlineMode() async {
    if (!_loggedIn ||
        _loggingOut ||
        !AppDatabase.hasActiveLocation) {
      throw StateError(
        'No active location session.',
      );
    }

    final database =
        AppDatabase.businessDatabase;

    await _waitForRepositoryOperations();

    _ensureLocation(database);

    // AppModeService temporarily enables
    // network before calling this method.

    if (!_api.isNetworkEnabled) {
      throw StateError(
        'Unable to enable network connection.',
      );
    }

    if (!await AuthService.isLoggedIn()) {
      throw StateError('Login session expired. Please login again.');
    }

    await AuthService.refreshActiveLocations();
    if (await AuthService.needsOnlineAuthentication()) {
      if (!mounted) throw StateError('Login screen unavailable.');
      final password = await showDialog<String>(context: context, barrierDismissible: false,
        builder: (ctx) => const _OnlinePasswordDialog());
      if (password == null || password.isEmpty) throw StateError('Online authentication cancelled.');
      await AuthService.authenticateOnlineSession(password);
    }
    final response = await _api.get(
      ApiEndpoints.getItem,
      queryParameters: ApiConfig.itemLocationQuery(database.locationId),
      headers: ApiConfig.itemHeaders,
      requiresAuth: false,
      isBackground: true,
    );
    if (response is! Map || response['APIStatus'].toString() != '0' ||
        response['Data'] is! List) {
      throw StateError('Unable to verify server connection.');
    }

    _ensureLocation(database);

    // Actual synchronization starts after
    // Online mode has been committed.
  }

  // ====================================================
  // ONLINE DATA REFRESH
  // ====================================================

  Future<void> _refreshOnlineData({
    bool refreshProducts = true,
  }) {
    if (!_loggedIn ||
        _loggingOut ||
        !_mode.isOnline ||
        _mode.isSwitching ||
        !AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation ||
        !_api.isNetworkEnabled) {
      return Future<void>.value();
    }

    return _refreshFuture ??=
        _refreshOnlineDataInternal(
          refreshProducts: refreshProducts,
        );
  }

  Future<void> _refreshOnlineDataInternal({
    bool refreshProducts = true,
  }) async {
    try {
      final database = AppDatabase.businessDatabase;

      if (!_canContinueOnlineRefresh(database)) {
        return;
      }

      try {
        await AuthService.refreshActiveLocations();
      } catch (error) {
        debugPrint('[APP] Location refresh failed: ${error.runtimeType}');
        if (error is StateError) { _showMessage(error.message.toString()); return; }
      }
      if (!_canContinueOnlineRefresh(database)) return;
      if (refreshProducts) {
        try {
          await _products.refreshFromServer();
        } catch (error) {
          debugPrint(
            '[APP] Product refresh failed: $error',
          );
        }
      }

      if (!_canContinueOnlineRefresh(database)) {
        return;
      }

      try {
        if (ApiConfig.billingApiReady) await _bills.refreshFromServer();
      } catch (error) {
        debugPrint(
          '[APP] Bill refresh failed: $error',
        );
      }

      if (!_canContinueOnlineRefresh(database)) {
        return;
      }

      if (_sync.canRun) {
        _sync.triggerSync();
      }
    } catch (error) {
      debugPrint(
        '[APP] Online refresh failed: $error',
      );
    } finally {
      _refreshFuture = null;
    }
  }

  bool _canContinueOnlineRefresh(
      AppDatabase database,
      ) {
    return mounted &&
        _loggedIn &&
        !_loggingOut &&
        _mode.isOnline &&
        !_mode.isSwitching &&
        AppDatabase.hasActiveLocation &&
        !AppDatabase.isSwitchingLocation &&
        identical(
          database,
          AppDatabase.businessDatabase,
        );
  }

  // ====================================================
  // APPLICATION MODE LISTENER
  // ====================================================

  void _onModeChanged() {
    if (!mounted ||
        !_loggedIn ||
        _loggingOut ||
        _mode.isSwitching) {
      return;
    }

    final online = _mode.isOnline;

    final becameOnline =
        online && !_wasOnline;

    _wasOnline = online;

    // Refresh only when mode actually changes
    // from Offline to Online.

    if (becameOnline) {
      unawaited(
        _resumeOnlineSession(),
      );
    }
  }

  Future<void> _resumeOnlineSession() async {
    try {
      if (!mounted ||
          !_loggedIn ||
          _loggingOut ||
          !_mode.isOnline ||
          _mode.isSwitching) {
        return;
      }

      if (!_sync.isAuthBlocked) {
        _sync.enableSession();
      }

      await _refreshOnlineData();

      if (_sync.canRun) {
        _sync.triggerSync();
      }
    } catch (error) {
      debugPrint(
        '[APP] Online resume failed: $error',
      );

      _showMessage(
        _formatError(
          error,
          'Unable to resume synchronization.',
        ),
      );
    }
  }

  // ====================================================
  // LOGIN SUCCESS
  // ====================================================

  void _onLoginSuccess(String username) {
    if (!mounted ||
        _openingSession ||
        _loggingOut) {
      return;
    }

    unawaited(
      _openAuthenticatedSession(username),
    );
  }

  Future<void> _openAuthenticatedSession(
      String username,
      ) async {
    _openingSession = true;

    if (mounted) {
      setState(() {
        _checking = true;
        _loggedIn = false;

        _error = null;

        _status = 'Preparing location workspace...';

        _progress = 0.45;
      });
    }

    try {
      await _prepareLocationSession(
        username,
      );
    } catch (error) {
      debugPrint(
        '[APP LOGIN] $error',
      );

      if (!mounted) return;

      setState(() {
        _checking = false;
        _loggedIn = false;

        _error = _formatError(
          error,
          'Unable to open location workspace.',
        );
      });
    } finally {
      _openingSession = false;
    }
  }

  // ====================================================
  // WAIT FOR ACTIVE OPERATIONS
  // ====================================================

  Future<void> _waitForRepositoryOperations() async {
    final refresh = _refreshFuture;

    if (refresh != null) {
      try {
        await refresh;
      } catch (_) {}
    }

    await _products.waitUntilIdle();

    await _bills.waitUntilIdle();
  }

  // ====================================================
  // LOGOUT
  // ====================================================

  Future<void> _logout() async {
    if (_loggingOut ||
        !_loggedIn ||
        _mode.isSwitching) {
      return;
    }

    if (!mounted) return;

    setState(() {
      _loggingOut = true;
    });

    bool authenticatedLogoutCompleted = false;

    try {
      // Allow UI to apply logout lock.

      await WidgetsBinding.instance.endOfFrame;

      // Wait for existing local writes.

      PrintQueueService.instance.pause();
      await PrintQueueService.instance.waitUntilIdle();
      await _waitForRepositoryOperations();

      // AuthService performs required
      // synchronization before logout.

      await AuthService.logout();

      authenticatedLogoutCompleted = true;

      // Remove workspace widgets first.
      // Their controllers and streams must dispose
      // before closing the location database.

      if (mounted) {
        setState(() {
          _checking = true;
          _loggedIn = false;

          _status = 'Closing location workspace...';

          _progress = 0.85;
        });

        await WidgetsBinding.instance.endOfFrame;
      }

      // Clear memory only.
      // Never delete saved KOT, bills or products.

      await _closeLocationSession();

      if (!mounted) return;

      setState(() {
        _loggedIn = false;
        _userName = '';

        _checking = false;
        _error = null;
      });
    } catch (error) {
      debugPrint(
        '[APP LOGOUT] $error',
      );

      if (authenticatedLogoutCompleted) {
        if (mounted) {
          setState(() {
            _checking = false;
            _loggedIn = false;

            _error = _formatError(
              error,
              'Unable to close location workspace.',
            );
          });
        }
      } else {
        // Logout failed.
        // Keep the current workspace active.

        try {
          if (_mode.isOnline && !_sync.isAuthBlocked) {
            _sync.enableSession();
          }
        } catch (resumeError) {
          debugPrint(
            '[APP] Sync resume failed: $resumeError',
          );
        }

        _showMessage(
          _formatError(
            error,
            'Logout failed. Please synchronize '
                'pending records and try again.',
          ),
        );
      }
    } finally {
      if (_loggedIn && AppDatabase.hasActiveLocation) PrintQueueService.instance.resume();
      if (mounted) {
        setState(() {
          _loggingOut = false;
        });
      } else {
        _loggingOut = false;
      }
    }
  }

  // ====================================================
  // CLOSE LOCATION SESSION
  // ====================================================

  Future<void> _closeLocationSession() async {
    _mode.clearPreparation();
    PrintQueueService.instance.pause();
    await PrintQueueService.instance.waitUntilIdle();

    await _sync.disableSession();

    await _waitForRepositoryOperations();

    await _products.resetLocationSession();

    await _bills.resetLocationSession();

    await _sync.resetLocationSession();

    await AppDatabase.deactivateLocation();

    _mode.resetSession();

    _wasOnline = false;
  }

  // ====================================================
  // LOCATION VALIDATION
  // ====================================================

  void _ensureLocation(
      AppDatabase database,
      ) {
    if (!AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation ||
        !identical(
          database,
          AppDatabase.businessDatabase,
        )) {
      throw StateError(
        'Active location has changed.',
      );
    }
  }

  // ====================================================
  // ERROR MESSAGE
  // ====================================================

  String _formatError(
      Object error,
      String fallback,
      ) {
    if (error is ApiException) {
      return error.message;
    }

    if (error is StateError) {
      return error.message;
    }

    if (error is FormatException) {
      return error.message;
    }

    if (error is ArgumentError) {
      return error.message?.toString() ??
          fallback;
    }

    return fallback;
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(
      SnackBar(
        content: Text(message),
      ),
    );
  }

  // ====================================================
  // SPLASH LOGO
  // ====================================================

  Widget _buildLogo() {
    final scheme =
        Theme.of(context).colorScheme;

    return Container(
      width: 145,
      height: 125,

      padding: const EdgeInsets.all(12),

      decoration: BoxDecoration(
        color: scheme.surface,

        borderRadius:
        BorderRadius.circular(24),

        border: Border.all(
          color: scheme.outlineVariant,
        ),

        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(
              alpha: 0.10,
            ),
            blurRadius: 30,
            offset: const Offset(0, 10),
          ),
        ],
      ),

      child: Image.asset(
        'assets/images/logo.png',

        fit: BoxFit.contain,

        errorBuilder: (
            context,
            error,
            stackTrace,
            ) {
          return Icon(
            Icons.receipt_long_rounded,
            size: 65,
            color: scheme.primary,
          );
        },
      ),
    );
  }

  // ====================================================
  // STARTUP LOADING
  // ====================================================

  Widget _buildSplash() {
    final scheme =
        Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: scheme.surface,

      body: Stack(
        children: [
          const LiquidBackground(),

          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding:
                const EdgeInsets.all(24),

                child: ConstrainedBox(
                  constraints:
                  const BoxConstraints(
                    maxWidth: 380,
                  ),

                  child: Column(
                    mainAxisSize:
                    MainAxisSize.min,

                    children: [
                      _buildLogo(),

                      const SizedBox(height: 26),

                      Text(
                        'Samarth Billing',

                        textAlign:
                        TextAlign.center,

                        style: TextStyle(
                          fontSize: 29,
                          fontWeight:
                          FontWeight.w800,
                          letterSpacing: -0.6,
                          color: scheme.onSurface,
                        ),
                      ),

                      const SizedBox(height: 7),

                      Text(
                        'Point of Sale System',

                        style: TextStyle(
                          fontSize: 13,
                          color:
                          scheme.onSurfaceVariant,
                        ),
                      ),

                      const SizedBox(height: 35),

                      ClipRRect(
                        borderRadius:
                        BorderRadius.circular(20),

                        child:
                        LinearProgressIndicator(
                          value: _progress,

                          minHeight: 6,

                          backgroundColor:
                          scheme
                              .surfaceContainerHighest,

                          valueColor:
                          AlwaysStoppedAnimation<Color>(
                            scheme.primary,
                          ),
                        ),
                      ),

                      const SizedBox(height: 13),

                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _status,

                              style: TextStyle(
                                fontSize: 12,
                                color: scheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ),

                          Text(
                            '${(_progress * 100).round()}%',

                            style: TextStyle(
                              fontSize: 12,
                              fontWeight:
                              FontWeight.w700,
                              color: scheme.primary,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 28),

                      Text(
                        'Preparing your workspace',

                        style: TextStyle(
                          fontSize: 11,

                          color: scheme
                              .onSurfaceVariant
                              .withValues(
                            alpha: 0.70,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ====================================================
  // STARTUP ERROR
  // ====================================================

  Widget _buildStartupError() {
    final scheme =
        Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: scheme.surface,

      body: Stack(
        children: [
          const LiquidBackground(),

          Center(
            child: Container(
              constraints:
              const BoxConstraints(
                maxWidth: 420,
              ),

              margin:
              const EdgeInsets.all(24),

              padding:
              const EdgeInsets.all(28),

              decoration: BoxDecoration(
                color: scheme.surface,

                borderRadius:
                BorderRadius.circular(20),

                border: Border.all(
                  color: scheme.outlineVariant,
                ),
              ),

              child: Column(
                mainAxisSize:
                MainAxisSize.min,

                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 50,
                    color: scheme.error,
                  ),

                  const SizedBox(height: 18),

                  Text(
                    'Initialization Failed',

                    style: TextStyle(
                      fontSize: 21,
                      fontWeight:
                      FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),

                  const SizedBox(height: 12),

                  Text(
                    _error ??
                        'Something went wrong.',

                    textAlign: TextAlign.center,

                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color:
                      scheme.onSurfaceVariant,
                    ),
                  ),

                  const SizedBox(height: 24),

                  SizedBox(
                    width: double.infinity,
                    height: 46,

                    child: ElevatedButton.icon(
                      onPressed: _initializeApp,

                      icon: const Icon(
                        Icons.refresh_rounded,
                      ),

                      label: const Text(
                        'Retry',
                      ),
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

  // ====================================================
  // LOGOUT LOADING OVERLAY
  // ====================================================

  Widget _buildLogoutOverlay() {
    final scheme =
        Theme.of(context).colorScheme;

    return Positioned.fill(
      child: Stack(
        children: [
          const ModalBarrier(
            dismissible: false,
            color: Colors.black54,
          ),

          Center(
            child: Container(
              width: 360,

              padding:
              const EdgeInsets.all(26),

              decoration: BoxDecoration(
                color: scheme.surface,

                borderRadius:
                BorderRadius.circular(22),

                border: Border.all(
                  color: scheme.outlineVariant,
                ),
              ),

              child: Column(
                mainAxisSize:
                MainAxisSize.min,

                children: [
                  CircularProgressIndicator(
                    color: scheme.primary,
                  ),

                  const SizedBox(height: 20),

                  Text(
                    _mode.isOffline ? 'Closing Workspace' : 'Synchronizing Records',

                    style: TextStyle(
                      fontSize: 19,
                      fontWeight:
                      FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),

                  const SizedBox(height: 10),

                  Text(
                    _mode.isOffline ? 'Local data and pending records remain saved.' : 'Please wait while pending records are synchronized before logout.',

                    textAlign: TextAlign.center,

                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color:
                      scheme.onSurfaceVariant,
                    ),
                  ),

                  const SizedBox(height: 12),

                  Text(
                    'Do not close the application.',

                    textAlign: TextAlign.center,

                    style: TextStyle(
                      fontSize: 11,
                      color:
                      scheme.onSurfaceVariant,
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

  // ====================================================
  // BUILD
  // ====================================================

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return _buildSplash();
    }

    if (_error != null) {
      return _buildStartupError();
    }

    if (!_loggedIn) {
      return LoginScreen(
        onLoginSuccess: _onLoginSuccess,
      );
    }

    return Stack(
      children: [
        ExcludeFocus(
          excluding: _loggingOut,

          child: AbsorbPointer(
            absorbing: _loggingOut,

            child: AppShell(
              key: ValueKey(
                'location_'
                    '${AppDatabase.activeLocationId}_'
                    '$_sessionVersion',
              ),

              userName: _userName,

              isDark: widget.isDark,

              onToggleTheme:
              widget.onToggleTheme,

              onLogout: _logout,
            ),
          ),
        ),

        if (_loggingOut)
          _buildLogoutOverlay(),
      ],
    );
  }

  // ====================================================
  // DISPOSE
  // ====================================================

  @override
  void dispose() {
    _mode.removeListener(_onModeChanged);

    _mode.clearPreparation();

    super.dispose();
  }
}
// Password is never retained after the online reauthentication dialog closes.
class _OnlinePasswordDialog extends StatefulWidget {
  const _OnlinePasswordDialog();
  @override
  State<_OnlinePasswordDialog> createState() => _OnlinePasswordDialogState();
}
class _OnlinePasswordDialogState extends State<_OnlinePasswordDialog> {
  final _password = TextEditingController();
  @override
  void dispose() { _password.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Verify online login'),
    content: TextField(controller: _password, obscureText: true, autofocus: true,
      decoration: const InputDecoration(labelText: 'Password'),
      onSubmitted: (value) { if (value.isNotEmpty) Navigator.pop(context, value); }),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () { if (_password.text.isNotEmpty) Navigator.pop(context, _password.text); }, child: const Text('Verify'))],
  );
}
