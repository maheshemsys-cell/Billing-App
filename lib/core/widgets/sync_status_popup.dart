import 'package:flutter/material.dart';

import '../sync/sync_controller.dart';
import '../sync/sync_service.dart';
import '../services/app_mode_service.dart';
import '../services/auth_service.dart';
import '../database/app_database.dart';

class SyncStatusPopup extends StatelessWidget {
  const SyncStatusPopup({
    super.key,
    required this.controller,
    required this.onClose,
  });

  final SyncController controller;
  final VoidCallback onClose;

  static const Color pendingColor = Color(0xFFF59E0B);
  static const Color progressColor = Color(0xFF3B82F6);
  static const Color failedColor = Color(0xFFEF4444);
  static const Color syncedColor = Color(0xFF16A34A);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;

        return Material(
          color: Colors.transparent,
          child: Container(
            width: 330,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: scheme.outlineVariant,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: 0.18,
                  ),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                _header(context),

                const SizedBox(height: 14),

                _statusBanner(context),

                const SizedBox(height: 14),

                Row(
                  children: [
                    Expanded(
                      child: _statusCard(
                        context,
                        title: 'Pending',
                        count: controller.pending,
                        color: pendingColor,
                        icon: Icons.schedule_rounded,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _statusCard(
                        context,
                        title: 'In Progress',
                        count: controller.inProgress,
                        color: progressColor,
                        icon: Icons.sync_rounded,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 10),

                Row(
                  children: [
                    Expanded(
                      child: _statusCard(
                        context,
                        title: 'Failed',
                        count: controller.failed,
                        color: failedColor,
                        icon: Icons.error_outline_rounded,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _statusCard(
                        context,
                        title: 'Synced',
                        count: controller.synced,
                        color: syncedColor,
                        icon: Icons.check_circle_outline,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                _progressSection(context),

                const SizedBox(height: 12),

                if (controller.lastSyncAt != null)
                  Text(
                    'Last sync: '
                        '${_formatDate(controller.lastSyncAt!)}',
                    style: theme.textTheme.bodySmall,
                  ),

                if (controller.lastError != null) ...[
                  const SizedBox(height: 10),
                  _errorMessage(context),
                ],

                const SizedBox(height: 14),

                _actionButtons(context),
              ],
            ),
          ),
        );
      },
    );
  }

  // ====================================================
  // HEADER
  // ====================================================

  Widget _header(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Row(
      children: [
        Container(
          height: 42,
          width: 42,
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            Icons.cloud_sync_rounded,
            color: scheme.primary,
            size: 24,
          ),
        ),

        const SizedBox(width: 12),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Synchronization',
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Location ${AppDatabase.activeLocationId ?? "—"} • Background sync',
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),

        IconButton(
          tooltip: 'Close',
          onPressed: onClose,
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );
  }

  // ====================================================
  // CURRENT STATUS
  // ====================================================

  Widget _statusBanner(BuildContext context) {
    Color color;
    IconData icon;

    if (!AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation ||
        AuthService.isLoggingOut ||
        AppModeService.instance.isSwitching ||
        SyncService.instance.isDrainingForLogout) {
      color = Colors.grey;
      icon = Icons.hourglass_top_rounded;
    } else if (controller.isOffline) {
      color = Colors.grey;
      icon = Icons.cloud_off_rounded;
    } else if (controller.isAuthBlocked) {
      color = failedColor;
      icon = Icons.lock_outline_rounded;
    } else if (controller.isRunning) {
      color = progressColor;
      icon = Icons.sync_rounded;
    } else if (controller.hasFailed) {
      color = failedColor;
      icon = Icons.warning_amber_rounded;
    } else if (controller.remaining > 0) {
      color = pendingColor;
      icon = Icons.schedule_rounded;
    } else {
      color = syncedColor;
      icon = Icons.check_circle_outline_rounded;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: color.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        children: [
          if (controller.isRunning)
            SizedBox(
              height: 17,
              width: 17,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: color,
              ),
            )
          else
            Icon(icon, color: color, size: 19),

          const SizedBox(width: 9),

          Expanded(
            child: Text(
              controller.statusLabel,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ====================================================
  // STATUS CARD
  // ====================================================

  Widget _statusCard(
      BuildContext context, {
        required String title,
        required int count,
        required Color color,
        required IconData icon,
      }) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: color.withValues(alpha: 0.22),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 17),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 8),

          Text(
            count.toString(),
            style: TextStyle(
              color: color,
              fontSize: 27,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }

  // ====================================================
  // PROGRESS SECTION
  // ====================================================

  Widget _progressSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Row(
          children: [
            Text(
              'Total Operations',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            const Spacer(),
            Text(
              '${controller.total}',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),

        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: LinearProgressIndicator(
            value: controller.progress
                .clamp(0.0, 1.0)
                .toDouble(),
            minHeight: 7,
            backgroundColor:
            scheme.outlineVariant.withValues(
              alpha: 0.35,
            ),
            valueColor:
            const AlwaysStoppedAnimation<Color>(
              syncedColor,
            ),
          ),
        ),

        const SizedBox(height: 8),

        Row(
          children: [
            Text(
              '${controller.synced} of '
                  '${controller.total} synced',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 11,
              ),
            ),
            const Spacer(),
            Text(
              '${controller.percentage.toStringAsFixed(0)}%',
              style: const TextStyle(
                color: syncedColor,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ====================================================
  // ERROR MESSAGE
  // ====================================================

  Widget _errorMessage(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: failedColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        controller.lastError!,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: failedColor,
          fontSize: 11,
        ),
      ),
    );
  }

  // ====================================================
  // ACTION BUTTONS
  // ====================================================

  Widget _actionButtons(BuildContext context) {
    final canSync =
        AppDatabase.hasActiveLocation &&
            !AppDatabase.isSwitchingLocation &&
            !AuthService.isLoggingOut &&
            !AppModeService.instance.isSwitching &&
            !SyncService.instance.isDrainingForLogout &&
            SyncService.instance.canRun &&
            controller.isOnline &&
            !controller.isRunning &&
            !controller.isAuthBlocked &&
            !controller.isRetrying;

    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: canSync &&
                controller.failed > 0
                ? () async {
              try {
                await controller.retryFailed();
              } catch (_) {
                if (!context.mounted) return;

                ScaffoldMessenger.maybeOf(context)
                    ?.showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Unable to retry failed records.',
                    ),
                  ),
                );
              }
            }
                : null,
            icon: const Icon(
              Icons.replay_rounded,
              size: 16,
            ),
            label: const Text('Retry Failed'),
            style: OutlinedButton.styleFrom(
              foregroundColor: failedColor,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
              ),
            ),
          ),
        ),

        const SizedBox(width: 8),

        Expanded(
          child: FilledButton.icon(
            onPressed: canSync &&
                controller.pending > 0
                ? () async {
              try {
                await controller.syncNow();
              } catch (_) {
                if (!context.mounted) return;

                ScaffoldMessenger.maybeOf(context)
                    ?.showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Unable to start synchronization.',
                    ),
                  ),
                );
              }
            }
                : null,
            icon: const Icon(
              Icons.sync_rounded,
              size: 17,
            ),
            label: const Text('Sync Now'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ====================================================
  // DATE FORMAT
  // ====================================================

  String _formatDate(DateTime date) {
    final local = date.toLocal();

    String two(int value) =>
        value.toString().padLeft(2, '0');

    return '${two(local.day)}/'
        '${two(local.month)}/${local.year} '
        '${two(local.hour)}:${two(local.minute)}:'
        '${two(local.second)}';
  }
}