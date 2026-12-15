import 'package:flutter/material.dart';
import '../core/util.dart';
import 'common.dart';

/// What the person chose in the discount window.
class DiscountChoice {
  /// UGX taken off (0 = no discount).
  final int discount;
  final String note;
  const DiscountChoice(this.discount, this.note);
}

/// The discount window: take an amount (UGX) or a percentage off [full]. Shows the new price as you type.
/// The price left is rounded like all prices in the shop, and never goes below 1 UGX.
/// Returns null when cancelled, or a choice with discount 0 when the discount was removed.
Future<DiscountChoice?> showDiscountDialog(
  BuildContext context, {
  required String title,
  required int full,
  int current = 0,
  String? note,
}) {
  return showDialog<DiscountChoice>(
    context: context,
    builder: (_) => _DiscountDialog(title: title, full: full, current: current, note: note ?? ''),
  );
}

class _DiscountDialog extends StatefulWidget {
  final String title, note;
  final int full, current;
  const _DiscountDialog({required this.title, required this.full, required this.current, required this.note});
  @override
  State<_DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<_DiscountDialog> {
  bool _percent = false;
  final _value = TextEditingController();
  late final TextEditingController _note = TextEditingController(text: widget.note);

  @override
  void initState() {
    super.initState();
    if (widget.current > 0) _value.text = '${widget.current}';
  }

  @override
  void dispose() {
    _value.dispose();
    _note.dispose();
    super.dispose();
  }

  double? get _typed => double.tryParse(_value.text.trim().replaceAll(',', '.'));

  int get _discount {
    final v = _typed;
    if (v == null || v <= 0) return 0;
    final r = context.app.rounding;
    return _percent
        ? discountFrom(full: widget.full, percent: v > 99 ? 99 : v, rounding: r)
        : discountFrom(full: widget.full, amount: v.round(), rounding: r);
  }

  void _setPercent(double p) => setState(() {
        _percent = true;
        _value.text = p == p.roundToDouble() ? '${p.round()}' : '$p';
      });

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final d = _discount;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${t('price_before')}: ${fmtMoney(widget.full)}'),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: false, label: Text(t('discount_amount'))),
              ButtonSegment(value: true, label: Text(t('discount_percent'))),
            ],
            selected: {_percent},
            onSelectionChanged: (s) => setState(() {
              _percent = s.first;
              _value.clear();
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _value,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: deco(_percent ? t('discount_percent_label') : t('discount_amount_label'),
                suffix: _percent ? '%' : 'UGX'),
            onChanged: (_) => setState(() {}),
            onSubmitted: d > 0 ? (_) => _apply() : null,
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final p in const [5.0, 10.0, 15.0, 20.0])
              ActionChip(label: Text('${p.round()}%'), onPressed: () => _setPercent(p)),
          ]),
          const SizedBox(height: 12),
          TextField(controller: _note, decoration: deco(t('discount_reason'))),
          const SizedBox(height: 12),
          if (d > 0) ...[
            Text('${t('discount')}: -${fmtMoney(d)}', style: const TextStyle(color: kDebt, fontWeight: FontWeight.w700)),
            Text('${t('now_pay')}: ${fmtMoney(widget.full - d)}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kGreen)),
          ] else if (_typed != null && _typed! > 0)
            Text(t('discount_too_small'), style: const TextStyle(color: kDebt)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('cancel'))),
        if (widget.current > 0)
          TextButton(
            onPressed: () => Navigator.pop(context, const DiscountChoice(0, '')),
            child: Text(t('discount_remove'), style: const TextStyle(color: kDebt)),
          ),
        FilledButton(onPressed: d > 0 ? _apply : null, child: Text(t('discount_apply'))),
      ],
    );
  }

  void _apply() => Navigator.pop(context, DiscountChoice(_discount, _note.text.trim()));
}
