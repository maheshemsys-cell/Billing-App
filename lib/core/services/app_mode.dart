enum AppMode {
  online,
  offline,
}

extension AppModeExtension on AppMode {
  bool get isOnline => this == AppMode.online;

  bool get isOffline => this == AppMode.offline;

  String get label {
    switch (this) {
      case AppMode.online:
        return 'Online';

      case AppMode.offline:
        return 'Offline';
    }
  }

  String get storageValue {
    switch (this) {
      case AppMode.online:
        return 'online';

      case AppMode.offline:
        return 'offline';
    }
  }

  static AppMode fromStorage(String? value) {
    return value == 'online'
        ? AppMode.online
        : AppMode.offline;
  }
}