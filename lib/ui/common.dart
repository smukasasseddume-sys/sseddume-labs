import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'calculator.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/app_state.dart';
import '../core/util.dart';
import '../data/models.dart';

typedef Tr = String Function(String key, [Map<String, String>? args]);

extension AppCtx on BuildContext {
  /// Use inside build(): rebuilds the screen when the language changes.
  Tr get t => watch<AppState>().tr;

  /// Use inside callbacks / dialogs.
  String tr(String key, [Map<String, String>? args]) => read<AppState>().tr(key, args);

  AppState get app => read<AppState>();
  AppUser get me => read<AppState>().user!;
}

/// Brand colour (logo, default theme). Accent colours below are readable on light AND dark themes.
const Color kBrand = Color(0xFF1E5B45);
const Color kGreen = Color(0xFF2E8B57);
const Color kTurmeric = Color(0xFFE0A100);
const Color kDebt = Color(0xFFD0453D);

/// Theme colours the owner/workers can pick on their own phone.
const Map<String, Color> kPalettes = {
  'green': Color(0xFF1E5B45),
  'blue': Color(0xFF1F5FA8),
  'terracotta': Color(0xFFB4532A),
  'plum': Color(0xFF7B3F8C),
  'slate': Color(0xFF3D5A6C),
  'gold': Color(0xFF9A6B00),
  'indigo': Color(0xFF3F51B5),
};

/// Background of cards/panels: white in light mode, a raised surface in dark mode.
Color panel(BuildContext c) {
  final t = Theme.of(c);
  return t.brightness == Brightness.dark ? t.colorScheme.surfaceContainerHigh : Colors.white;
}

InputDecoration deco(String label, {String? hint, String? suffix, IconData? icon}) => InputDecoration(
      labelText: label,
      hintText: hint,
      suffixText: suffix,
      prefixIcon: icon == null ? null : Icon(icon),
      filled: true,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    );

Widget moneyField(TextEditingController c, String label,
    {ValueChanged<String>? onChanged, String suffix = 'UGX', bool autofocus = false, bool calc = false}) {
  Widget field(BuildContext? context) => TextField(
        controller: c,
        autofocus: autofocus,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: deco(label, suffix: suffix).copyWith(
          suffixIcon: (calc && context != null)
              ? IconButton(
                  tooltip: 'Calculator',
                  icon: const Icon(Icons.calculate),
                  onPressed: () async {
                    final v = await showCalculator(context, initial: c.text);
                    if (v != null) {
                      c.text = '$v';
                      onChanged?.call(c.text);
                    }
                  },
                )
              : null,
        ),
        onChanged: onChanged,
      );
  return calc ? Builder(builder: (ctx) => field(ctx)) : field(null);
}

EdgeInsets sheetPadding(BuildContext c) =>
    EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(c).viewInsets.bottom);

void toast(BuildContext c, String m) {
  ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));
}

String errMsg(BuildContext c, Object e) => e is AppError ? c.tr(e.key) : '${c.tr('error')}: $e';

Future<bool> confirmDialog(BuildContext c, String title, {String? body}) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: body == null ? null : Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('no'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('yes'))),
      ],
    ),
  );
  return r ?? false;
}

Future<int?> askNumber(BuildContext c, String title, {int initial = 1}) {
  final ctl = TextEditingController(text: '$initial');
  return showDialog<int>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(ctl.text)), child: Text(ctx.tr('ok'))),
      ],
    ),
  );
}

Future<String?> askText(BuildContext c, String title, {String? label}) {
  final ctl = TextEditingController();
  return showDialog<String>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctl, autofocus: true, decoration: deco(label ?? title)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: Text(ctx.tr('ok'))),
      ],
    ),
  );
}

