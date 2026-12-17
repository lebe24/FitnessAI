import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fitness/data/services/video/pdf_writer.dart';
import 'package:flutter_test/flutter_test.dart';

PdfImagePage _page(int w, int h, int r, int g, int b) {
  final rgb = Uint8List(w * h * 3);
  for (var i = 0; i < rgb.length; i += 3) {
    rgb[i] = r;
    rgb[i + 1] = g;
    rgb[i + 2] = b;
  }
  return PdfImagePage(rgb: rgb, widthPx: w, heightPx: h);
}

void main() {
  test('writes a PDF whose cross-reference table points at every object', () {
    final pdf = PdfImageWriter.build([_page(40, 56, 10, 12, 18), _page(40, 56, 204, 255, 0)], title: 'Squat report');
    final text = latin1.decode(pdf);
    expect(text, startsWith('%PDF-1.4'));
    expect(text.trimRight(), endsWith('%%EOF'));
    expect(text, contains('/Count 2'));

    final startxref = int.parse(RegExp(r'startxref\n(\d+)').firstMatch(text)!.group(1)!);
    expect(text.substring(startxref), startsWith('xref'));
    final entries = RegExp(r'(\d{10}) 00000 n ').allMatches(text.substring(startxref)).toList();
    expect(entries.length, 3 + 2 * 3);
    for (var i = 0; i < entries.length; i++) {
      final at = int.parse(entries[i].group(1)!);
      expect(text.substring(at), startsWith('${i + 1} 0 obj'), reason: 'object ${i + 1}');
    }
    final dir = Platform.environment['BEFIT_PDF_OUT'];
    if (dir != null) File('$dir/writer_test.pdf').writeAsBytesSync(pdf);
  });

  test('keeps the picture: the page image inflates back to its pixels', () {
    final pg = _page(8, 4, 1, 2, 3);
    final pdf = PdfImageWriter.build([pg]);
    final text = latin1.decode(pdf);
    final m = RegExp(r'/Length (\d+) >>\nstream\n').allMatches(text).last;
    final len = int.parse(m.group(1)!);
    final packed = pdf.sublist(m.end, m.end + len);
    expect(ZLibCodec().decode(packed), pg.rgb);
  });

  test('RGBA from Flutter becomes RGB', () {
    final p = PdfImagePage.fromRgba(Uint8List.fromList([1, 2, 3, 255, 4, 5, 6, 255]), widthPx: 2, heightPx: 1);
    expect(p.rgb, [1, 2, 3, 4, 5, 6]);
  });
}
