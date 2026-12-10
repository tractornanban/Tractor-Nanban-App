import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import '../core/utils/formatters.dart';
import '../models/invoice_item_model.dart';
import '../models/invoice_model.dart';
import '../models/work_model.dart';

class ExcelSheetData {
  final String name;
  final List<String> headers;
  final List<List<dynamic>> rows;

  const ExcelSheetData({
    required this.name,
    required this.headers,
    required this.rows,
  });
}

/// Generates valid Office Open XML (`.xlsx`) workbooks offline using `archive`.
class ExcelService {
  Uint8List buildHistoryReportXlsx({
    required List<InvoiceModel> invoices,
    required Map<String, List<InvoiceItemModel>> itemsByInvoice,
    required Map<String, int> paidByInvoicePaise,
    required List<WorkModel> works,
    required Map<String, String> partyNamesById,
    String dateFormat = 'dd/MM/yyyy',
  }) {
    final invoiceRows = <List<dynamic>>[];
    for (final inv in invoices) {
      final items = itemsByInvoice[inv.id] ?? const [];
      final workSummary = items
          .map((e) => '${e.workNameSnapshot} (${e.displayQuantityOrDuration})')
          .join(', ');
      final paidPaise = paidByInvoicePaise[inv.id] ?? 0;
      final balancePaise = (inv.totalAmountPaise - paidPaise).clamp(0, inv.totalAmountPaise);

      invoiceRows.add([
        inv.invoiceNumber,
        Formatters.formatIsoDate(inv.invoiceDate, pattern: dateFormat),
        inv.partyNameSnapshot,
        workSummary,
        inv.subtotalPaise / 100.0,
        inv.discountAmountPaise / 100.0,
        inv.totalAmountPaise / 100.0,
        paidPaise / 100.0,
        balancePaise / 100.0,
      ]);
    }

    final workRows = <List<dynamic>>[];
    for (final w in works) {
      workRows.add([
        Formatters.formatIsoDate(w.workDate, pattern: dateFormat),
        partyNamesById[w.partyId] ?? 'Unknown Party',
        w.displayWorkName,
        w.isTrailer ? 'Trailer' : 'Implement',
        w.displayQuantityForInvoice,
        w.rateSnapshotPaise / 100.0,
        w.totalAmountPaise / 100.0,
        w.isBilled ? 'Billed' : 'Unbilled',
      ]);
    }

    return buildWorkbook([
      ExcelSheetData(
        name: 'Invoice Report',
        headers: const [
          'Invoice No',
          'Date',
          'Party Name',
          'Work Details',
          'Subtotal (INR)',
          'Discount (INR)',
          'Total (INR)',
          'Paid (INR)',
          'Balance (INR)',
        ],
        rows: invoiceRows,
      ),
      ExcelSheetData(
        name: 'Work Report',
        headers: const [
          'Date',
          'Party Name',
          'Work / Implement',
          'Type',
          'Timings / Trips',
          'Rate (INR)',
          'Amount (INR)',
          'Status',
        ],
        rows: workRows,
      ),
    ]);
  }

  Uint8List buildWorkbook(List<ExcelSheetData> sheets) {
    assert(sheets.isNotEmpty);
    final archive = Archive();

    void addXml(String path, String xml) {
      final bytes = utf8.encode(xml);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    final sheetOverrides = List.generate(
      sheets.length,
      (i) =>
          '<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
    ).join();

    addXml(
      '[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
          '$sheetOverrides'
          '</Types>',
    );

    addXml(
      '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
          '</Relationships>',
    );

    final workbookSheets = List.generate(
      sheets.length,
      (i) =>
          '<sheet name="${_escapeXml(_sanitizeSheetName(sheets[i].name))}" sheetId="${i + 1}" r:id="rId${i + 1}"/>',
    ).join();

    addXml(
      'xl/workbook.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '<sheets>$workbookSheets</sheets>'
          '</workbook>',
    );

    final sheetRels = List.generate(
      sheets.length,
      (i) =>
          '<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>',
    ).join();
    final stylesRelId = 'rId${sheets.length + 1}';

    addXml(
      'xl/_rels/workbook.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '$sheetRels'
          '<Relationship Id="$stylesRelId" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
          '</Relationships>',
    );

    addXml(
      'xl/styles.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<fonts count="2">'
          '<font><sz val="11"/><name val="Calibri"/></font>'
          '<font><b/><sz val="11"/><name val="Calibri"/></font>'
          '</fonts>'
          '<fills count="2">'
          '<fill><patternFill patternType="none"/></fill>'
          '<fill><patternFill patternType="gray125"/></fill>'
          '</fills>'
          '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
          '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
          '<cellXfs count="2">'
          '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
          '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
          '</cellXfs>'
          '</styleSheet>',
    );

    for (var i = 0; i < sheets.length; i++) {
      addXml('xl/worksheets/sheet${i + 1}.xml', _buildSheetXml(sheets[i]));
    }

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  String _buildSheetXml(ExcelSheetData sheet) {
    final buf = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">')
      ..write('<sheetData>');

    // Header row (style index 1 = bold)
    buf.write('<row r="1">');
    for (var c = 0; c < sheet.headers.length; c++) {
      final cellRef = '${_colName(c)}1';
      buf.write(
        '<c r="$cellRef" t="inlineStr" s="1"><is><t>${_escapeXml(sheet.headers[c])}</t></is></c>',
      );
    }
    buf.write('</row>');

    // Data rows
    for (var r = 0; r < sheet.rows.length; r++) {
      final rowIndex = r + 2;
      final row = sheet.rows[r];
      buf.write('<row r="$rowIndex">');
      for (var c = 0; c < row.length; c++) {
        final cellRef = '${_colName(c)}$rowIndex';
        final val = row[c];
        if (val is num) {
          buf.write('<c r="$cellRef"><v>$val</v></c>');
        } else {
          final str = val?.toString() ?? '';
          buf.write(
            '<c r="$cellRef" t="inlineStr"><is><t>${_escapeXml(str)}</t></is></c>',
          );
        }
      }
      buf.write('</row>');
    }

    buf
      ..write('</sheetData>')
      ..write('</worksheet>');
    return buf.toString();
  }

  String _colName(int zeroBasedIndex) {
    var index = zeroBasedIndex;
    final chars = <String>[];
    while (index >= 0) {
      chars.add(String.fromCharCode(65 + (index % 26)));
      index = (index ~/ 26) - 1;
    }
    return chars.reversed.join();
  }

  String _sanitizeSheetName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[:\\/?*\[\]]'), ' ').trim();
    if (cleaned.isEmpty) return 'Sheet';
    return cleaned.length > 31 ? cleaned.substring(0, 31) : cleaned;
  }

  String _escapeXml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