/// Opens WhatsApp (or the browser) with the message ready to send. Returns false if nothing could open it.
Future<bool> shareWhatsApp(String text, {String? phone}) async {
  try {
    final p = (phone == null || phone.isEmpty) ? '' : normPhone(phone);
    final uri = Uri.parse('https://wa.me/$p?text=${Uri.encodeComponent(text)}');
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

class LangChips extends StatelessWidget {
  const LangChips({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    const langs = {'en': 'English', 'lg': 'Luganda', 'sw': 'Kiswahili'};
    return Wrap(spacing: 8, runSpacing: 4, children: [
      for (final e in langs.entries)
        ChoiceChip(label: Text(e.value), selected: s.lang == e.key, onSelected: (_) => s.setLang(e.key)),
    ]);
  }
}

/// SSEDDUME LABS official mark (same drawing as the website logo).
class SseddumeMark extends StatelessWidget {
  final double size;
  const SseddumeMark({super.key, this.size = 72});
  @override
  Widget build(BuildContext context) =>
      SizedBox(width: size, height: size, child: CustomPaint(painter: _MarkPainter()));
}

class _MarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 64;
    Offset o(double x, double y) => Offset(x * k, y * k);
    final tl = Offset.zero, br = Offset(size.width, size.height);
    final blue = ui.Gradient.linear(tl, br, const [Color(0xFF9DB8FF), Color(0xFF2962FF)]);

    final hex = Path()
      ..moveTo(32 * k, 3 * k)
      ..lineTo(57 * k, 17.5 * k)
      ..lineTo(57 * k, 46.5 * k)
      ..lineTo(32 * k, 61 * k)
      ..lineTo(7 * k, 46.5 * k)
      ..lineTo(7 * k, 17.5 * k)
      ..close();
    canvas.drawPath(
        hex, Paint()..shader = ui.Gradient.linear(tl, br, const [Color(0xFF1B2A66), Color(0xFF070B18)]));
    Paint stroke(double w, {Shader? shader, Color? color}) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..shader = shader
      ..color = color ?? const Color(0xFFFFFFFF);
    canvas.drawPath(hex, stroke(2, shader: blue));

    final brackets = Path()
      ..moveTo(21 * k, 24 * k)
      ..lineTo(13 * k, 32 * k)
      ..lineTo(21 * k, 40 * k)
      ..moveTo(43 * k, 24 * k)
      ..lineTo(51 * k, 32 * k)
      ..lineTo(43 * k, 40 * k);
    canvas.drawPath(brackets, stroke(4, shader: blue));

    final s = Path()
      ..moveTo(36 * k, 23 * k)
      ..lineTo(29 * k, 23 * k)
      ..lineTo(26 * k, 27.5 * k)
      ..lineTo(29 * k, 32 * k)
      ..lineTo(35 * k, 32 * k)
      ..lineTo(38 * k, 36.5 * k)
      ..lineTo(35 * k, 41 * k)
      ..lineTo(28 * k, 41 * k);
    canvas.drawPath(s, stroke(3.5));

    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromPoints(o(28, 46), o(36, 48.5)), Radius.circular(k)),
        Paint()..color = const Color(0xFF5B8CFF));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class Brand extends StatelessWidget {
  const Brand({super.key});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(children: [
      const SseddumeMark(size: 84),
      const SizedBox(height: 12),
      Text.rich(
        TextSpan(children: [
          TextSpan(text: 'SSEDDUME ', style: TextStyle(color: theme.colorScheme.onSurface)),
          const TextSpan(text: 'LABS', style: TextStyle(color: Color(0xFF5B8CFF))),
        ]),
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 3),
      ),
      const SizedBox(height: 4),
      Text('Imagine it. We give it life.', style: TextStyle(fontSize: 13, color: theme.hintColor)),
    ]);
  }
}

const String kSupportPhone = '+256 702 925 555';
const String kSupportWa = '256702925555';
const String kChannelUrl = 'https://whatsapp.com/channel/0029Vb9BjcPDp2Q3q6Pr3Q0s';

