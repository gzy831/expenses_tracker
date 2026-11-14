import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/expense.dart';

/// Exports the expense list to a CSV file and opens the share sheet.
class ExportService {
  ExportService._();

  static Future<void> exportCsv(List<Expense> expenses) async {
    final dir = await getTemporaryDirectory();
    final stamp =
        DateTime.now().toIso8601String().replaceAll(':', '').split('.').first;
    final file = File('${dir.path}/expenses_$stamp.csv');

    final sb = StringBuffer(
        'date,kind,merchant,counterparty,category,sub_category,amount,currency,'
        'payment_method,location,payer,participants,split_groups,my_share,note\n');
    for (final e in expenses) {
      final splits = e.splits
          .map((g) =>
              '${g.amount.toStringAsFixed(2)}:${g.people.join('+')}')
          .join('|');
      sb.writeln(
        '${e.dateTime.toIso8601String()},'
        '${_esc(e.kindLabel)},'
        '${_esc(e.merchant)},'
        '${_esc(e.counterparty)},'
        '${_esc(e.category)},'
        '${_esc(e.subCategory)},'
        '${e.amount.toStringAsFixed(2)},'
        '${_esc(e.currency)},'
        '${_esc(e.paymentMethod)},'
        '${_esc(e.location)},'
        '${_esc(e.payer)},'
        '${_esc(e.participants.join(';'))},'
        '${_esc(splits)},'
        '${e.myShare.toStringAsFixed(2)},'
        '${_esc(e.note)}',
      );
    }
    await file.writeAsString(sb.toString());

    await SharePlus.instance.share(ShareParams(
      files: [XFile(file.path, mimeType: 'text/csv')],
      subject: '开销记录导出',
    ));
  }

  static String _esc(String s) => '"${s.replaceAll('"', '""')}"';
}
