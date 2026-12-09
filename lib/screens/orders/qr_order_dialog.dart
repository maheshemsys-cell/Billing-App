import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../models/factory_order.dart';

class QrOrderDialog extends StatelessWidget {
  const QrOrderDialog({super.key, required this.order});
  final FactoryOrder order;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final validation = QrValidator.validate(data: order.qrUrl!, errorCorrectionLevel: QrErrorCorrectLevel.M);
    final valid = validation.status == QrValidationStatus.valid;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: dark ? const Color(0xFF14251C) : const Color(0xFFCADBDD),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: SingleChildScrollView(
        padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [Icon(Icons.qr_code_rounded, color: scheme.primary, size: 32), const SizedBox(width: 12),
            const Expanded(child: Text('Send Order via Mobile', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)))]),
          const SizedBox(height: 14),
          Text('${order.displayNumber} • ${order.locationName}', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('${order.items.length} product lines • ${order.summary}'),
          const SizedBox(height: 14),
          if (valid) Center(child: Container(color: Colors.white, child: QrImageView(data: order.qrUrl!,
            version: QrVersions.auto, errorCorrectionLevel: QrErrorCorrectLevel.M,
            backgroundColor: Colors.white, size: 340, padding: const EdgeInsets.all(20))))
          else const Text('QR cannot be rendered. Cancel and use recovery or save a different order.'),
          const SizedBox(height: 14),
          const Text('Scan with your mobile camera, sign in if needed and submit on the mobile page. Click Success only after the factory confirms receipt.', textAlign: TextAlign.center),
          const SizedBox(height: 8),
          const Text('Cancel hides this local order; it does not cancel any order already sent to the factory. The recovery UUID is retained.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
          const SizedBox(height: 16),
          Row(children: [Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel'))), const SizedBox(width: 12),
            Expanded(child: FilledButton.icon(onPressed: valid ? () => Navigator.pop(context, true) : null,
              icon: const Icon(Icons.check_circle_outline), label: const Text('Success')))]),
        ]),
      )),
    );
  }
}
