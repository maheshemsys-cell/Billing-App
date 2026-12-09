import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../core/network/api_config.dart';
import '../core/services/app_mode_service.dart';
import '../core/services/auth_service.dart';
import '../core/sync/sync_controller.dart';
import '../core/widgets/sync_status_popup.dart';
import '../core/widgets/liquid_background.dart';
import '../screens/pos/pos_screen.dart';
import '../screens/products/product_master_screen.dart';
import '../screens/products/product_repository.dart';
import '../screens/bills/bill_list_screen.dart';
import '../screens/dashboard/dashboard_screen.dart';
import '../screens/orders/order_screen.dart';
import 'backup_restore_dialog.dart';
import 'print_manager_dialog.dart';
import '../core/services/print_queue_service.dart';
import '../core/database/app_database.dart';
import 'backup_service.dart';

class AppShell extends StatefulWidget {
  final String userName;
  final bool isDark;
  final VoidCallback onToggleTheme;
  final Future<void> Function() onLogout;

  const AppShell({
    super.key,
    required this.userName,
    required this.isDark,
    required this.onToggleTheme,
    required this.onLogout,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int index = 0;
  bool _orderEntryOpen = false;
  late final List<Widget> pages;
  final _ordersKey = GlobalKey<OrdersScreenState>();
  final _billHistoryKey=GlobalKey<BillListScreenState>();
  final _dashboardKey=GlobalKey<DashboardScreenState>();
  final AppModeService _mode = AppModeService.instance;
  late final SyncController _syncController;
  final MenuController _syncMenu = MenuController();
  Timer? _hoverTimer;
  Timer? _printerTimer;
  bool _refreshingTab = false;
  Future<void> _refreshOnlineTab(int tab) async {
    if (_refreshingTab || !_mode.isOnline || _mode.isSwitching || AuthService.isLoggingOut ||
        !AppDatabase.hasActiveLocation) return;
    _refreshingTab = true;
    try {
      final database = AppDatabase.businessDatabase;
      await AuthService.refreshActiveLocations();
      if (!mounted || !_mode.isOnline || _mode.isSwitching || AuthService.isLoggingOut ||
          !AppDatabase.hasActiveLocation || !identical(database, AppDatabase.businessDatabase)) return;
      if (tab == 1) {
        await _billHistoryKey.currentState?.refresh();
      } else if (tab == 2) {
        await _dashboardKey.currentState?.refresh();
      } else if (tab == 0 || tab == 3) {
        await ProductRepository.instance.refreshFromServer();
        if (tab == 3 && mounted) await _ordersKey.currentState?.refresh();
      }
    } catch (error) {
      if (mounted && _mode.isOnline) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error is StateError ? error.message.toString() : 'Online refresh failed. Showing last saved local data.')));
    } finally { _refreshingTab = false; }
  }
  void _dispatchKitchen() {
    if (!mounted || !AppDatabase.hasActiveLocation || AuthService.isLoggingOut || BackupService.instance.isBusy) return;
    unawaited(PrintQueueService.instance.dispatchKitchen(AppDatabase.businessDatabase));
  }
  bool _changingMode = false;

  final List<IconData> icons = const [
    Icons.point_of_sale_rounded,
    Icons.receipt_long_rounded,
    Icons.dashboard_rounded,
    Icons.assignment_outlined,
    Icons.inventory_2_rounded,
  ];

  final List<String> labels = const [
    'Billing', 'Bill History', 'Dashboard','Orders', 'Products',
  ];

  @override
  void initState() {
    super.initState();
    _syncController = SyncController();
    _printerTimer = Timer.periodic(const Duration(seconds: 5), (_) => _dispatchKitchen());
    WidgetsBinding.instance.addPostFrameCallback((_) => _dispatchKitchen());
    pages = [
      POSHomeScreen(
        userName: widget.userName,
        onOpenSettings: _openSettings,
        modeButtonBuilder: (_) => _buildModeButton(),
        isActive: () => index == 0,
        onOrderEntryChanged: (open) {
          if (mounted && _orderEntryOpen != open) {
            setState(() => _orderEntryOpen = open);
          }
        },
      ),
      BillListScreen(key:_billHistoryKey),
      DashboardScreen(key:_dashboardKey),
      OrdersScreen(key: _ordersKey),
      const ProductMasterScreen(),
    ];
  }


  Future<void> _changeApplicationMode() async {
    if (_changingMode || _mode.isSwitching) return;
    _hoverTimer?.cancel();
    if (_syncMenu.isOpen) _syncMenu.close();
    setState(() => _changingMode = true);
    try {
      final online = _mode.isOnline;
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(online ? 'Switch to Offline Mode?' : 'Switch to Online Mode?'),
          content: Text(online
              ? 'New API requests will stop. Local billing and saved data remain available.'
              : ApiConfig.billingApiReady
              ? 'Background synchronization will resume.'
              : 'Products will refresh. Pending bills remain stored locally.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Switch')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final success = online
          ? await _mode.switchToOffline()
          : await _mode.switchToOnline();
      if (!success) throw StateError(_mode.lastError ?? 'Unable to change application mode.');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error is StateError ? error.message.toString() : 'Unable to change application mode.')),
        );
      }
    } finally {
      if (mounted) setState(() => _changingMode = false);
    }
  }

  Widget _buildModeButton() {
    final menu = _syncMenu;
    return ListenableBuilder(
      listenable: _syncController,
      builder: (context, child) {
        final online = _mode.isOnline;
        final disabled = _changingMode || _mode.isSwitching;
        final color = online ? const Color(0xFF16A34A) : const Color(0xFFD97706);
        final remaining = _syncController.remaining;
        return MenuAnchor(
          controller: menu,
          alignmentOffset: const Offset(0, 6),
          style: const MenuStyle(padding: WidgetStatePropertyAll(EdgeInsets.zero)),
          menuChildren: [
            SyncStatusPopup(controller: _syncController, onClose: menu.close),
          ],
          builder: (context, controller, child) => MouseRegion(
            onEnter: (_) {
              _hoverTimer?.cancel();
              if (online && !disabled) {
                _hoverTimer = Timer(const Duration(milliseconds: 400), () {
                  if (mounted && _mode.isOnline && !_changingMode && !_mode.isSwitching && !controller.isOpen) {
                    controller.open();
                  }
                });
              }
            },
            onExit: (_) => _hoverTimer?.cancel(),
            child: OutlinedButton.icon(
              onPressed: disabled ? null : _changeApplicationMode,
              onLongPress: online && !disabled ? () {
                _hoverTimer?.cancel();
                if (!controller.isOpen) controller.open();
              } : null,
              style: OutlinedButton.styleFrom(foregroundColor: color, side: BorderSide(color: color.withValues(alpha: .45))),
              icon: _syncController.isRunning
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(online ? Icons.wifi_rounded : Icons.wifi_off_rounded, size: 18),
              label: Text('${online ? 'ONLINE' : 'OFFLINE'}${online && remaining > 0 ? ' ($remaining)' : ''}'),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _hoverTimer?.cancel();
    _printerTimer?.cancel();
    _syncController.dispose();
    super.dispose();
  }

  // Shared visual format for the Settings cards only.
  Color _settingsCardColor(ThemeData theme) =>
      theme.brightness == Brightness.dark
          ? const Color(0xFF14251C)
          : const Color(0xFFCADBDD);

  Widget _settingsTile({
    required ThemeData theme,
    required IconData icon,
    required String title,
    required Widget subtitle,
    VoidCallback? onTap,
    Widget? trailing,
    bool enabled = true,
  }) {
    final scheme = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .55)),
    );

    return Material(
      color: _settingsCardColor(theme),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: enabled ? .12 : .06),
                  borderRadius: BorderRadius.circular(15),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 28,
                  color: enabled ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurface.withValues(alpha: enabled ? 1 : .55),
                      ),
                    ),
                    const SizedBox(height: 4),
                    DefaultTextStyle(
                      style: (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
                        color: scheme.onSurface.withValues(alpha: enabled ? .66 : .48),
                        height: 1.25,
                      ),
                      child: subtitle,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              trailing ?? Icon(
                Icons.chevron_right_rounded,
                size: 24,
                color: enabled ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSettings({
    Future<void> Function()? onManageTables,
  }) async {
    if (!mounted) return;

    final locationNameFuture = AuthService.getLocationName();

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.48),
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final scheme = theme.colorScheme;
        final dark = theme.brightness == Brightness.dark;

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: dark
                          ? [
                        const Color(0xFF202B35).withValues(alpha: .98),
                        const Color(0xFF111A24).withValues(alpha: .97),
                      ]
                          : [
                        Colors.white.withValues(alpha: .97),
                        const Color(0xFFEAF5ED).withValues(alpha: .96),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: dark ? .18 : .65),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: .18),
                        blurRadius: 35,
                        offset: const Offset(0, -8),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Drag Handle
                          Container(
                            width: 42,
                            height: 5,
                            decoration: BoxDecoration(
                              color: scheme.onSurface.withValues(alpha: .22),
                              borderRadius: BorderRadius.circular(20),
                            ),
                          ),

                          const SizedBox(height: 22),

                          // Header
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Settings',
                                      style: theme.textTheme.headlineSmall?.copyWith(
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: -.6,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Manage your account and preferences',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurface.withValues(alpha: .58),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Material(
                                color: scheme.surfaceContainerHighest
                                    .withValues(alpha: .65),
                                shape: const CircleBorder(),
                                child: IconButton(
                                  onPressed: () => Navigator.pop(sheetContext),
                                  icon: const Icon(Icons.close_rounded),
                                  tooltip: 'Close',
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 22),

                          // Profile Card
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              color: _settingsCardColor(theme),
                              border: Border.all(
                                color: scheme.outlineVariant.withValues(alpha: .55),
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 96,
                                  height: 90,
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF7FAFA),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: scheme.outlineVariant.withValues(alpha: .55),
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: scheme.shadow.withValues(alpha: .08),
                                        blurRadius: 10,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: Image.asset(
                                    'assets/images/logo.png',
                                    fit: BoxFit.contain,
                                    errorBuilder: (context, error, stackTrace) => Icon(
                                      Icons.receipt_long_rounded,
                                      color: scheme.primary,
                                      size: 36,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.userName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleMedium?.copyWith(
                                          fontWeight: FontWeight.w900,
                                          color: scheme.onSurface,
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.verified_rounded,
                                            size: 14,
                                            color: scheme.primary,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            'Signed in',
                                            style: theme.textTheme.bodySmall?.copyWith(
                                              color: scheme.onSurface.withValues(alpha: .6),
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Icon(
                                            Icons.location_on_outlined,
                                            size: 16,
                                            color: scheme.primary,
                                          ),
                                          const SizedBox(width: 5),
                                          Expanded(
                                            child: FutureBuilder<String?>(
                                              future: locationNameFuture,
                                              builder: (context, snapshot) {
                                                final loading = snapshot.connectionState !=
                                                    ConnectionState.done;
                                                final location = snapshot.data;
                                                final label = loading
                                                    ? 'Loading location...'
                                                    : location != null && location.isNotEmpty
                                                    ? location
                                                    : 'Location unavailable. Please log in again.';
                                                return Text(
                                                  label,
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: theme.textTheme.bodySmall?.copyWith(
                                                    color: scheme.onSurface,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.arrow_forward_ios_rounded,
                                  size: 15,
                                  color: scheme.onSurface.withValues(alpha: .4),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 18),

                          // Appearance Section
                          Row(
                            children: [
                              Icon(
                                Icons.palette_rounded,
                                size: 19,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 9),
                              Text(
                                'APPEARANCE',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.2,
                                  color: scheme.onSurface.withValues(alpha: .58),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 12),

                          // All Settings options share the same visual format.
                          _settingsTile(
                            theme: theme,
                            icon: widget.isDark
                                ? Icons.dark_mode_rounded
                                : Icons.light_mode_rounded,
                            title: 'Dark Mode',
                            subtitle: Text(widget.isDark
                                ? 'Dark theme is active'
                                : 'Light theme is active'),
                            trailing: Switch.adaptive(
                              value: widget.isDark,
                              activeTrackColor: scheme.primary,
                              onChanged: (_) {
                                Navigator.pop(sheetContext);
                                widget.onToggleTheme();
                              },
                            ),
                          ),
                          const SizedBox(height: 12),

                          // Table management uses the existing POS dialog.
                          if (onManageTables != null) ...[
                            _settingsTile(
                              theme: theme,
                              icon: Icons.table_restaurant_outlined,
                              title: 'Manage Tables',
                              subtitle: const Text('Add, edit or delete tables'),
                              onTap: () async {
                                await onManageTables();
                              },
                            ),
                            const SizedBox(height: 12),
                          ],

                          ListenableBuilder(
                            listenable: _mode,
                            builder: (context, _) => _settingsTile(
                              theme: theme,
                              icon: Icons.backup_outlined,
                              title: 'Backup & Restore',
                              subtitle: Text(_mode.canBackupRestore
                                  ? 'Export or import local data'
                                  : 'Available in Offline mode only'),
                              enabled: _mode.canBackupRestore,
                              onTap: !_mode.canBackupRestore ? null : () async {
                                await showDialog<void>(
                                  context: sheetContext,
                                  barrierDismissible: false,
                                  builder: (_) => const BackupRestoreDialog(),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 12),
                          _settingsTile(
                            theme: theme,
                            icon: Icons.print_outlined,
                            title: 'Printer Settings & Print Manager',
                            subtitle: StreamBuilder<List<({String key, Map<String, dynamic> job})>>(
                              stream: PrintQueueService.instance.watch(AppDatabase.businessDatabase),
                              builder: (context, snapshot) {
                                final pending = snapshot.data?.where((e) => ['pending','unknown','restored','submitting'].contains(e.job['state'])).length ?? 0;
                                return Text('Kitchen KOT, customer invoices and recovery • $pending pending');
                              },
                            ),
                            onTap: () => showDialog<void>(
                              context: sheetContext,
                              barrierDismissible: false,
                              builder: (_) => const PrintManagerDialog(),
                            ),
                          ),
                          const SizedBox(height: 18),
                          // Account Section
                          Row(
                            children: [
                              Icon(
                                Icons.manage_accounts_rounded,
                                size: 19,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 9),
                              Text(
                                'ACCOUNT',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.2,
                                  color: scheme.onSurface.withValues(alpha: .58),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 12),

                          // Logout Button
                          SizedBox(
                            width: double.infinity,
                            height: 54,
                            child: FilledButton.icon(
                              onPressed: () async {
                                Navigator.pop(sheetContext);
                                if (!mounted) return;

                                final confirm = await showDialog<bool>(
                                  context: context,
                                  builder: (dialogContext) => AlertDialog(
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(22),
                                    ),
                                    icon: Icon(
                                      Icons.logout_rounded,
                                      color: scheme.error,
                                      size: 32,
                                    ),
                                    title: const Text('Logout?'),
                                    content: const Text(
                                      'Are you sure you want to logout?',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(dialogContext, false),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: scheme.error,
                                        ),
                                        onPressed: () =>
                                            Navigator.pop(dialogContext, true),
                                        child: const Text('Logout'),
                                      ),
                                    ],
                                  ),
                                );

                                if (confirm == true && mounted) {
                                  final orderReady = await _ordersKey.currentState?.confirmBeforeLogout() ?? true;
                                  if (!orderReady || !mounted) return;
                                  await widget.onLogout();
                                }
                              },
                              icon: const Icon(Icons.logout_rounded, size: 20),
                              label: const Text(
                                'Logout',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                  letterSpacing: .3,
                                ),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: scheme.error.withValues(alpha: .10),
                                foregroundColor: scheme.error,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(17),
                                  side: BorderSide(
                                    color: scheme.error.withValues(alpha: .28),
                                  ),
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 10),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }


  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = widget.isDark;

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const LiquidBackground(),
          Column(
            children: [
              Expanded(child: IndexedStack(index: index, children: pages)),
            ],
          ),
        ],
      ),
      bottomNavigationBar: index == 0 && _orderEntryOpen
          ? null
          : _buildBottomNavigation(scheme, dark),
    );
  }

  Widget _buildBottomNavigation(ColorScheme scheme, bool dark) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(32),
                color: scheme.surface.withValues(alpha: dark ? 0.82 : 0.62),
                border: Border.all(
                  color: scheme.onSurface.withValues(alpha: dark ? 0.16 : 0.55),
                  width: 1.4,
                ),
                boxShadow: [
                  BoxShadow(
                    color: scheme.shadow.withValues(alpha: dark ? 0.30 : 0.10),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final tabWidth = constraints.maxWidth / icons.length;
                  final slideAlignment = icons.length <= 1
                      ? 0.0
                      : -1.0 + (2.0 * index / (icons.length - 1));

                  return Stack(
                    children: [
                      // One shared indicator glides between tabs like iOS.
                      Positioned.fill(
                        child: AnimatedAlign(
                          alignment: Alignment(slideAlignment, 0),
                          duration: const Duration(milliseconds: 420),
                          curve: Curves.easeInOutCubic,
                          child: SizedBox(
                            width: tabWidth,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(25),
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      scheme.primary.withValues(alpha: 0.88),
                                      scheme.primary,
                                      scheme.primary.withValues(alpha: 0.72),
                                    ],
                                  ),
                                  border: Border.all(
                                    color: scheme.onPrimary.withValues(alpha: 0.75),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: scheme.primary.withValues(alpha: 0.35),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: List.generate(icons.length, (i) {
                          final selected = index == i;

                          return Expanded(
                            child: GestureDetector(
                              onTap: () {
                                _hoverTimer?.cancel();
                                if (_syncMenu.isOpen) _syncMenu.close();
                                setState(() => index = i);
                                if (i == 3 && !_mode.isOnline) unawaited(_ordersKey.currentState?.refresh() ?? Future<void>.value());
                                unawaited(_refreshOnlineTab(i));
                              },
                              behavior: HitTestBehavior.opaque,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                  vertical: 11,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AnimatedScale(
                                      scale: selected ? 1.08 : 1.0,
                                      duration: const Duration(milliseconds: 300),
                                      curve: Curves.easeOutCubic,
                                      child: Icon(
                                        icons[i],
                                        size: 23,
                                        color: selected
                                            ? scheme.onPrimary
                                            : scheme.onSurface.withValues(alpha: 0.72),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    AnimatedDefaultTextStyle(
                                      duration: const Duration(milliseconds: 280),
                                      curve: Curves.easeOutCubic,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: selected
                                            ? FontWeight.bold
                                            : FontWeight.w600,
                                        color: selected
                                            ? scheme.onPrimary
                                            : scheme.onSurface.withValues(alpha: 0.78),
                                      ),
                                      child: Text(
                                        labels[i],
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
