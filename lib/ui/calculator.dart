import 'package:flutter/material.dart';

/// A small shop calculator. Returns the result as a whole number when the user taps "Use".
Future<int?> showCalculator(BuildContext context, {String initial = ''}) =>
    showModalBottomSheet<int>(context: context, isScrollControlled: true, builder: (_) => _Calculator(initial: initial));

class _Calculator extends StatefulWidget {
  final String initial;
  const _Calculator({required this.initial});
  @override
  State<_Calculator> createState() => _CalculatorState();
}

class _CalculatorState extends State<_Calculator> {
  double? _acc; // what is already worked out
  String _op = ''; // + - × ÷ waiting for the next number
  String _cur = ''; // the number being typed
  bool _done = false; // the last press was "=": typing starts a new sum

  @override
  void initState() {
    super.initState();
    if (widget.initial.isNotEmpty && widget.initial != '0') _cur = widget.initial;
  }

  double _num(String s) => double.tryParse(s) ?? 0;

  double? _apply(double a, String op, double b) {
    switch (op) {
      case '+':
        return a + b;
      case '-':
        return a - b;
      case '×':
        return a * b;
      case '÷':
        return b == 0 ? null : a / b;
    }
    return b;
  }

  String _fmt(double v) => v == v.roundToDouble()
      ? v.round().toString()
      : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');

  String _group(String s) {
    final neg = s.startsWith('-');
    final parts = (neg ? s.substring(1) : s).split('.');
    final head = parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return '${neg ? '-' : ''}$head${parts.length > 1 ? '.${parts[1]}' : ''}';
  }

  void _reset() {
    _acc = null;
    _op = '';
    _cur = '';
    _done = false;
  }

  /// The answer so far (including a sum that is waiting for "=").
  double? get _value {
    if (_cur.isNotEmpty && _acc != null && _op.isNotEmpty) return _apply(_acc!, _op, _num(_cur));
    if (_cur.isNotEmpty) return _num(_cur);
    return _acc;
  }

  void _digit(String d) => setState(() {
        if (_done) _reset();
        if (d == '.' && _cur.contains('.')) return;
        if (_cur.replaceAll('.', '').length >= 12) return;
        _cur = (_cur == '0' && d != '.') ? d : (_cur.isEmpty && d == '.') ? '0.' : _cur + d;
      });

  void _oper(String o) => setState(() {
        if (_cur.isNotEmpty) {
          final v = _num(_cur);
          if (_acc == null || _op.isEmpty) {
            _acc = v;
          } else {
            _acc = _apply(_acc!, _op, v);
            if (_acc == null) {
              _reset(); // dividing by zero
              return;
            }
          }
          _cur = '';
        }
        if (_acc != null) {
          _op = o;
          _done = false;
        }
      });

  void _equals() => setState(() {
        if (_cur.isNotEmpty && _acc != null && _op.isNotEmpty) {
          final r = _apply(_acc!, _op, _num(_cur));
          if (r == null) {
            _reset();
            return;
          }
          _cur = _fmt(r);
          _acc = null;
          _op = '';
          _done = true;
        }
      });

  void _back() => setState(() {
        if (_done) {
          _reset();
        } else if (_cur.isNotEmpty) {
          _cur = _cur.substring(0, _cur.length - 1);
        } else if (_op.isNotEmpty) {
          _op = '';
          _cur = _acc == null ? '' : _fmt(_acc!);
          _acc = null;
        }
      });

  Widget _key(String label, VoidCallback onTap, {bool strong = false}) => Expanded(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: SizedBox(
            height: 56,
            child: strong
                ? FilledButton(onPressed: onTap, child: Text(label, style: const TextStyle(fontSize: 22)))
                : FilledButton.tonal(onPressed: onTap, child: Text(label, style: const TextStyle(fontSize: 22))),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final v = _value;
    final hint = Theme.of(context).hintColor;
    final line1 = _acc != null ? '${_group(_fmt(_acc!))} $_op ${_cur.isEmpty ? '' : _group(_cur)}' : '';
    final big = _cur.isNotEmpty ? _group(_cur) : (_acc != null ? _group(_fmt(_acc!)) : '0');
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Align(alignment: Alignment.centerRight, child: Text(line1, style: TextStyle(color: hint, fontSize: 16))),
          Align(
            alignment: Alignment.centerRight,
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(big, style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w700))),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Text(_op.isNotEmpty && _cur.isNotEmpty && v != null ? '= ${_group(_fmt(v))}' : '', style: TextStyle(color: hint)),
          ),
          const SizedBox(height: 8),
          Row(children: [
            _key('C', () => setState(_reset)),
            _key('⌫', _back),
            _key('÷', () => _oper('÷')),
            _key('×', () => _oper('×')),
          ]),
          Row(children: [_key('7', () => _digit('7')), _key('8', () => _digit('8')), _key('9', () => _digit('9')), _key('-', () => _oper('-'))]),
          Row(children: [_key('4', () => _digit('4')), _key('5', () => _digit('5')), _key('6', () => _digit('6')), _key('+', () => _oper('+'))]),
          Row(children: [_key('1', () => _digit('1')), _key('2', () => _digit('2')), _key('3', () => _digit('3')), _key('=', _equals, strong: true)]),
          Row(children: [
            _key('0', () => _digit('0')),
            _key('000', () {
              _digit('0');
              _digit('0');
              _digit('0');
            }),
            _key('.', () => _digit('.')),
            const Expanded(child: SizedBox()),
          ]),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: (v == null || v < 0) ? null : () => Navigator.pop(context, v.round()),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(v == null ? 'Use' : 'Use ${_group(_fmt(v.roundToDouble()))}'),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
