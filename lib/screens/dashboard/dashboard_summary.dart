import '../../models/pos_bill.dart';

class DashboardSummary {
  final int count;
  final double total;
  final Map<String, double> payments;
  final Map<String, int> paymentCounts;
  const DashboardSummary(this.count, this.total, this.payments, {
    this.paymentCounts = const {},
  });

  static String paymentType(POSBill bill) {
    final name = bill.payment.trim();
    return name.isEmpty ? 'Unknown payment' : name.toUpperCase();
  }

  factory DashboardSummary.fromBills(Iterable<POSBill> bills) {
    var count = 0;
    var totalPaise = 0;
    final paymentPaise = <String,int>{};
    final counts = <String,int>{};
    for (final bill in bills) {
      final key = paymentType(bill);
      final net = (bill.total * 100).round();
      count++;
      totalPaise += net;
      paymentPaise.update(key, (v) => v + net, ifAbsent: () => net);
      counts.update(key, (v) => v + 1, ifAbsent: () => 1);
    }
    return DashboardSummary(count, totalPaise / 100,
      Map.unmodifiable(paymentPaise.map((k,v) => MapEntry(k,v / 100))),
      paymentCounts: Map.unmodifiable(counts));
  }
}
