import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import '../core/receipt_printer.dart';
import '../data/repo.dart';
import 'common.dart';

/// "No sale": opens the cash drawer without a sale (to give change, count cash, put money in).
/// Every use is written to the activity log with who did it and why, so the drawer can't be opened silently.
Future<void> openDrawerNoSale(BuildContext context, {String? reason}) async {
  if (!Platform.isWindows) {
    toast(context, context.tr('drawer_pc_only'));
    return;
  }
  final note = TextEditingController(text: reason ?? '');
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('open_drawer')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(ctx.tr('open_drawer_hint')),
        const SizedBox(height: 12),
        TextField(
          controller: note,
          autofocus: true,
          decoration: deco(ctx.tr('open_drawer_reason'), hint: 'change, cash in, count'),
          onSubmitted: (_) => Navigator.pop(ctx, true),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('open_drawer'))),
      ],
    ),
  );
  final why = note.text;
  note.dispose();
  if (go != true || !context.mounted) return;
  final user = context.me;
  final err = await ReceiptPrinter.openDrawer();
  await Repo.logDrawerOpen(user, err == null ? why : '$why (failed: $err)');
  if (context.mounted) toast(context, err ?? context.tr('drawer_opened'));
}
