
class ApiEndpoints {
  ApiEndpoints._();

  // HEALTH CHECK

  static const String health = '/health';

  // LIVE LOGIN APIs

  static const String getUser = '/GetUser';

  static const String getLocation = '/GetLocation';

  static const String submitLogin = '/SubmitLogin';



  // ====================================================
  // LIVE ITEM MASTER APIs
  // ====================================================

  // GET - Item List

  static const String getItem = '/GetItem';

  // POST - Add Item

  static const String addItem = '/AddItem';

  // PUT - Edit Item

  static const String editItem = '/EditItem';



  // ====================================================
  // BILLING APIs
  // ====================================================

  static const String bills = '/GetItemSaleBill';
  static const String getPaymentMode = '/GetPaymentMode';

  static const String createBill = '/SaveItemSaleBill';

  static String billDetails(int id) =>
      '/bills/$id';

  // DASHBOARD

  static const String dashboard = '/dashboard';

  // FACTORY ORDERS — proposed routes, disabled until backend integration.
  static const String factoryProducts = '/factory/products';
  static const String factoryCreateOrder = '/factory/orders/create';
  static const String factoryOrders = '/factory/orders';
  static String factoryOrderDetails(int id) => '/factory/orders/$id';
  static String factoryOrderStatus(String uuid) => '/factory/orders/status/${Uri.encodeComponent(uuid)}';
  static const String factoryCancelOrder = '/factory/orders/cancel';

  // SHOP SETTINGS

  static const String shopSettings = '/shop/settings';
}
