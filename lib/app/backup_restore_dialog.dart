
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import '../core/services/app_mode_service.dart';
import '../core/services/auth_service.dart';
import '../core/database/app_database.dart';

import 'backup_service.dart';

class BackupRestoreDialog extends StatefulWidget {
  const BackupRestoreDialog({super.key});

  @override
  State<BackupRestoreDialog> createState() =>
      _BackupRestoreDialogState();
}

class _BackupRestoreDialogState
    extends State<BackupRestoreDialog> {
  final BackupService _backup =
      BackupService.instance;

  final AppModeService _mode =
      AppModeService.instance;

  final int? _locationId =
      AppDatabase.activeLocationId;

  bool _busy = false;
  bool _checkingRecords = true;
  bool _hasRecords = false;

  String? _message;
  String? _validationError;

  int _checkVersion = 0;

  // ====================================================
  // LOCATION AND MODE VALIDATION
  // ====================================================

  bool get _canOperate =>
      _locationId != null &&
          AppDatabase.activeLocationId == _locationId &&
          !AppDatabase.isSwitchingLocation &&
          !AuthService.isLoggingOut &&
          _mode.canBackupRestore;

  // ====================================================
  // IMPORT / EXPORT BUTTON PERMISSION
  // ====================================================

  bool get _canBackupRestore =>
      !_busy &&
          !_backup.isBusy &&
          !_checkingRecords &&
          _hasRecords &&
          _canOperate;

  // ====================================================
  // INITIALIZATION
  // ====================================================

  @override
  void initState() {
    super.initState();

    _mode.addListener(_onModeChanged);

    _checkLocalRecords();
  }

  @override
  void dispose() {
    _checkVersion++;

    _mode.removeListener(_onModeChanged);

    super.dispose();
  }

  // ====================================================
  // MODE CHANGE LISTENER
  // ====================================================

  void _onModeChanged() {
    if (!mounted) return;

    if (_busy) {
      setState(() {});
      return;
    }

    _checkLocalRecords();
  }

  // ====================================================
  // CHECK LOCAL DATABASE RECORDS
  // ====================================================

  Future<void> _checkLocalRecords() async {
    if (!mounted) return;

    final version = ++_checkVersion;

    setState(() {
      _checkingRecords = true;
      _hasRecords = false;
      _validationError = null;
    });

    try {
      final hasRecords = _canOperate
          ? await _backup.hasLocalRecords()
          : false;

      if (!mounted ||
          version != _checkVersion) {
        return;
      }

      setState(() {
        _hasRecords =
            hasRecords && _canOperate;
      });
    } catch (error) {
      if (!mounted ||
          version != _checkVersion) {
        return;
      }

      setState(() {
        _hasRecords = false;

        _validationError =
        'Unable to check local database records.';
      });
    } finally {
      if (mounted &&
          version == _checkVersion) {
        setState(() {
          _checkingRecords = false;
        });
      }
    }
  }

  // ====================================================
  // VALIDATE OPERATION BEFORE EXECUTION
  // ====================================================

  Future<void> _validateOperation() async {
    if (!_canOperate) {
      throw StateError(
        'Switch to Offline Mode first.',
      );
    }

    if (_backup.isBusy) {
      throw StateError(
        'Another backup operation is running.',
      );
    }

    final hasRecords =
    await _backup.hasLocalRecords();

    if (!_canOperate) {
      throw StateError(
        'Location or application mode changed.',
      );
    }

    if (!hasRecords) {
      throw StateError(
        BackupService.emptyDatabaseMessage,
      );
    }
  }

  // ====================================================
  // EXECUTE IMPORT / EXPORT
  // ====================================================

  Future<void> _run(bool restore) async {
    if (!_canBackupRestore) return;

    setState(() {
      _busy = true;
      _message = null;
    });

    try {
      await _validateOperation();

      if (!mounted) return;

      if (restore) {
        await _importBackup();
      } else {
        await _exportBackup();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _message = error is StateError
              ? error.message.toString()
              : error is FormatException
              ? error.message
              : error.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });

        await _checkLocalRecords();
      }
    }
  }

  // ====================================================
  // IMPORT BACKUP
  // ====================================================

  Future<void> _importBackup() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );

    if (result.isEmpty || !mounted) {
      return;
    }

    if (!_canOperate) {
      throw StateError(
        'Location or application mode changed.',
      );
    }

    if (result.length != 1) {
      throw StateError(
        'Please select only one backup file.',
      );
    }

    final selectedFile = result.first;

    final path = selectedFile.path;

    if (path == null || path.isEmpty) {
      throw StateError(
        'Unable to read backup file.',
      );
    }

    // Confirm replacement of current local data.

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Replace local data?',
        ),
        content: const Text(
          'All business data for the current '
              'location will be replaced.\n\n'
              'Save any open orders first.\n\n'
              'A recovery backup will be created '
              'before restoring the selected file.\n\n'
              'The application will close after '
              'restore. Reopen it manually.',
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      return;
    }

    // Recheck mode and database before restore.

    await _validateOperation();

    if (!mounted) return;

    final recovery =
    await _backup.restoreFrom(path);

    // Close application to reload restored data.

    if (!mounted) {
      exit(0);
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text(
            'Restore complete',
          ),
          content: SelectableText(
            'Backup restored successfully.\n\n'
                'Recovery backup:\n$recovery\n\n'
                'Reopen the application to load '
                'the restored data.',
          ),
          actions: [
            FilledButton(
              onPressed: () => exit(0),
              child: const Text(
                'Close application',
              ),
            ),
          ],
        ),
      ),
    );

    exit(0);
  }

  // ====================================================
  // EXPORT BACKUP
  // ====================================================

  Future<void> _exportBackup() async {
    final tempDirectory =
    await Directory.systemTemp.createTemp(
      'samarth_backup_',
    );

    try {
      final fileName =
          'samarth_location_${_locationId}_backup_'
          '${DateTime.now().millisecondsSinceEpoch}.json';

      final tempFile = File(
        '${tempDirectory.path}'
            '${Platform.pathSeparator}'
            '$fileName',
      );

      await _validateOperation();

      // Generate location-wise backup.

      await _backup.exportTo(
        tempFile.path,
      );

      final bytes =
      await tempFile.readAsBytes();

      if (!mounted) return;

      if (!_canOperate) {
        throw StateError(
          'Location or application mode changed.',
        );
      }

      // Existing FilePicker API.

      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export backup',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: bytes,
      );

      if (savedUri == null) return;

      final savedPath =
      savedUri.scheme == 'file'
          ? savedUri.toFilePath()
          : savedUri.toString();

      if (mounted) {
        setState(() {
          _message =
          'Backup saved successfully:\n'
              '$savedPath';
        });
      }
    } finally {
      // Clean temporary backup files.

      if (await tempDirectory.exists()) {
        try {
          await tempDirectory.delete(
            recursive: true,
          );
        } on FileSystemException catch (error) {
          debugPrint(
            'Temporary backup cleanup failed: '
                '$error',
          );
        }
      }
    }
  }

  // ====================================================
  // DATABASE STATUS MESSAGE
  // ====================================================

  Widget _buildDatabaseStatus(
      BuildContext context,
      ) {
    final colors =
        Theme.of(context).colorScheme;

    if (_checkingRecords) {
      return const Padding(
        padding: EdgeInsets.symmetric(
          vertical: 12,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
              ),
            ),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Checking local database...',
              ),
            ),
          ],
        ),
      );
    }

    if (!_canOperate) {
      return _buildStatusCard(
        icon: Icons.cloud_off_outlined,
        title: 'Offline Mode Required',
        message:
        'Switch to Offline Mode to use '
            'Import and Export.',
        color: Colors.orange,
      );
    }

    if (_validationError != null) {
      return _buildStatusCard(
        icon: Icons.error_outline_rounded,
        title: 'Database Check Failed',
        message: _validationError!,
        color: colors.error,
      );
    }

    if (!_hasRecords) {
      return _buildStatusCard(
        icon: Icons.storage_outlined,
        title: 'No Local Data Available',
        message:
        'No business records are available '
            'for this location. Import and Export '
            'are currently disabled.',
        color: Colors.orange,
      );
    }

    return _buildStatusCard(
      icon: Icons.check_circle_outline_rounded,
      title: 'Local Data Available',
      message:
      'Import and Export are available '
          'for this location.',
      color: Colors.green,
    );
  }

  Widget _buildStatusCard({
    required IconData icon,
    required String title,
    required String message,
    required Color color,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: color.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment:
        CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            color: color,
            size: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ====================================================
  // IMPORT / EXPORT ACTION TILE
  // ====================================================

  Widget _buildActionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final enabled = _canBackupRestore;

    final colors =
        Theme.of(context).colorScheme;

    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: colors.outline.withValues(
              alpha: 0.20,
            ),
          ),
        ),
        child: ListTile(
          enabled: enabled,
          shape: RoundedRectangleBorder(
            borderRadius:
            BorderRadius.circular(14),
          ),
          leading: Icon(
            icon,
            color: enabled
                ? colors.primary
                : colors.onSurface.withValues(
              alpha: 0.45,
            ),
          ),
          title: Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: const TextStyle(
              fontSize: 11,
            ),
          ),
          trailing: Icon(
            enabled
                ? Icons.chevron_right_rounded
                : Icons.lock_outline_rounded,
            size: 20,
          ),
          onTap: enabled ? onTap : null,
        ),
      ),
    );
  }

  // ====================================================
  // DIALOG UI
  // ====================================================

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.storage_rounded),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Offline Backup & Restore',
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                Text(
                  'Location ID: '
                      '${_locationId ?? "Unavailable"}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 10),

                const Text(
                  'Transfer business data between '
                      'PCs for the same Location ID. '
                      'Backup files contain private '
                      'business information and are '
                      'not encrypted. Keep them secure.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),

                const SizedBox(height: 16),

                // Database status.

                _buildDatabaseStatus(context),

                const SizedBox(height: 16),

                // EXPORT BUTTON

                _buildActionTile(
                  icon: Icons.upload_file_rounded,
                  title: 'Export Backup',
                  subtitle:
                  'Save local business data '
                      'to a JSON file',
                  onTap: () => _run(false),
                ),

                const SizedBox(height: 10),

                // IMPORT BUTTON

                _buildActionTile(
                  icon: Icons.restore_rounded,
                  title: 'Import Backup',
                  subtitle:
                  'Restore business data '
                      'from a JSON file',
                  onTap: () => _run(true),
                ),

                // LOADING INDICATOR

                if (_busy) ...[
                  const SizedBox(height: 16),
                  const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  const Center(
                    child: Text(
                      'Please wait...',
                    ),
                  ),
                ],

                // RESULT MESSAGE

                if (_message != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding:
                    const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      borderRadius:
                      BorderRadius.circular(12),
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                    ),
                    child: SelectableText(
                      _message!,
                      style: const TextStyle(
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: _busy || _checkingRecords
                ? null
                : _checkLocalRecords,
            icon: const Icon(
              Icons.refresh_rounded,
              size: 18,
            ),
            label: const Text('Refresh'),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
