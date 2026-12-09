import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../core/database/app_database.dart';
import '../../core/network/api_config.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/services/auth_service.dart';
import '../../models/factory_order.dart';
import '../products/product_repository.dart';
import 'order_repository.dart';

class OrderController extends ChangeNotifier {
  OrderController() : repository = OrderRepository(AppDatabase.businessDatabase);
  final OrderRepository repository;
  List<FactoryProduct> products = [];
  List<FactoryOrder> orders = [];
  String locationName = '';
  String userName = '';
  String? error;
  bool loading = true;
  bool refreshing = false;
  bool _disposed = false;
  StreamSubscription<List<FactoryOrder>>? _orders;
  bool _lastOnline = false;
  bool _refreshAgain = false;
  Timer? _timer;
  List<FactoryOrder> get visibleOrders => orders.where((o) => !o.hiddenQr).toList();
  bool get online => AppModeService.instance.isOnline;
  bool get available => repository.available;
  void _emit() { if (!_disposed) notifyListeners(); }
  Future<void> initialize() async {
    _orders = repository.watch().listen((value) {
      orders = value; _emit();
    }, onError: (Object _) { error = 'Unable to read saved factory orders.'; _emit(); });
    _lastOnline = online;
    AppModeService.instance.addListener(_modeChanged);
    ProductRepository.instance.addListener(_productsChanged);
    if (ApiConfig.factoryApiReady) {
      _timer = Timer.periodic(const Duration(seconds: 30), (_) { unawaited(_sync()); });
    }
    try {
      await repository.recover();
      locationName = await AuthService.getLocationName() ?? 'Location ${repository.db.locationId}';
      userName = await AuthService.getUserName() ?? '';
      await refresh();
    } catch (_) { error = 'Unable to initialize factory orders.'; }
    finally { loading = false; _emit(); }
  }
  void _modeChanged() {
    if (_disposed) return;
    _emit();
    if (AppModeService.instance.isSwitching) return;
    if (_lastOnline != online) {
      _lastOnline = online;
      if (refreshing) { _refreshAgain = true; } else { unawaited(refresh()); }
    }
  }
  void _productsChanged() {
    if (!_disposed && !refreshing && available) unawaited(_loadProducts());
  }
  Future<void> _loadProducts() async {
    try { products = await repository.products(); _emit(); }
    catch (_) { if (available) { error = 'Unable to load cached products.'; _emit(); } }
  }
  Future<void> _sync() async {
    if (_disposed || refreshing || !repository.online) return;
    try { await repository.sync(); }
    catch (_) { error = 'Factory sync could not finish. Local orders remain saved.'; _emit(); }
  }
  Future<void> refresh() async {
    if (_disposed || refreshing || !available) return;
    refreshing = true; error = null; _emit();
    try {
      await _loadProducts();
      if (repository.online) {
        try { await repository.refreshProducts(); await _loadProducts(); }
        catch (_) { error = 'Factory catalog refresh failed. Showing saved products.'; }
        await repository.sync();
      }
    } catch (_) { error = 'Refresh failed. Local orders remain saved.'; }
    finally { refreshing = false; _emit(); if (_refreshAgain && !_disposed) { _refreshAgain = false; unawaited(refresh()); } }
  }
  Future<FactoryOrder> save({required String uuid, required List<FactoryOrderItem> items,
    required String remarks, required bool draft}) async {
    final order = await repository.save(uuid: uuid, items: items, remarks: remarks, draft: draft);
    if (!draft && repository.online) {
      try { await repository.sync(preferredUuid: uuid); } catch (_) { error = 'Factory submission not confirmed. Local order retained.'; _emit(); }
      return await repository.find(uuid) ?? order;
    }
    return order;
  }
  Future<FactoryOrder> prepareQr({required String uuid, required List<FactoryOrderItem> items, required String remarks}) =>
      repository.save(uuid: uuid, items: items, remarks: remarks, draft: false, qr: true);
  Future<void> finishQr(String uuid, {required bool success}) => repository.finishQr(uuid, success: success);
  Future<void> updateLocalStatus(String uuid, String status) => repository.updateLocalStatus(uuid, status);
  Future<void> cancel(String uuid) => repository.cancel(uuid);
  @override
  void dispose() {
    _disposed = true; _orders?.cancel(); _timer?.cancel();
    AppModeService.instance.removeListener(_modeChanged);
    ProductRepository.instance.removeListener(_productsChanged);
    super.dispose();
  }
}
