import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/services/app_mode_service.dart';
import '../../core/network/api_exception.dart';
import '../../core/widgets/liquid_background.dart';
import 'login_controller.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.onLoginSuccess,
  });

  final ValueChanged<String> onLoginSuccess;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final GlobalKey<FormState> _formKey =
  GlobalKey<FormState>();

  final LoginController _controller = LoginController();
  String? _username;
  List<String> _users = [];
  bool _fetchingLocations = false;
  int _request = 0;

  final TextEditingController _passController =
  TextEditingController();

  List<({int id, String name, String location})> _locations = [];
  int? _selectedLocationId;
  final FocusNode _locationFocus = FocusNode();

  final FocusNode _userFocus = FocusNode();
  final FocusNode _passFocus = FocusNode();

  final AppModeService _mode =
      AppModeService.instance;

  bool _obscure = true;
  bool _loading = false;
  bool _offlineLogin = false;
  int _modeRevision = 0;
  bool _initializing = true;

  String? _error;

  // ====================================================
  // INITIALIZATION
  // ====================================================

  @override
  void initState() {
    super.initState();

    _initialize();
  }

  Future<void> _initialize() async {
    try {
      await _mode.initialize();
      final users = await _controller.fetchUsernames(offline: _offlineLogin);
      if (!mounted) return;
      setState(() {
        _users = users.toSet().toList();
        _error = _offlineLogin && _users.isEmpty ? 'First successful online login is required on this PC.' : null;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = error is ApiException ? error.message : 'Unable to load usernames. Check connection and retry.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _initializing = false;
        });

        _userFocus.requestFocus();
      }
    }
  }

  // ====================================================
  // LOGIN
  // ====================================================

  Future<void> _changeLoginMode(bool offline) async {
    if (_loading || _initializing || _fetchingLocations || _offlineLogin == offline) return;
    setState(() {
      _offlineLogin = offline;
      _modeRevision++;
      _request++;
      _username = null;
      _users = [];
      _locations = [];
      _selectedLocationId = null;
      _passController.clear();
      _error = null;
      _initializing = true;
    });
    await _initialize();
  }

  Future<void> _login() async {
    if (_loading ||
        _fetchingLocations || _username == null || _selectedLocationId == null ||
        _initializing ||
        _mode.isSwitching ||
        !_mode.isInitialized) {
      return;
    }


    if (_formKey.currentState?.validate() != true) return;

    final locationId = _selectedLocationId!;
    FocusScope.of(context).unfocus();

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final success = await _controller.login(
        _username!,
        _passController.text,
        locationId: locationId,
        offline: _offlineLogin,
      );

      if (!mounted) return;

      if (!success) {
        setState(() {
          _error = _controller.error ??
              'Invalid username or password.';
        });

        _passFocus.requestFocus();

        return;
      }

      final username =
      await _controller.getUserName();

      if (!mounted) return;

      _passController.clear();

      widget.onLoginSuccess(
        username ?? _username!,
      );
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = error is ApiException ? error.message :
        _controller.error ?? 'Unable to login. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  // ====================================================
  // CLEAR ERROR
  // ====================================================

  void _clearError() {
    if (_error == null) return;

    setState(() {
      _error = null;
    });
  }

  // ====================================================
  // INPUT DECORATION
  // ====================================================

  InputDecoration _inputDecoration({
    required String label,
    required String hint,
    required IconData icon,
    Widget? suffixIcon,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return InputDecoration(
      labelText: label,
      hintText: hint,

      prefixIcon: Icon(
        icon,
        size: 21,
        color: scheme.primary,
      ),

      suffixIcon: suffixIcon,

      filled: true,

      fillColor: scheme.surfaceContainerHighest
          .withValues(alpha: 0.35),

      contentPadding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 17,
      ),

      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: scheme.onSurfaceVariant,
      ),

      hintStyle: TextStyle(
        fontSize: 13,
        color: scheme.onSurfaceVariant
            .withValues(alpha: 0.65),
      ),

      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(
          color: scheme.outlineVariant,
        ),
      ),

      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(
          color: scheme.outlineVariant,
        ),
      ),

      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(
          color: scheme.primary,
          width: 1.7,
        ),
      ),

      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(
          color: scheme.error,
        ),
      ),

      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(
          color: scheme.error,
          width: 1.7,
        ),
      ),
    );
  }

  // ====================================================
  // LOGO & HEADER
  // ====================================================

  Widget _buildHeader() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      children: [
        Container(
          width: 110,
          height: 95,

          padding: const EdgeInsets.all(10),

          decoration: BoxDecoration(
            color: scheme.primary.withValues(
              alpha: 0.06,
            ),

            borderRadius: BorderRadius.circular(22),

            border: Border.all(
              color: scheme.primary.withValues(
                alpha: 0.12,
              ),
            ),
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
                color: scheme.primary,
                size: 48,
              );
            },
          ),
        ),

        const SizedBox(height: 20),

        Text(
          'Samarth Billing',

          textAlign: TextAlign.center,

          style: TextStyle(
            fontSize: 27,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
            color: scheme.onSurface,
          ),
        ),

        const SizedBox(height: 6),

        Text(
          'Sign in to your account',

          textAlign: TextAlign.center,

          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  // ====================================================
  // USERNAME FIELD
  // ====================================================

  Widget _buildLocationField() {
    final scheme = Theme.of(context).colorScheme;
    return DropdownButtonFormField<int>(
      key: ValueKey("$_username-$_request"),
      initialValue: _selectedLocationId,
      focusNode: _locationFocus,
      isExpanded: true,
      dropdownColor: scheme.surface,
      borderRadius: BorderRadius.circular(16),
      menuMaxHeight: 320,
      itemHeight: 64,
      icon: Icon(Icons.keyboard_arrow_down_rounded, color: scheme.primary),
      decoration: _inputDecoration(
        label: 'Hotel Location',
        hint: 'Select hotel location',
        icon: Icons.location_on_outlined,
      ),
      selectedItemBuilder: (context) => _locations.map((branch) =>
          Align(
            alignment: Alignment.centerLeft,
            child: Text(branch.name,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                    color: scheme.onSurface)),
          ),
      ).toList(),
      items: _locations.map((branch) => DropdownMenuItem<int>(
        value: branch.id,
        child: Row(children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.storefront_outlined, color: scheme.primary, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(branch.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                      color: scheme.onSurface)),
              if (branch.location.isNotEmpty) Text(branch.location, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ],
          )),
          if (_selectedLocationId == branch.id)
            Icon(Icons.check_circle_outline, size: 18, color: scheme.primary),
        ]),
      )).toList(),
      onChanged: _loading || _initializing || _fetchingLocations || _locations.length == 1 ? null : (id) {
        setState(() { _selectedLocationId = id; _error = null; });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_loading) _passFocus.requestFocus();
        });
      },
      validator: (id) => id == null ? 'Please select hotel location' : null,
    );
  }

  Future<void> _selectUser(String? username) async {
    if (username == null || _loading || _initializing) return;
    final request = ++_request;
    setState(() {
      _username = username;
      _locations = [];
      _selectedLocationId = null;
      _passController.clear();
      _error = null;
      _fetchingLocations = true;
    });
    try {
      final fetched = await _controller.fetchLocations(username, offline: _offlineLogin);
      final locations = {for (final location in fetched) location.id: location}.values.toList();
      if (!mounted || request != _request) return;
      setState(() {
        _locations = locations;
        _selectedLocationId = locations.length == 1 ? locations.first.id : null;
        _fetchingLocations = false;
      });
      if (locations.isEmpty) {
        await showDialog<void>(context: context, builder: (ctx) {
          final colors = Theme.of(ctx).colorScheme;
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            icon: Icon(Icons.location_off_rounded, size: 42, color: colors.error),
            title: const Text('No Location Assigned'),
            content: Text('No hotel location is assigned to $username. Please contact your administrator.', textAlign: TextAlign.center),
            actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Okay'))],
          );
        });
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || request != _request) return;
          (locations.length == 1 ? _passFocus : _locationFocus).requestFocus();
        });
      }
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _fetchingLocations = false;
        _error = error is ApiException ? error.message : 'Unable to load locations. Check connection and retry.';
      });
    }
  }

  Widget _buildUsernameField() {
    final scheme = Theme.of(context).colorScheme;
    return DropdownButtonFormField<String>(
      key: ValueKey(_modeRevision),
      initialValue: _username,
      focusNode: _userFocus,
      isExpanded: true,
      dropdownColor: scheme.surface,
      borderRadius: BorderRadius.circular(16),
      menuMaxHeight: 320,
      decoration: _inputDecoration(label: 'Username', hint: 'Select username', icon: Icons.person_outline_rounded),
      items: _users.map((name) => DropdownMenuItem<String>(value: name,
          child: Text(name, overflow: TextOverflow.ellipsis))).toList(),
      onChanged: _loading || _initializing ? null : _selectUser,
      validator: (value) => value == null ? 'Please select username' : null,
    );
  }

  // ====================================================
  // PASSWORD FIELD
  // ====================================================

  Widget _buildPasswordField() {
    return TextFormField(
      controller: _passController,
      focusNode: _passFocus,

      enabled: !_loading && !_initializing && !_fetchingLocations && _selectedLocationId != null,

      obscureText: _obscure,

      autocorrect: false,
      enableSuggestions: false,

      textInputAction: TextInputAction.done,

      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),

      decoration: _inputDecoration(
        label: 'Password',
        hint: 'Enter your password',
        icon: Icons.lock_outline_rounded,

        suffixIcon: IconButton(
          tooltip: _obscure
              ? 'Show password'
              : 'Hide password',

          onPressed: _loading
              ? null
              : () {
            setState(() {
              _obscure = !_obscure;
            });
          },

          icon: Icon(
            _obscure
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,

            size: 20,
          ),
        ),
      ),

      onChanged: (_) => _clearError(),

      onFieldSubmitted: (_) {
        _login();
      },

      validator: (value) {
        if (value == null || value.isEmpty) {
          return 'Please enter your password';
        }

        return null;
      },
    );
  }

  // ====================================================
  // ERROR MESSAGE
  // ====================================================

  Widget _buildError() {
    final scheme = Theme.of(context).colorScheme;

    if (_error == null) {
      return const SizedBox.shrink();
    }

    return Container(
      width: double.infinity,

      margin: const EdgeInsets.only(top: 15),

      padding: const EdgeInsets.all(12),

      decoration: BoxDecoration(
        color: scheme.error.withValues(alpha: 0.07),

        borderRadius: BorderRadius.circular(11),

        border: Border.all(
          color: scheme.error.withValues(alpha: 0.25),
        ),
      ),

      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,

        children: [
          Icon(
            Icons.error_outline_rounded,
            color: scheme.error,
            size: 20,
          ),

          const SizedBox(width: 9),

          Expanded(
            child: Text(
              _error!,

              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                fontWeight: FontWeight.w500,
                color: scheme.error,
              ),
            ),
          ),

          InkWell(
            onTap: _clearError,

            borderRadius: BorderRadius.circular(20),

            child: Icon(
              Icons.close_rounded,
              color: scheme.error,
              size: 17,
            ),
          ),
        ],
      ),
    );
  }

  // ====================================================
  // LOGIN BUTTON
  // ====================================================

  Widget _buildLoginButton() {
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: _mode,

      builder: (context, child) {
        final disabled =
            _loading ||
                _initializing || _fetchingLocations || _selectedLocationId == null ||
                _mode.isSwitching ||
                !_mode.isInitialized;

        return SizedBox(
          width: double.infinity,
          height: 51,

          child: ElevatedButton(
            onPressed: disabled ? null : _login,

            style: ElevatedButton.styleFrom(
              elevation: 0,

              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,

              disabledBackgroundColor:
              scheme.primary.withValues(alpha: 0.55),

              disabledForegroundColor:
              scheme.onPrimary,

              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),

            child: _loading || _initializing
                ? Row(
              mainAxisAlignment:
              MainAxisAlignment.center,

              children: [
                SizedBox(
                  width: 19,
                  height: 19,

                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: scheme.onPrimary,
                  ),
                ),

                const SizedBox(width: 12),

                Text(
                  _initializing
                      ? 'Initializing...'
                      : 'Signing in...',

                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            )
                : const Row(
              mainAxisAlignment:
              MainAxisAlignment.center,

              children: [
                Icon(
                  Icons.login_rounded,
                  size: 20,
                ),

                SizedBox(width: 9),

                Text(
                  'Login',

                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ====================================================
  // FOOTER
  // ====================================================

  Widget _buildFooter() {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,

          children: [
            Icon(
              Icons.verified_user_outlined,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),

            const SizedBox(width: 6),

            Text(
              'Secure Authentication',

              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),

        const SizedBox(height: 9),

        Text(
          'Samarth Billing System',

          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: scheme.onSurfaceVariant
                .withValues(alpha: 0.75),
          ),
        ),
      ],
    );
  }

  // ====================================================
  // LOGIN CARD
  // ====================================================

  Widget _buildLoginCard() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final isDark =
        theme.brightness == Brightness.dark;

    return Container(
      constraints: const BoxConstraints(
        maxWidth: 440,
      ),

      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),

        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: isDark ? 0.22 : 0.07,
            ),

            blurRadius: 35,
            offset: const Offset(0, 12),
          ),
        ],
      ),

      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),

        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: 18,
            sigmaY: 18,
          ),

          child: Container(
            width: double.infinity,

            padding: const EdgeInsets.all(28),

            decoration: BoxDecoration(
              color: scheme.surface.withValues(
                alpha: isDark ? 0.94 : 0.92,
              ),

              borderRadius: BorderRadius.circular(24),

              border: Border.all(
                color: scheme.outlineVariant
                    .withValues(alpha: 0.65),
              ),
            ),

            child: Form(
              key: _formKey,

              child: Column(
                mainAxisSize: MainAxisSize.min,

                crossAxisAlignment:
                CrossAxisAlignment.stretch,

                children: [
                  _buildHeader(),

                  const SizedBox(height: 25),

                  Row(children: [
                    Expanded(child: ChoiceChip(label: const Text('Online'),
                      selected: !_offlineLogin, onSelected: (_) => _changeLoginMode(false))),
                    const SizedBox(width: 8),
                    Expanded(child: ChoiceChip(label: const Text('Offline'),
                      selected: _offlineLogin, onSelected: (_) => _changeLoginMode(true))),
                  ]),
                  const SizedBox(height: 12),
                  _buildUsernameField(),
                  if (_users.isEmpty && !_initializing)
                    TextButton(onPressed: () { setState(() => _initializing = true); _initialize(); }, child: const Text('Retry usernames')),
                  if (_fetchingLocations)
                    const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
                  if (_locations.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _buildLocationField(),
                  ],
                  if (_username != null && _locations.isEmpty && !_fetchingLocations)
                    TextButton(onPressed: _loading ? null : () => _selectUser(_username), child: const Text('Retry locations')),

                  const SizedBox(height: 16),

                  _buildPasswordField(),

                  _buildError(),

                  const SizedBox(height: 23),

                  _buildLoginButton(),

                  const SizedBox(height: 20),

                  _buildFooter(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ====================================================
  // BUILD
  // ====================================================

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: scheme.surface,

      body: Stack(
        children: [
          const LiquidBackground(),

          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 25,
                ),

                child: _buildLoginCard(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ====================================================
  // DISPOSE
  // ====================================================

  @override
  void dispose() {
    _request++;
    _passController.dispose();

    _locationFocus.dispose();
    _userFocus.dispose();
    _passFocus.dispose();

    super.dispose();
  }
}
