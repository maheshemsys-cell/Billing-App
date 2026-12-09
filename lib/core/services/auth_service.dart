
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../screens/auth/login_repository.dart';
import '../database/app_database.dart';
import '../network/api_client.dart';
import '../network/api_config.dart';
import '../network/api_exception.dart';
import '../sync/sync_service.dart';
import 'app_mode_service.dart';

class AuthService {
  AuthService._();

  static final ApiClient _api = ApiClient.instance;

  static final AppModeService _mode =
      AppModeService.instance;

  static final SyncService _sync =
      SyncService.instance;

  static final LoginRepository _repository =
  LoginRepository();

  static const FlutterSecureStorage _storage =
  FlutterSecureStorage();

  static const String _sessionKey =
      'samarth_secure_session';

  static const String _credentialKey =
      'samarth_offline_credential';

  // Secure per-user/location cache. Only successful logins create verifiers.
  static const _offlineCacheKey = 'samarth_offline_credentials_v2';
  static const _locationCacheKey = 'samarth_location_cache_v2';
  static String _userKey(String user) => user.trim().toLowerCase();
  static String _credentialId(String user, int location) =>
      '${_userKey(user)}:$location';

  static Future<Map<String, dynamic>> _credentials() async {
    final saved = await _readJson(_offlineCacheKey);
    if (saved != null) return saved;
    final old = await _readJson(_credentialKey);
    final result = <String, dynamic>{};
    if (old != null && old['username'] is String && old['location_id'] is int) {
      result[_credentialId(old['username'] as String, old['location_id'] as int)] = old;
    }
    await _storage.write(key: _offlineCacheKey, value: jsonEncode(result));
    await _storage.delete(key: _credentialKey); // never resurrect a revoked legacy verifier
    return result;
  }

  static bool _validCredential(Map credential) {
    final expiry = DateTime.tryParse('${credential['valid_until']}');
    return expiry != null && DateTime.now().toUtc().isBefore(expiry) &&
        credential['login_id'] is int && (credential['login_id'] as int) > 0 &&
        credential['employee_id'] is int && (credential['employee_id'] as int) > 0 &&
        credential['location_id'] is int && (credential['location_id'] as int) > 0 &&
        credential['username'] is String && credential['location_name'] is String;
  }

  static Future<void> _cacheLocations(String username, List<({int id, String name, String location})> locations) async {
    final key = _userKey(username);
    final cache = await _readJson(_locationCacheKey) ?? <String, dynamic>{};
    final allowed = locations.map((e) => e.id).toSet();
    final credentials = await _credentials();
    credentials.removeWhere((_, value) => value is Map &&
        _userKey('${value['username']}') == key && !allowed.contains(value['location_id']));
    for (final value in credentials.values) {
      if (value is Map && _userKey('${value['username']}') == key) {
        for (final location in locations) {
          if (location.id == value['location_id']) value['location_name'] = location.name;
        }
      }
    }
    // Revoke stale credentials first, so an interrupted cache write cannot grant access.
    await _storage.write(key: _offlineCacheKey, value: jsonEncode(credentials));
    cache[key] = [for (final location in locations) {'id': location.id, 'name': location.name}];
    await _storage.write(key: _locationCacheKey, value: jsonEncode(cache));
  }

  static Future<void>? _activeLocationRefresh;
  static Future<void> refreshActiveLocations() async {
    final active = _activeLocationRefresh;
    if (active != null) return active;
    final run = _refreshActiveLocationsInternal();
    _activeLocationRefresh = run;
    try { await run; } finally { _activeLocationRefresh = null; }
  }

  static Future<void> _refreshActiveLocationsInternal() async {
    if (_isLoggingOut || ApiConfig.isDevelopmentMode || !_api.isNetworkEnabled || !AppDatabase.hasActiveLocation) return;
    final user = await getUserName();
    final locationId = AppDatabase.activeLocationId;
    if (user == null || locationId == null) return;
    final locations = await _repository.fetchLocations(user);
    if (_isLoggingOut || AppDatabase.activeLocationId != locationId || !_api.isNetworkEnabled) return;
    await _cacheLocations(user, locations.map((e) => (id: e.id, name: e.name, location: '')).toList());
    if (!locations.any((e) => e.id == locationId)) {
      await _sync.disableSession();
      throw StateError('This location is no longer assigned. Contact your administrator.');
    }
    final session = await _readSession();
    if (session != null && session['location_id'] == locationId &&
        _userKey('${session['username']}') == _userKey(user)) {
      final name = locations.firstWhere((e) => e.id == locationId).name;
      if (session['location_name'] != name) {
        session['location_name'] = name;
        await _storage.write(key: _sessionKey, value: jsonEncode(session));
      }
    }
  }

