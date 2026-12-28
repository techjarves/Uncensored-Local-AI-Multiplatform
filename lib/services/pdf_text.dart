import 'dart:ffi';
import 'dart:typed_data';

// Comes with pdfium_flutter.
// ignore: depend_on_referenced_packages
import 'package:ffi/ffi.dart';
import 'package:pdfium_flutter/pdfium_flutter.dart';

class PdfPasswordException implements Exception {
  const PdfPasswordException();
}

/// Reads the text of every page of a PDF.
///
/// PDFium can only be used by one isolate at a time, so read one file after
/// another. Throws a [FormatException] when the file is damaged.
String readPdfText(Uint8List bytes) {
  final pdfium = pdfiumBindings;
  pdfium.FPDF_InitLibrary();

  return using((arena) {
    final data = arena<Uint8>(bytes.length);
    data.asTypedList(bytes.length).setAll(0, bytes);
    final document = pdfium.FPDF_LoadMemDocument64(
      data.cast(),
      bytes.length,
      nullptr,
    );
    if (document == nullptr) {
      if (pdfium.FPDF_GetLastError() == FPDF_ERR_PASSWORD) {
        throw const PdfPasswordException();
      }
      throw const FormatException('Invalid PDF');
    }
    try {
      final pageCount = pdfium.FPDF_GetPageCount(document);
      return [
        for (var i = 0; i < pageCount; i++) _readPage(pdfium, document, i),
      ].where((text) => text.isNotEmpty).join('\n\n');
    } finally {
      pdfium.FPDF_CloseDocument(document);
    }
  });
}

String _readPage(PDFium pdfium, FPDF_DOCUMENT document, int index) {
  final page = pdfium.FPDF_LoadPage(document, index);
  if (page == nullptr) return '';
  final textPage = pdfium.FPDFText_LoadPage(page);
  try {
    if (textPage == nullptr) return '';
    final length = pdfium.FPDFText_CountChars(textPage);
    if (length <= 0) return '';
    return using((arena) {
      // Some characters take two units, and the text ends with a zero.
      final capacity = length * 2 + 1;
      final buffer = arena<Uint16>(capacity);
      final written = pdfium.FPDFText_GetText(
        textPage,
        0,
        length,
        buffer.cast(),
      );
      if (written <= 1) return '';
      return String.fromCharCodes(buffer.asTypedList(written - 1))
          .replaceAll('\r\n', '\n')
          // PDFium marks a word that is split over two lines like this.
          .replaceAll(RegExp('[\u0002\uFFFE]\n?'), '')
          .replaceAll('\u0000', '')
          .trim();
    });
  } finally {
    if (textPage != nullptr) pdfium.FPDFText_ClosePage(textPage);
    pdfium.FPDF_ClosePage(page);
  }
}
