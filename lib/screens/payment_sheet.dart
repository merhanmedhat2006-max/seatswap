import 'package:flutter/material.dart';

import '../i18n.dart';
import '../theme.dart';

/// Payment step of the booking flow. Cash and wallet are recorded for real;
/// card is a labelled placeholder because no gateway is connected.
Future<String?> showPaymentSheet(BuildContext context, double fare) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.white,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (BuildContext context) => _PaymentSheet(fare: fare),
  );
}

class _PaymentSheet extends StatefulWidget {
  const _PaymentSheet({required this.fare});

  final double fare;

  @override
  State<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<_PaymentSheet> {
  String _method = 'cash';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 16, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Center(
            child: Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                  color: C.line, borderRadius: BorderRadius.circular(4)),
            ),
          ),
          const SizedBox(height: 14),
          Text(T('طريقة الدفع', 'Payment'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
            T('الأجرة ${money(widget.fare)}', 'Fare ${money(widget.fare)}'),
            style: const TextStyle(fontSize: 13, color: C.muted),
          ),
          const SizedBox(height: 14),
          _option(
            value: 'cash',
            title: T('كاش عند الصعود', 'Cash on boarding'),
            subtitle: T('بتتدفع للسواق وقت الركوب، الحالة هتفضل مستنية',
                'Paid to the driver when you get on, stays pending until then'),
            icon: Icons.payments_outlined,
          ),
          const SizedBox(height: 8),
          _option(
            value: 'wallet',
            title: T('محفظة التطبيق', 'SeatSwap wallet'),
            subtitle: T('بتتسجل مستنية لحد ما تتأكد، مش مدفوعة على طول',
                'Recorded as waiting for confirmation, not settled'),
            icon: Icons.account_balance_wallet_outlined,
          ),
          const SizedBox(height: 8),
          _option(
            value: 'card',
            title: T('بطاقة بنكية', 'Bank card'),
            subtitle: T('البوابة مش متوصلة، فمش هيتم خصم أي مبلغ',
                'The gateway is not connected, so nothing will be charged'),
            icon: Icons.credit_card,
            disabled: true,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_method),
            child: Text(T('تأكيد', 'Confirm')),
          ),
          const SizedBox(height: 6),
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(null),
              child: Text(T('بعدين', 'Later'),
                  style: const TextStyle(fontSize: 12.5, color: C.muted)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _option({
    required String value,
    required String title,
    required String subtitle,
    required IconData icon,
    bool disabled = false,
  }) {
    final bool selected = _method == value;
    return InkWell(
      onTap: disabled ? null : () => setState(() => _method = value),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: disabled
              ? C.bg
              : selected
                  ? C.navy.withValues(alpha: 0.06)
                  : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: selected && !disabled ? C.navy : C.line, width: 1.4),
        ),
        child: Row(
          children: <Widget>[
            Icon(icon,
                color: disabled ? C.muted : (selected ? C.navy : C.muted),
                size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: disabled ? C.muted : C.ink,
                      )),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: const TextStyle(fontSize: 11, color: C.muted, height: 1.4)),
                ],
              ),
            ),
            if (selected && !disabled)
              const Icon(Icons.check_circle, color: C.navy, size: 20),
          ],
        ),
      ),
    );
  }
}
