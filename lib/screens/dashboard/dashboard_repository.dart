import '../../core/database/app_database.dart';
import '../../core/services/app_mode_service.dart';
import '../bills/bill_repository.dart';
import '../../models/pos_bill.dart';

import 'dashboard_summary.dart';

class DashboardRepository {
  final BillRepository _bills =
      BillRepository.instance;

  final AppModeService _mode =
      AppModeService.instance;

  // LOCATION-WISE LOCAL BILLS

  List<POSBill> getLocalBills({
    DateTime? from,
    DateTime? to,
  }) {
    if (!AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation) {
      return <POSBill>[];
    }

    final localFrom = from?.toLocal();
    final localTo = to?.toLocal();

    final start = localFrom == null
        ? null
        : DateTime(
      localFrom.year,
      localFrom.month,
      localFrom.day,
    );

    final end = localTo == null
        ? null
        : DateTime(
      localTo.year,
      localTo.month,
      localTo.day + 1,
    );

    return _bills.all.where((bill) {
      final date = bill.displayOutTime.toLocal();

      return (start == null ||
          !date.isBefore(start)) &&
          (end == null ||
              date.isBefore(end));
    }).toList();
  }

  // LOCAL DASHBOARD SUMMARY

  DashboardSummary getLocalSummary({
    DateTime? from,
    DateTime? to,
  }) {
    return DashboardSummary.fromBills(
      getLocalBills(
        from: from,
        to: to,
      ),
    );
  }

  // REFRESH DASHBOARD

  Future<DashboardSummary> fetch({
    DateTime? from,
    DateTime? to,
    List<POSBill> Function()? localBills,
  }) async {
    if (!AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation) {
      throw StateError('No active location.');
    }

    final database =
        AppDatabase.businessDatabase;

    await _bills.initialize();

    _checkLocation(database);

    if (_mode.isOnline &&
        !_mode.isSwitching) {
      // Download server bills and merge
      // into the active location database.

      final rows=await _bills.fetchServerBills(from:from,to:to,paymentModeId:0);
      _checkLocation(database);
      return DashboardSummary.fromBills(rows);
    } else {
      // Offline mode: no API calls.

      await _bills.reloadLocal();
    }

    _checkLocation(database);

    // Calculate from one source only.
    // Do not add server totals separately.

    return getLocalSummary(
      from: from,
      to: to,
    );
  }

  void _checkLocation(AppDatabase database) {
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
}