  static Future<bool> needsOnlineAuthentication() async {
    if (ApiConfig.isDevelopmentMode) return false;
    final session = await _readSession();
    return session != null && session['online_authenticated'] == false;
  }

  static Future<void> authenticateOnlineSession(String password) async {
    if (!_api.isNetworkEnabled || !AppDatabase.hasActiveLocation || password.isEmpty) {
      throw StateError('Online authentication requires the current user password.');
    }
    final user = await getUserName();
    final location = AppDatabase.activeLocationId;
    if (user == null || location == null) throw StateError('No active user.');
    final result = await _repository.submitLogin(user, password, location);
    if (_userKey(result.username) != _userKey(user) || result.locationId != location ||
        AppDatabase.activeLocationId != location) throw StateError('Online login did not match the active location.');
    final expiry = DateTime.now().toUtc().add(_offlineValidity);
    await _saveOfflineCredential(username: result.username, password: password, loginId: result.loginId,
      employeeId: result.employeeId, locationId: location, locationName: result.locationName, validUntil: expiry);
    await _saveSession(username: result.username, loginId: result.loginId, employeeId: result.employeeId,
      locationId: location, locationName: result.locationName, validUntil: expiry);
  }

  static const Duration _offlineValidity =
  Duration(days: 30);

  static bool _isAuthenticating = false;
  static bool _isLoggingOut = false;
  static bool _developmentSession = false;

  static String? _lastError;

  static String? get lastError => _lastError;

  static bool get isAuthenticating =>
      _isAuthenticating;

  static bool get isLoggingOut =>
      _isLoggingOut;

  // ====================================================
  // PASSWORD HASHING
  // ====================================================

