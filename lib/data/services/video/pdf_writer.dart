import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One page of a PDF: an RGB picture that fills it.
class PdfImagePage {
  /// Pixels, 3 bytes each (red, green, blue), row by row from the top.
  final Uint8List rgb;
  final int widthPx;
  final int heightPx;

  /// The page size in points (1/72 inch). A4 is 595 × 842.
  final double widthPt;
  final double heightPt;

  PdfImagePage({
    required this.rgb,
    required this.widthPx,
    required this.heightPx,
    this.widthPt = 595,
    this.heightPt = 842,
  }) : assert(rgb.length == widthPx * heightPx * 3, 'rgb must be width × height × 3 bytes');

  /// From RGBA bytes (as `ui.Image.toByteData()` gives them), dropping alpha.
  /// The pages are drawn on a solid background, so nothing is lost.
  factory PdfImagePage.fromRgba(
    Uint8List rgba, {
    required int widthPx,
    required int heightPx,
    double widthPt = 595,
    double heightPt = 842,
  }) {
    final rgb = Uint8List(widthPx * heightPx * 3);
    for (var i = 0, j = 0; i + 3 < rgba.length && j < rgb.length; i += 4, j += 3) {
      rgb[j] = rgba[i];
      rgb[j + 1] = rgba[i + 1];
      rgb[j + 2] = rgba[i + 2];
    }
    return PdfImagePage(rgb: rgb, widthPx: widthPx, heightPx: heightPx, widthPt: widthPt, heightPt: heightPt);
  }
}

/// Writes a PDF 1.4 file whose pages are pictures, compressed with zlib
/// (/FlateDecode). Small and dependency-free: the report is drawn by Flutter,
/// so it looks exactly like the app, and this only has to wrap the pages.
///
/// Text in such a PDF is part of the picture, so it cannot be selected or
/// searched. A text PDF would need a font-aware PDF library.
class PdfImageWriter {
  static Uint8List build(List<PdfImagePage> pages, {String title = '', String author = ''}) {
    if (pages.isEmpty) throw ArgumentError('A PDF needs at least one page');
    final out = BytesBuilder(copy: false);
    final offsets = <int>[]; // byte offset of object n+1
    void raw(String s) => out.add(latin1.encode(s));
    void bytes(List<int> b) => out.add(b);

    // Object numbers: 1 catalog, 2 pages, 3 info, then per page: page, contents, image.
    int pageObj(int i) => 4 + i * 3;
    int contentObj(int i) => 5 + i * 3;
    int imageObj(int i) => 6 + i * 3;
    final count = 3 + pages.length * 3;

    raw('%PDF-1.4\n');
    bytes([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]); // marks the file as binary

    void begin(int n) {
      while (offsets.length < n) {
        offsets.add(0);
      }
      offsets[n - 1] = out.length;
      raw('$n 0 obj\n');
    }

    void end() => raw('\nendobj\n');

    begin(1);
    raw('<< /Type /Catalog /Pages 2 0 R >>');
    end();

    begin(2);
    raw('<< /Type /Pages /Count ${pages.length} /Kids [${[for (var i = 0; i < pages.length; i++) '${pageObj(i)} 0 R'].join(' ')}] >>');
    end();

    begin(3);
    raw('<< /Title ${_text(title)} /Author ${_text(author)} /Producer ${_text('BeFit AI')} >>');
    end();

    final zlib = ZLibCodec(level: 6);
    for (var i = 0; i < pages.length; i++) {
      final pg = pages[i];
      final w = _num(pg.widthPt);
      final h = _num(pg.heightPt);

      begin(pageObj(i));
      raw('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $w $h] '
          '/Resources << /XObject << /Im$i ${imageObj(i)} 0 R >> >> /Contents ${contentObj(i)} 0 R >>');
      end();

      final draw = latin1.encode('q $w 0 0 $h 0 0 cm /Im$i Do Q');
      begin(contentObj(i));
      raw('<< /Length ${draw.length} >>\nstream\n');
      bytes(draw);
      raw('\nendstream');
      end();

      final packed = zlib.encode(pg.rgb);
      begin(imageObj(i));
      raw('<< /Type /XObject /Subtype /Image /Width ${pg.widthPx} /Height ${pg.heightPx} '
          '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /Length ${packed.length} >>\nstream\n');
      bytes(packed);
      raw('\nendstream');
      end();
    }

    final xref = out.length;
    raw('xref\n0 ${count + 1}\n0000000000 65535 f \n');
    for (final o in offsets) {
      raw('${o.toString().padLeft(10, '0')} 00000 n \n');
    }
    raw('trailer\n<< /Size ${count + 1} /Root 1 0 R /Info 3 0 R >>\nstartxref\n$xref\n%%EOF\n');
    return out.takeBytes();
  }

  static String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  /// A PDF text string, UTF-16BE with a byte-order mark so any name survives.
  static String _text(String s) {
    final b = StringBuffer('<FEFF');
    for (final unit in s.codeUnits) {
      b.write(unit.toRadixString(16).padLeft(4, '0').toUpperCase());
    }
    b.write('>');
    return b.toString();
  }
}
