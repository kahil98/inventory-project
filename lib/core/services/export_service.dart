import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

class ExportService {
  const ExportService._();

  static Future<void> shareBarcodeLabel({
    required String productName,
    required String sku,
    required String barcode,
  }) async {
    final value = barcode.trim().isEmpty ? sku.trim() : barcode.trim();
    if (value.isEmpty) throw ArgumentError('A SKU or barcode is required.');
    final document = pw.Document();
    document.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          70 * PdfPageFormat.mm,
          40 * PdfPageFormat.mm,
        ),
        margin: const pw.EdgeInsets.all(5),
        build: (_) => pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Text(
              productName,
              maxLines: 1,
              overflow: pw.TextOverflow.clip,
              style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
            ),
            pw.BarcodeWidget(
              data: value,
              barcode: pw.Barcode.code128(),
              width: 180,
              height: 52,
              drawText: false,
            ),
            pw.Text(value, style: const pw.TextStyle(fontSize: 8)),
          ],
        ),
      ),
    );
    final filename = 'label_${_safeName(sku)}.pdf';
    final bytes = await document.save();
    if (kIsWeb) {
      await Printing.sharePdf(bytes: bytes, filename: filename);
    } else {
      await SharePlus.instance.share(
        ShareParams(
          title: 'Barcode label · $productName',
          files: [
            XFile.fromData(
              Uint8List.fromList(bytes),
              mimeType: 'application/pdf',
            ),
          ],
          fileNameOverrides: [filename],
        ),
      );
    }
  }

  static Future<void> shareBusinessDocumentPdf({
    required String title,
    required String documentNumber,
    required String partyLabel,
    required String partyName,
    required String currency,
    required DateTime? documentDate,
    required String status,
    required List<Map<String, dynamic>> items,
    required List<MapEntry<String, int>> summary,
    String? notes,
    String? terms,
  }) async {
    final profile = await _businessProfile();
    final logoBytes = await _businessLogoBytes(profile);
    final document = pw.Document();
    final businessName = profile['businessName'] as String?;
    final businessDetails = [
      profile['address'],
      profile['phone'],
      profile['email'],
      profile['taxRegistrationNumber'],
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' · ');
    String amount(Object? value) =>
        '$currency ${(((value as num?)?.toInt() ?? 0) / 100).toStringAsFixed(2)}';
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(32),
        footer: (context) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Generated ${DateTime.now().toLocal().toString().substring(0, 16)}',
              style: const pw.TextStyle(
                fontSize: 8,
                color: PdfColors.blueGrey700,
              ),
            ),
            pw.Text(
              'Page ${context.pageNumber} of ${context.pagesCount}',
              style: const pw.TextStyle(
                fontSize: 8,
                color: PdfColors.blueGrey700,
              ),
            ),
          ],
        ),
        build: (_) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (logoBytes != null) ...[
                    pw.Image(
                      pw.MemoryImage(logoBytes),
                      width: 64,
                      height: 42,
                      fit: pw.BoxFit.contain,
                    ),
                    pw.SizedBox(height: 4),
                  ],
                  if (businessName != null && businessName.isNotEmpty)
                    pw.Text(
                      businessName,
                      style: pw.TextStyle(
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  if (businessDetails.isNotEmpty)
                    pw.Container(
                      width: 380,
                      padding: const pw.EdgeInsets.only(top: 4),
                      child: pw.Text(
                        businessDetails,
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.blueGrey700,
                        ),
                      ),
                    ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    title,
                    style: pw.TextStyle(
                      fontSize: 20,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    documentNumber,
                    style: const pw.TextStyle(fontSize: 11),
                  ),
                  pw.Text(
                    'Status: $status',
                    style: const pw.TextStyle(fontSize: 9),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 18),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  '$partyLabel: $partyName',
                  style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 10,
                  ),
                ),
                pw.Text(
                  'Date: ${documentDate == null ? '—' : documentDate.toLocal().toString().substring(0, 10)}',
                  style: const pw.TextStyle(fontSize: 9),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: const [
              'SKU',
              'Description',
              'Qty',
              'Unit price',
              'Discount',
              'Tax',
              'Line total',
            ],
            data: items
                .map(
                  (item) => [
                    item['sku'] ?? '',
                    item['productName'] ?? item['description'] ?? '',
                    item['quantity'] ?? 0,
                    amount(item['unitPriceMinor']),
                    amount(item['discountMinor']),
                    amount(item['taxMinor']),
                    amount(item['totalMinor']),
                  ],
                )
                .toList(),
            headerStyle: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.blueGrey800,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 6,
            ),
            border: pw.TableBorder.all(
              color: PdfColors.blueGrey100,
              width: 0.5,
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Container(
              width: 270,
              child: pw.Column(
                children: summary
                    .map(
                      (entry) => pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(vertical: 3),
                        child: pw.Row(
                          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                          children: [
                            pw.Text(
                              entry.key,
                              style: pw.TextStyle(
                                fontSize: entry.key == 'Total' ? 11 : 9,
                                fontWeight: entry.key == 'Total'
                                    ? pw.FontWeight.bold
                                    : pw.FontWeight.normal,
                              ),
                            ),
                            pw.Text(
                              amount(entry.value),
                              style: pw.TextStyle(
                                fontSize: entry.key == 'Total' ? 11 : 9,
                                fontWeight: entry.key == 'Total'
                                    ? pw.FontWeight.bold
                                    : pw.FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
          if ((notes ?? '').trim().isNotEmpty) ...[
            pw.SizedBox(height: 12),
            pw.Text(
              'Notes',
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(notes!.trim(), style: const pw.TextStyle(fontSize: 9)),
          ],
          if ((terms ?? '').trim().isNotEmpty) ...[
            pw.SizedBox(height: 8),
            pw.Text(
              'Terms',
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(terms!.trim(), style: const pw.TextStyle(fontSize: 9)),
          ],
          pw.SizedBox(height: 24),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Prepared by: __________________________',
                style: const pw.TextStyle(fontSize: 9),
              ),
              pw.Text(
                'Received / approved by: __________________________',
                style: const pw.TextStyle(fontSize: 9),
              ),
            ],
          ),
        ],
      ),
    );
    final bytes = await document.save();
    final filename = '${_safeName(documentNumber)}.pdf';
    if (kIsWeb) {
      await Printing.sharePdf(bytes: bytes, filename: filename);
    } else {
      await SharePlus.instance.share(
        ShareParams(
          title: title,
          files: [
            XFile.fromData(
              Uint8List.fromList(bytes),
              mimeType: 'application/pdf',
            ),
          ],
          fileNameOverrides: [filename],
        ),
      );
    }
  }

  static Future<void> sharePdf({
    required String title,
    required List<String> headers,
    required List<List<Object?>> rows,
    String? subtitle,
  }) async {
    final profile = await _businessProfile();
    final businessName = profile['businessName'] as String?;
    final logoBytes = await _businessLogoBytes(profile);
    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(28),
        header: (_) => pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 18),
          padding: const pw.EdgeInsets.only(bottom: 10),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.blueGrey300),
            ),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (logoBytes != null)
                    pw.Image(
                      pw.MemoryImage(logoBytes),
                      width: 56,
                      height: 34,
                      fit: pw.BoxFit.contain,
                    ),
                  if (businessName != null && businessName.isNotEmpty)
                    pw.Text(
                      businessName,
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  pw.Text(
                    title,
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
              pw.Text(
                'Generated ${DateTime.now().toLocal().toString().substring(0, 16)}',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.blueGrey700,
                ),
              ),
            ],
          ),
        ),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: const pw.TextStyle(
              fontSize: 8,
              color: PdfColors.blueGrey700,
            ),
          ),
        ),
        build: (_) => [
          if (subtitle != null && subtitle.isNotEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 12),
              child: pw.Text(subtitle, style: const pw.TextStyle(fontSize: 9)),
            ),
          pw.TableHelper.fromTextArray(
            headers: headers,
            data: rows.map((row) => row.map(_display).toList()).toList(),
            headerStyle: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.blueGrey800,
            ),
            cellStyle: const pw.TextStyle(fontSize: 7),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 5,
              vertical: 4,
            ),
            border: pw.TableBorder.all(
              color: PdfColors.blueGrey100,
              width: 0.4,
            ),
          ),
        ],
      ),
    );
    final bytes = await document.save();
    final filename = '${_safeName(title)}.pdf';
    if (kIsWeb) {
      await Printing.sharePdf(bytes: bytes, filename: filename);
    } else {
      await SharePlus.instance.share(
        ShareParams(
          title: title,
          files: [
            XFile.fromData(
              Uint8List.fromList(bytes),
              mimeType: 'application/pdf',
            ),
          ],
          fileNameOverrides: [filename],
        ),
      );
    }
  }

  static Future<void> sharePaymentReceipt({
    required String receiptNumber,
    required String title,
    required String partyLabel,
    required String partyName,
    required String relatedDocument,
    required String currency,
    required int amountMinor,
    required String paymentMethod,
    required String reference,
    required DateTime? paymentDate,
  }) => sharePdf(
    title: title,
    subtitle: 'Receipt $receiptNumber',
    headers: const ['Field', 'Value'],
    rows: [
      ['Receipt number', receiptNumber],
      ['Date', paymentDate ?? ''],
      [partyLabel, partyName],
      ['Related document', relatedDocument],
      ['Amount', '$currency ${(amountMinor / 100).toStringAsFixed(2)}'],
      ['Payment method', paymentMethod],
      ['Reference', reference],
    ],
  );

  static Future<void> shareExcel({
    required String title,
    required List<String> headers,
    required List<List<Object?>> rows,
    String? subtitle,
  }) async {
    final businessName = await _businessName();
    final workbook = Excel.createExcel();
    final sheetName = _safeName(title)
        .substring(0, _safeName(title).length.clamp(1, 31));
    workbook.rename('Sheet1', sheetName);
    final sheet = workbook[sheetName];
    var headerIndex = 0;
    if (businessName != null && businessName.isNotEmpty) {
      sheet.appendRow([TextCellValue(businessName)]);
      headerIndex++;
    }
    sheet.appendRow([TextCellValue(title)]);
    headerIndex++;
    sheet.appendRow([
      TextCellValue(subtitle ?? 'Generated ${DateTime.now().toLocal()}'),
    ]);
    headerIndex++;
    sheet.appendRow(headers.map(TextCellValue.new).toList());
    for (final row in rows) {
      sheet.appendRow(row.map(_cellValue).toList());
    }
    for (var index = 0; index < headers.length; index++) {
      sheet.setColumnWidth(index, 22);
      sheet
          .cell(
            CellIndex.indexByColumnRow(
              columnIndex: index,
              rowIndex: headerIndex,
            ),
          )
          .cellStyle = CellStyle(
        bold: true,
        fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
        backgroundColorHex: ExcelColor.fromHexString('#26384A'),
      );
    }
    final bytes = workbook.encode();
    if (bytes == null) throw StateError('Could not encode the Excel workbook.');
    final filename = '${_safeName(title)}.xlsx';
    await SharePlus.instance.share(
      ShareParams(
        title: title,
        files: [
          XFile.fromData(
            Uint8List.fromList(bytes),
            mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          ),
        ],
        fileNameOverrides: [filename],
      ),
    );
  }

  static CellValue _cellValue(Object? value) => switch (value) {
    int number => IntCellValue(number),
    num number => DoubleCellValue(number.toDouble()),
    bool boolean => BoolCellValue(boolean),
    DateTime date => DateTimeCellValue.fromDateTime(date),
    _ => TextCellValue(value?.toString() ?? ''),
  };

  static String _display(Object? value) => switch (value) {
    DateTime date => date.toLocal().toString().substring(0, 16),
    null => '',
    _ => value.toString(),
  };

  static String _safeName(String value) => value
      .replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '')
      .trim()
      .replaceAll(RegExp(r'\s+'), '_');

  static Future<String?> _businessName() async {
    final profile = await _businessProfile();
    return profile['businessName'] as String?;
  }

  static Future<Uint8List?> _businessLogoBytes(
    Map<String, dynamic> profile,
  ) async {
    final path = profile['logoPath'] as String? ?? '';
    if (path.isEmpty) return null;
    try {
      return await FirebaseStorage.instance.ref(path).getData(8 * 1024 * 1024);
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> _businessProfile() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('settings')
          .doc('business_profile')
          .get();
      return doc.data() ?? const {};
    } catch (_) {
      return const {};
    }
  }
}
