enum SyncStatus {
  pending,
  inProgress,
  failed,
  synced,
}

extension SyncStatusExtension on SyncStatus {
  String get value {
    switch (this) {
      case SyncStatus.pending:
        return 'pending';

      case SyncStatus.inProgress:
        return 'in_progress';

      case SyncStatus.failed:
        return 'failed';

      case SyncStatus.synced:
        return 'synced';
    }
  }
}

// ======================================================
// SYNC ENTITY TYPES
// ======================================================

class SyncEntity {
  SyncEntity._();

  static const String product = 'product';
  static const String bill = 'bill';
}

// ======================================================
// SYNC OPERATIONS
// ======================================================

class SyncOperation {
  SyncOperation._();

  static const String create = 'create';
  static const String update = 'update';
  static const String delete = 'delete';
}

// ======================================================
// SYNC STATISTICS
// ======================================================

class SyncStatistics {
  const SyncStatistics({
    this.pending = 0,
    this.inProgress = 0,
    this.failed = 0,
    this.synced = 0,
  });

  final int pending;
  final int inProgress;
  final int failed;
  final int synced;

  int get total =>
      pending + inProgress + failed + synced;

  int get remaining =>
      pending + inProgress + failed;

  bool get hasPending => pending > 0;

  bool get hasFailed => failed > 0;

  bool get isSyncing => inProgress > 0;

  bool get isCompleted =>
      total > 0 && remaining == 0;

  double get progress {
    if (total == 0) return 0;

    return synced / total;
  }

  double get percentage => progress * 100;
}