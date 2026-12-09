import 'package:flutter/material.dart';
import '../../models/pos_bill.dart';
import 'bill_repository.dart';

/// Update the invoice/details after a background acknowledgement without
/// changing the immutable local UUID or the reference on a printed KOT.
class BillLiveView extends StatefulWidget {
  const BillLiveView({super.key, required this.bill, required this.builder});
  final POSBill bill;
  final Widget Function(BuildContext, POSBill) builder;
  @override
  State<BillLiveView> createState() => _BillLiveViewState();
}

class _BillLiveViewState extends State<BillLiveView> {
  Stream<POSBill?>? _stream;
  @override
  void initState() { super.initState(); _subscribe(); }
  @override
  void didUpdateWidget(covariant BillLiveView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bill.id != widget.bill.id || oldWidget.bill.uuid != widget.bill.uuid) {
      _subscribe();
    }
  }
  void _subscribe() {
    final id = widget.bill.id;
    _stream = id == null || widget.bill.uuid.isEmpty ? null :
        BillRepository.instance.watchBill(id, widget.bill.uuid);
  }
  @override
  Widget build(BuildContext context) => StreamBuilder<POSBill?>(
    stream: _stream,
    initialData: widget.bill,
    builder: (context, snapshot) {
      final latest = snapshot.data;
      // Never replace an acknowledged snapshot with an older pending value.
      final current = latest != null && latest.uuid == widget.bill.uuid &&
          (!widget.bill.hasServerBillId || latest.hasServerBillId)
          ? latest : widget.bill;
      return widget.builder(context, current);
    },
  );
}