  static final Pbkdf2 _passwordAlgorithm = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 600000,
    bits: 256,
  );

  static Future<String> _hashPassword(
      String password,
      List<int> salt,
      ) async {
    final key = await _passwordAlgorithm.deriveKey(
      secretKey: SecretKey(
        utf8.encode(password),
      ),
      nonce: salt,
    );

    return base64Encode(
      await key.extractBytes(),
    );
  }

  static List<int> _generateSalt() {
    final random = Random.secure();

    return List<int>.generate(
      32,
          (_) => random.nextInt(256),
    );
  }

  // ====================================================
  // PREPARE LOGIN API
  // ====================================================

  static Future<void> _prepareLookup() async {
    await _mode.initialize();

    if (AppDatabase.hasActiveLocation) {
      throw StateError(
        'Logout from the current session first.',
      );
    }

    _api.setNetworkEnabled(true);
  }

  // ====================================================
  // FETCH USERNAMES
  // ====================================================

  static Future<List<String>> fetchUsernames({bool offline = false}) async {
    if (ApiConfig.isDevelopmentMode) {
      return ['admin'];
    }

    if (offline) {
      _api.setNetworkEnabled(false);
      final credentials = await _credentials();
      return credentials.values.whereType<Map>().where(_validCredential)
          .map((e) => e['username'] as String).toSet().toList()..sort();
    }
    await _prepareLookup();
    final users = await _repository.fetchUsernames();
    final allowed = users.map(_userKey).toSet();
    final credentials = await _credentials();
    credentials.removeWhere((_, value) => value is Map && !allowed.contains(_userKey('${value['username']}')));
    await _storage.write(key: _offlineCacheKey, value: jsonEncode(credentials));
    return users;
  }

  // ====================================================
  // FETCH USER LOCATIONS
  // ====================================================

  static Future<
      List<({
      int id,
      String name,
      String location,
      })>> fetchLocations(
      String username, {bool offline = false}
      ) async {
    if (ApiConfig.isDevelopmentMode) {
      return username == 'admin'
          ? [
        (
        id: 1,
        name: 'Demo',
        location: '',
        ),
      ]
          : [];
    }

    if (offline) {
      _api.setNetworkEnabled(false);
      final credentials = await _credentials();
      final cache = await _readJson(_locationCacheKey);
      final savedLocations = cache?[_userKey(username)];
      // Old single-credential installations may use their previously verified location.
      final allowed = savedLocations is List ? savedLocations.whereType<Map>().map((e) => e['id']).toSet() : null;
      return credentials.values.whereType<Map>().where((e) => _validCredential(e) &&
          _userKey('${e['username']}') == _userKey(username) &&
          (allowed == null || allowed.contains(e['location_id'])))
          .map((e) => (id: e['location_id'] as int, name: e['location_name'] as String, location: '')).toList();
    }
    await _prepareLookup();
    final locations = await _repository.fetchLocations(username);
    final mapped = locations.map((location) {
      return (
      id: location.id,
      name: location.name,
      location: '',
      );
    }).toList();
    await _cacheLocations(username, mapped);
    return mapped;
  }

  // ====================================================
  // LOGIN
  // ====================================================

  static Future<bool> login(
      String userName,
      String password, {
        required int locationId,
        bool offline = false,
      }) async {
    if (_isAuthenticating || _isLoggingOut) {
      return false;
    }

    _isAuthenticating = true;
    _lastError = null;

    bool activated = false;

    try {
      await _mode.initialize();

      if (AppDatabase.hasActiveLocation) {
        throw StateError(
          'Logout from the current session first.',
        );
      }

      // Development login is available only
      // when the existing debug flag is enabled.

      if (ApiConfig.isDevelopmentMode) {
        if (userName.trim() != 'admin' ||
            password != 'admin123' ||
            locationId != 1) {
          _lastError =
          'Invalid development credentials.';

          return false;
        }

        await _sync.disableSession();

        // Use a separate database for development.

        await AppDatabase.activateLocation(
          2147483647,
        );

        activated = true;

        await _api.clearToken();

        await _storage.delete(
          key: _sessionKey,
        );

        await _mode.initializeForLogin(
          development: true,
        );

        _api.setNetworkEnabled(false);

        _developmentSession = true;

        return true;
      }

      if (offline) {
        _api.setNetworkEnabled(false);
        final credentials = await _credentials();
        final value = credentials[_credentialId(userName, locationId)];
        final locations = await fetchLocations(userName, offline: true);
        if (value is! Map || !_validCredential(value) ||
            !locations.any((e) => e.id == locationId)) {
          throw StateError('First successful online login is required for this user and location, or offline access has expired.');
        }
        final actual = await _hashPassword(password, base64Decode(value['salt'] as String));
        final expected = value['password_hash'] as String;
        var difference = actual.length ^ expected.length;
        for (var i = 0; i < min(actual.length, expected.length); i++) {
          difference |= actual.codeUnitAt(i) ^ expected.codeUnitAt(i);
        }
        if (difference != 0) throw StateError('Invalid username or password.');
        await _sync.disableSession();
        await AppDatabase.activateLocation(locationId);
        activated = true;
        await _api.clearToken();
        await _saveSession(username: value['username'] as String,
            loginId: value['login_id'] as int, employeeId: value['employee_id'] as int,
            locationId: locationId, locationName: value['location_name'] as String,
            validUntil: DateTime.parse(value['valid_until'] as String), onlineAuthenticated: false);
        await _mode.initializeForLogin(offline: true);
        await _sync.initialize();
        _sync.enableSession();
        return true;
      }

      // Fresh online login always uses the API.

      await _prepareLookup();

      final result = await _repository.submitLogin(
        userName.trim(),
        password,
        locationId,
      );

      // Use the authenticated values returned
      // by the API, not local user/device binding.

      if (result.locationId != locationId || _userKey(result.username) != _userKey(userName)) {
        throw StateError('Login response does not match the selected user/location.');
      }
      final authenticatedLocation = result.locationId;

      final authenticatedUser =
          result.username;

      final loginId = result.loginId;
      final employeeId = result.employeeId;
      final locationName = result.locationName;


      final now = DateTime.now().toUtc();

      final validUntil =
      now.add(_offlineValidity);

      // Stop previous background synchronization.

      await _sync.disableSession();

      // Activate the authenticated location database.

      await AppDatabase.activateLocation(
        authenticatedLocation,
      );

      activated = true;

      await _api.clearToken();

      // Save login details securely.

      await _saveOfflineCredential(
        username: authenticatedUser,
        password: password,
        loginId: loginId,
        employeeId: employeeId,
        locationId: authenticatedLocation,
        locationName: locationName,
        validUntil: validUntil,
      );

      // Save the active session.

      await _saveSession(
        username: authenticatedUser,
        loginId: loginId,
        employeeId: employeeId,
        locationId: authenticatedLocation,
        locationName: locationName,
        validUntil: validUntil,
      );

      // Every successful production login
      // starts in Online Mode.

      await _mode.initializeForLogin();

      _api.setNetworkEnabled(true);

      await _sync.initialize();

      _sync.enableSession();

      return true;
    } on ApiException catch (error) {
      _lastError = error.message;

      if (activated) {
        await _rollbackLogin();
      }

      return false;
    } catch (error) {
      _lastError = error is StateError
          ? error.message.toString()
          : 'Unable to login. Please try again.';

      if (activated) {
        await _rollbackLogin();
      }

      return false;
    } finally {
      _isAuthenticating = false;
    }
  }

  // ====================================================
  // LOGIN FAILURE CLEANUP
  // ====================================================

  static Future<void> _rollbackLogin() async {
    await _sync.disableSession();

    await _storage.delete(
      key: _sessionKey,
    );

    await _api.clearToken();

    await AppDatabase.deactivateLocation();

    _developmentSession = false;
  }

  // ====================================================
  // SAVE OFFLINE LOGIN DETAILS
  // ====================================================

  static Future<void> _saveOfflineCredential({
    required String username,
    required String password,
    required int loginId,
    required int employeeId,
    required int locationId,
    required String locationName,
    required DateTime validUntil,
  }) async {
    final salt = _generateSalt();

    final passwordHash = await _hashPassword(
      password,
      salt,
    );

    final credentials = await _credentials();
    credentials[_credentialId(username, locationId)] = {
        'username': username,
        'full_name': username,
        'role': 'user',
        'login_id': loginId,
        'server_id': loginId.toString(),
        'employee_id': employeeId,
        'location_id': locationId,
        'location_name': locationName,
        'salt': base64Encode(salt),
        'password_hash': passwordHash,
        'valid_until':
        validUntil.toUtc().toIso8601String(),
    };
    await _storage.write(key: _offlineCacheKey, value: jsonEncode(credentials));
  }

  // ====================================================
  // SAVE ACTIVE SESSION
  // ====================================================

  static Future<void> _saveSession({
    required String username,
    required int loginId,
    required int employeeId,
    required int locationId,
    required String locationName,
    required DateTime validUntil,
    bool onlineAuthenticated = true,
  }) async {
    await _storage.write(
      key: _sessionKey,
      value: jsonEncode({
        'username': username,
        'full_name': username,
        'role': 'user',
        'login_id': loginId,
        'server_id': loginId.toString(),
        'employee_id': employeeId,
        'location_id': locationId,
        'location_name': locationName,
        'online_authenticated': onlineAuthenticated,
        'valid_until':
        validUntil.toUtc().toIso8601String(),
        'login_at':
        DateTime.now().toUtc().toIso8601String(),
      }),
    );
  }

  // ====================================================
  // READ SECURE JSON
  // ====================================================

  static Future<Map<String, dynamic>?> _readJson(
      String key,
      ) async {
    final value = await _storage.read(
      key: key,
    );

    if (value == null || value.isEmpty) {
      return null;
    }

    try {
      final decoded = jsonDecode(value);

      if (decoded is Map<String, dynamic>) {
        return decoded;
      }

      return null;
    } on FormatException {
      return null;
    }
  }

  static Future<Map<String, dynamic>?>
  _readSession() async {
    return _readJson(_sessionKey);
  }

  // ====================================================
  // CHECK ACTIVE SESSION
  // ====================================================

  static Future<bool> isLoggedIn() async {
    if (ApiConfig.isDevelopmentMode) {
      return _developmentSession;
    }

    final session = await _readSession();

    if (session == null) {
      return false;
    }

    final locationId = int.tryParse(
      session['location_id']?.toString() ?? '',
    );

    final loginId = int.tryParse(
      session['login_id']?.toString() ??
          session['server_id']?.toString() ??
          '',
    );

    final username =
        session['username']?.toString() ?? '';

    final validUntil = DateTime.tryParse(
      session['valid_until']?.toString() ?? '',
    );

    // Restore only a currently cached, valid previously authenticated identity.
    // A successful location refresh can revoke the stored verifier.
    if (locationId == null || username.isEmpty) return false;
    final credential = (await _credentials())[_credentialId(username, locationId)];
    if (credential is! Map || !_validCredential(credential)) return false;

    return locationId > 0 &&
        loginId != null &&
        loginId > 0 &&
        username.isNotEmpty &&
        validUntil != null &&
        DateTime.now().isBefore(validUntil);
  }

  // ====================================================
  // RESTORE SESSION
  // ====================================================

  static Future<bool> restoreSession() async {
    _lastError = null;

    try {
      await _mode.initialize();

      await _sync.disableSession();

      if (!await isLoggedIn()) {
        return false;
      }

      final locationId = await getLocationId();

      if (locationId == null) {
        return false;
      }

      await AppDatabase.activateLocation(
        locationId,
      );

      await _mode.initialize();

      await _sync.initialize();

      // Restore the locally validated session; no remote token contract.
      await _api.clearToken();
      _api.setNetworkEnabled(_mode.isOnline);
      _sync.enableSession();

      return true;
    } on ApiException catch (error) {
      _lastError = error.message;

      await _sync.disableSession();

      if (error.isUnauthorized) {
        await _api.clearToken();
      }

      if (AppDatabase.hasActiveLocation) {
        await AppDatabase.deactivateLocation();
      }

      return false;
    } catch (_) {
      _lastError = 'Unable to restore session.';

      await _sync.disableSession();

      if (AppDatabase.hasActiveLocation) {
        await AppDatabase.deactivateLocation();
      }

      return false;
    }
  }

  // ====================================================
  // USER DETAILS
  // ====================================================

  static Future<String?> getUserName() async {
    if (_developmentSession) {
      return 'admin';
    }

    final session = await _readSession();

    return session?['username']?.toString();
  }

  static Future<String?> getFullName() async {
    if (_developmentSession) {
      return 'Development Admin';
    }

    final session = await _readSession();

    return session?['full_name']?.toString();
  }

  static Future<String?> getRole() async {
    if (_developmentSession) {
      return 'admin';
    }

    final session = await _readSession();

    return session?['role']?.toString();
  }

  // ====================================================
  // LOGIN ID
  // ====================================================

  static Future<int?> getLoginId() async {
    if (_developmentSession) {
      return 1;
    }

    final session = await _readSession();

    return int.tryParse(
      session?['login_id']?.toString() ??
          session?['server_id']?.toString() ??
          '',
    );
  }

  // ====================================================
  // LOCATION ID
  // ====================================================

  static Future<int?> getLocationId() async {
    if (_developmentSession) {
      return 2147483647;
    }

    final session = await _readSession();

    return int.tryParse(
      session?['location_id']?.toString() ?? '',
    );
  }

  // ====================================================
  // EMPLOYEE ID AND LOCATION NAME
  // ====================================================

  static Future<int?> getEmployeeId() async {
    // Development login is not a real backend employee.
    if (_developmentSession) return null;

    final session = await _readSession();
    if (session == null) return null;

    final employeeId = int.tryParse(
      session['employee_id']?.toString() ?? '',
    );

    // Never use LoginId as an EmployeeId fallback.
    return employeeId != null && employeeId > 0
        ? employeeId
        : null;
  }

  static Future<String?> getLocationName() async {
    if (_developmentSession) return 'Demo';

    final session = await _readSession();
    final name = session?['location_name'];

    if (name is! String || name.trim().isEmpty) {
      return null;
    }

    return name.trim();
  }

  // ====================================================
  // LOGIN TIME
  // ====================================================

  static Future<DateTime?> getLoginTime() async {
    final session = await _readSession();

    return DateTime.tryParse(
      session?['login_at']?.toString() ?? '',
    )?.toLocal();
  }

  // ====================================================
  // CHECK OFFLINE CREDENTIAL
  // ====================================================

  static Future<bool> hasOfflineCredential() async {
    return (await _credentials()).values.whereType<Map>().any(_validCredential);
  }

  // ====================================================
  // LOGOUT
  // ====================================================

  static Future<void> logout() async {
    if (_isLoggingOut || _isAuthenticating) {
      throw StateError(
        'Authentication operation in progress.',
      );
    }

    _isLoggingOut = true;
    _lastError = null;

    try {
      final refresh = _activeLocationRefresh;
      if (refresh != null) { try { await refresh; } catch (_) {} }
      if (!_developmentSession) {
        if (_mode.isOnline) await _sync.syncBeforeLogout();

        await _sync.disableSession();

      } else {
        await _sync.disableSession();
      }

      await _storage.delete(
        key: _sessionKey,
      );

      await _api.clearToken();

      _developmentSession = false;

      // Database closing will be performed
      // by the updated application lifecycle
      // after screens and subscriptions stop.

      // Never delete business records on logout.
    } on ApiException catch (error) {
      _lastError = error.message;

      rethrow;
    } catch (error) {
      _lastError = error is StateError
          ? error.message.toString()
          : 'Unable to logout. Please try again.';

      rethrow;
    } finally {
      _isLoggingOut = false;
    }
  }
}
