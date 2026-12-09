import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_mode_service.dart';
import '../database/app_database.dart';
import '../services/auth_service.dart';
import '../sync/sync_service.dart';
import '../network/api_exception.dart';
import '../sync/sync_controller.dart';
import 'sync_status_popup.dart';

class OnlineOfflineButton extends StatefulWidget {
  const OnlineOfflineButton({super.key});

  @override
  State<OnlineOfflineButton> createState() =>
      _OnlineOfflineButtonState();
}

class _OnlineOfflineButtonState
    extends State<OnlineOfflineButton>
    with SingleTickerProviderStateMixin {
  final AppModeService _mode =
      AppModeService.instance;

  late final SyncController _syncController;

  late final AnimationController _rotationController;

  final LayerLink _layerLink = LayerLink();

  final GlobalKey _buttonKey = GlobalKey();

  OverlayEntry? _overlayEntry;

  Timer? _hoverTimer;
  Timer? _closeTimer;

  bool _buttonHovered = false;
  bool _popupHovered = false;
  bool _popupPinned = false;
  bool _dialogOpen = false;
  final SyncService _sync = SyncService.instance;
  bool get _sessionLocked =>
      !AppDatabase.hasActiveLocation ||
          AppDatabase.isSwitchingLocation ||
          AuthService.isLoggingOut ||
          _sync.isDrainingForLogout ||
          _mode.isSwitching || !_mode.isInitialized;

  static const Color onlineColor =
  Color(0xFF16A34A);

  static const Color offlineColor =
  Color(0xFF64748B);

  // ====================================================
  // INITIALIZE
  // ====================================================

  @override
  void initState() {
    super.initState();

    _syncController = SyncController();

    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );

    _syncController.addListener(_onSyncChanged);

    _mode.addListener(_onModeChanged);

    _updateAnimation();
  }

  // ====================================================
  // SYNC ANIMATION
  // ====================================================

  void _onSyncChanged() {
    if (!mounted) return;

    _updateAnimation();

    setState(() {});
  }

  void _onModeChanged() {
    if (!mounted) return;

    _updateAnimation();

    if (_mode.isOffline || _sessionLocked) {
      _hidePopup();
    }

    setState(() {});
  }

  void _updateAnimation() {
    final shouldAnimate =
        _mode.isOnline &&
            _syncController.isRunning;

    if (shouldAnimate) {
      if (!_rotationController.isAnimating) {
        _rotationController.repeat();
      }
    } else {
      _rotationController.stop();
      _rotationController.reset();
    }
  }

  // ====================================================
  // MOUSE HOVER
  // ====================================================

  void _onButtonEnter() {
    _buttonHovered = true;

    _closeTimer?.cancel();
    _hoverTimer?.cancel();

    if (!_mode.isOnline) return;

    _hoverTimer = Timer(
      const Duration(milliseconds: 350),
          () {
        if (!mounted || !_buttonHovered) return;

        _showPopup();
      },
    );
  }

  void _onButtonExit() {
    _buttonHovered = false;

    _hoverTimer?.cancel();

    _scheduleClose();
  }

  void _scheduleClose() {
    _closeTimer?.cancel();

    _closeTimer = Timer(
      const Duration(milliseconds: 250),
          () {
        if (!_buttonHovered &&
            !_popupHovered &&
            !_popupPinned) {
          _hidePopup();
        }
      },
    );
  }

  // ====================================================
  // SHOW SYNC POPUP
  // ====================================================

  void _showPopup({bool pinned = false}) {
    if (!mounted ||
        !_mode.isOnline ||
        _dialogOpen || _sessionLocked) {
      return;
    }

    _closeTimer?.cancel();

    if (pinned) {
      _popupPinned = true;
    }

    if (_overlayEntry != null) return;

    final overlay = Overlay.of(context);

    final buttonBox =
    _buttonKey.currentContext?.findRenderObject();

    final overlayBox =
    overlay.context.findRenderObject();

    if (buttonBox is! RenderBox ||
        overlayBox is! RenderBox) {
      return;
    }

    final buttonPosition = buttonBox.localToGlobal(
      Offset.zero,
      ancestor: overlayBox,
    );

    final spaceBelow =
        overlayBox.size.height -
            buttonPosition.dy -
            buttonBox.size.height;

    final spaceAbove = buttonPosition.dy;

    final openAbove =
        spaceBelow < 430 &&
            spaceAbove > spaceBelow;

    final availableHeight =
        (openAbove ? spaceAbove : spaceBelow) - 16;

    final popupWidth = overlayBox.size.width < 346
        ? overlayBox.size.width - 16
        : 330.0;

    if (availableHeight <= 0 || popupWidth <= 0) {
      return;
    }

    final desiredLeft =
        buttonPosition.dx +
            buttonBox.size.width -
            popupWidth;

    final maxLeft =
        overlayBox.size.width - popupWidth - 8;

    final actualLeft = desiredLeft
        .clamp(8.0, maxLeft < 8 ? 8.0 : maxLeft)
        .toDouble();

    final horizontalOffset =
        actualLeft - desiredLeft;

    _overlayEntry = OverlayEntry(
      builder: (overlayContext) {
        return Positioned(
          width: popupWidth,
          child: CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: openAbove
                ? Alignment.topRight
                : Alignment.bottomRight,
            followerAnchor: openAbove
                ? Alignment.bottomRight
                : Alignment.topRight,
            offset: Offset(
              horizontalOffset,
              openAbove ? -8 : 8,
            ),
            child: MouseRegion(
              onEnter: (_) {
                _popupHovered = true;
                _closeTimer?.cancel();
              },
              onExit: (_) {
                _popupHovered = false;
                _scheduleClose();
              },
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: availableHeight,
                ),
                child: SingleChildScrollView(
                  child: SyncStatusPopup(
                    controller: _syncController,
                    onClose: _hidePopup,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    overlay.insert(_overlayEntry!);
  }

  // ====================================================
  // HIDE POPUP
  // ====================================================

  void _hidePopup() {
    _hoverTimer?.cancel();
    _closeTimer?.cancel();

    _overlayEntry?.remove();
    _overlayEntry?.dispose();

    _overlayEntry = null;

    _popupHovered = false;
    _popupPinned = false;
  }

  // ====================================================
  // LONG PRESS
  // ====================================================

  void _onLongPress() {
    if (_mode.isOffline) return;

    if (_popupPinned) {
      _hidePopup();
    } else {
      _showPopup(pinned: true);
    }
  }

  // ====================================================
  // MODE SWITCH CONFIRMATION
  // ====================================================

  Future<void> _changeMode() async {
    if (_sessionLocked || _dialogOpen) {
      return;
    }

    _hidePopup();

    setState(() => _dialogOpen = true);

    final switchToOnline = _mode.isOffline;

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          final theme = Theme.of(dialogContext);

          final color = switchToOnline
              ? onlineColor
              : offlineColor;

          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            title: Row(
              children: [
                Container(
                  height: 44,
                  width: 44,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius:
                    BorderRadius.circular(13),
                  ),
                  child: Icon(
                    switchToOnline
                        ? Icons.wifi_rounded
                        : Icons.wifi_off_rounded,
                    color: color,
                  ),
                ),

                const SizedBox(width: 12),

                Expanded(
                  child: Text(
                    switchToOnline
                        ? 'Switch to Online?'
                        : 'Switch to Offline?',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment:
                CrossAxisAlignment.start,
                children: [
                  Text(
                    switchToOnline
                        ? 'Background synchronization '
                        'will start automatically. '
                        'You can continue billing '
                        'without waiting for the server.'
                        : "Latest products and today's bills will be downloaded before switching Offline. New records will be saved locally.",
                    style: theme.textTheme.bodyMedium,
                  ),

                  const SizedBox(height: 14),

                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.08),
                      borderRadius:
                      BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.storage_rounded,
                          color: color,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'Your local data will '
                                'remain available.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext, false);
                },
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: color,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  Navigator.pop(dialogContext, true);
                },
                icon: Icon(
                  switchToOnline
                      ? Icons.wifi_rounded
                      : Icons.wifi_off_rounded,
                  size: 18,
                ),
                label: Text(
                  switchToOnline
                      ? 'Go Online'
                      : 'Go Offline',
                ),
              ),
            ],
          );
        },
      );

      if (!mounted || confirmed != true || _sessionLocked) return;

      final success = switchToOnline
          ? await _mode.switchToOnline()
          : await _mode.switchToOffline();

      if (!mounted) return;

      if (!success) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(
          SnackBar(
            content: Text(
              _mode.lastError ??
                  'Unable to change application mode.',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(
        const SnackBar(
          content: Text(
            'Unable to change application mode.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
  }

  // ====================================================
  // BUILD BUTTON
  // ====================================================

  @override
  Widget build(BuildContext context) {
    final isOnline = _mode.isOnline;

    final isSyncing =
        isOnline && _syncController.isRunning;

    final color =
    isOnline ? onlineColor : offlineColor;

    final remaining =
        _syncController.remaining;

    final disabled = _sessionLocked || _dialogOpen;

    return CompositedTransformTarget(
      key: _buttonKey,
      link: _layerLink,
      child: MouseRegion(
        cursor: disabled
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onEnter: (_) => _onButtonEnter(),
        onExit: (_) => _onButtonExit(),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: disabled ? null : _changeMode,
            onLongPress: disabled
                ? null
                : _onLongPress,
            child: AnimatedContainer(
              duration:
              const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(
                horizontal: 13,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: color.withValues(alpha: 0.40),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_mode.isSwitching)
                    SizedBox(
                      height: 17,
                      width: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    )
                  else
                    Icon(
                      isOnline
                          ? Icons.wifi_rounded
                          : Icons.wifi_off_rounded,
                      color: color,
                      size: 19,
                    ),

                  const SizedBox(width: 7),

                  Text(
                    isOnline ? 'ONLINE' : 'OFFLINE',
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                    ),
                  ),

                  if (isOnline) ...[
                    const SizedBox(width: 8),

                    RotationTransition(
                      turns: _rotationController,
                      child: Icon(
                        _syncController.isAuthBlocked
                            ? Icons.lock_outline_rounded
                            : _syncController.hasFailed
                            ? Icons.error_outline_rounded
                            : isSyncing
                            ? Icons.sync_rounded
                            : remaining > 0
                            ? Icons.cloud_upload_outlined
                            : Icons.cloud_done_outlined,
                        size: 17,
                        color: color,
                      ),
                    ),
                  ],

                  if (remaining > 0) ...[
                    const SizedBox(width: 7),

                    Container(
                      padding:
                      const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _syncController.hasFailed
                            ? const Color(0xFFDC2626)
                            : const Color(0xFFD97706),
                        borderRadius:
                        BorderRadius.circular(8),
                      ),
                      child: Text(
                        remaining > 999
                            ? '999+'
                            : '$remaining',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ====================================================
  // DISPOSE
  // ====================================================

  @override
  void dispose() {
    _hidePopup();

    _mode.removeListener(_onModeChanged);

    _syncController.removeListener(_onSyncChanged);

    _syncController.dispose();

    _rotationController.dispose();

    super.dispose();
  }
}