Future<void> _open(String url) async {
  try {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {}
}

/// Support line, same as the SSEDDUME LABS website: WhatsApp number + Channel.
class SupportCard extends StatelessWidget {
  /// compact = a small footer (sign-in screens); otherwise a full card (More screen).
  final bool compact;
  const SupportCard({super.key, this.compact = false});

  void _chat(BuildContext context) => _open(
      'https://wa.me/$kSupportWa?text=${Uri.encodeComponent('Hello SSEDDUME LABS, I need support with the app. [ref: sseddume-app]')}');

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final hint = Theme.of(context).hintColor;
    if (compact) {
      return Column(children: [
        Text(t('support_need'), style: TextStyle(color: hint)),
        TextButton.icon(
          onPressed: () => _chat(context),
          icon: const Icon(Icons.chat),
          label: Text('WhatsApp $kSupportPhone'),
        ),
        TextButton(onPressed: () => _open(kChannelUrl), child: Text(t('support_channel'))),
      ]);
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const SseddumeMark(size: 32),
            const SizedBox(width: 10),
            Text(t('support_title'), style: Theme.of(context).textTheme.titleMedium),
          ]),
          const SizedBox(height: 8),
          Text(t('support_hint'), style: TextStyle(color: hint)),
          const SizedBox(height: 4),
          Text('WhatsApp $kSupportPhone', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: () => _chat(context),
              icon: const Icon(Icons.chat),
              label: Text(t('support_chat')),
            ),
            OutlinedButton(onPressed: () => _open(kChannelUrl), child: Text(t('support_channel'))),
          ]),
        ]),
      ),
    );
  }
}

/// Number box with unit chips (g / kg / tin ...). Reports the quantity in base units.
class QtyInput extends StatefulWidget {
  final List<ProductUnit> units;
  final ValueChanged<int> onChanged;
  final int initialUnit;

  /// Told which unit chip was picked, before [onChanged] reports the new quantity.
  final ValueChanged<ProductUnit>? onUnit;
  final String? label;

  /// Quick amounts in base units (e.g. 10, 50, 100 grams) shown as one-tap chips.
  final List<int> quick;

  /// Start with this amount (in base units) already typed in, in the largest unit that divides it evenly.
  final int? initialBase;
  const QtyInput({
    super.key,
    required this.units,
    required this.onChanged,
    this.onUnit,
    this.initialUnit = 0,
    this.label,
    this.quick = const [],
    this.initialBase,
  });
  @override
  State<QtyInput> createState() => _QtyInputState();
}

class _QtyInputState extends State<QtyInput> {
  late int _u = widget.initialUnit.clamp(0, widget.units.length - 1).toInt();
  final _c = TextEditingController();

  @override
  void initState() {
    super.initState();
    final b = widget.initialBase;
    if (b != null && b > 0) {
      var idx = 0;
      for (var i = 0; i < widget.units.length; i++) {
        if (b % widget.units[i].baseQty == 0) idx = i;
      }
      _u = idx;
      _c.text = '${b ~/ widget.units[idx].baseQty}';
    }
  }

  /// Reports base units: -1 while the box is empty or invalid, 0 if the user typed 0.
  void _emit() {
    final d = double.tryParse(_c.text.trim().replaceAll(',', '.'));
    if (d == null || d < 0) {
      widget.onChanged(-1);
    } else {
      widget.onChanged((d * widget.units[_u].baseQty).round());
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, children: [
        for (var i = 0; i < widget.units.length; i++)
          ChoiceChip(
            label: Text(widget.units[i].name),
            selected: _u == i,
            onSelected: (_) {
              setState(() => _u = i);
              widget.onUnit?.call(widget.units[i]);
              _emit();
            },
          ),
      ]),
      if (widget.quick.isNotEmpty) ...[
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 2, children: [
          for (final q in widget.quick)
            ActionChip(
              label: Text(fmtQty(q, widget.units.first.name)),
              onPressed: () {
                final base = widget.units.indexWhere((u) => u.baseQty == 1);
                setState(() {
                  _u = base < 0 ? 0 : base;
                  _c.text = '$q';
                });
                widget.onUnit?.call(widget.units[_u]);
                _emit();
              },
            ),
        ]),
      ],
      const SizedBox(height: 8),
      TextField(
        controller: _c,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: deco(widget.label ?? context.tr('quantity'), suffix: widget.units[_u].name),
        onChanged: (_) => _emit(),
      ),
    ]);
  }
}
