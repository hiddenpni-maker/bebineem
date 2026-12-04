import 'dart:convert';
import 'dart:typed_data';

/// Pure-Dart Persian subtitle repair engine.
///
/// 1. Auto-detects UTF-8, UTF-16 LE/BE, or broken Windows-1256 (CP1256) bytes.
/// 2. Normalizes Arabic Yeh/Kaf characters to standard Persian letters.
/// 3. Fixes RTL punctuation ordering (., ?, !, ،) using Unicode RLE/PDF marks.
/// 4. Shifts SRT timestamps cleanly when the host adjusts subtitle delay.
class PersianSrtFixer {
  /// Standard Microsoft Windows-1256 mapping for bytes 0x80..0xFF.
  static const List<int> _cp1256Table = <int>[
    0x20AC, 0x067E, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, // 80-87 (81 = پ)
    0x02C6, 0x2030, 0x0679, 0x2039, 0x0152, 0x0686, 0x0698, 0x0688, // 88-8F (8D = چ, 8E = ژ)
    0x06AF, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, // 90-97 (90 = گ)
    0x06A9, 0x2122, 0x0691, 0x203A, 0x0153, 0x200C, 0x200D, 0x06BA, // 98-9F (98 = ک, 9D = ZWNJ)
    0x00A0, 0x060C, 0x00A2, 0x00A3, 0x00A4, 0x00A5, 0x00A6, 0x00A7, // A0-A7 (A1 = ،)
    0x00A8, 0x00A9, 0x06BE, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x00AF, // A8-AF
    0x00B0, 0x00B1, 0x00B2, 0x00B3, 0x00B4, 0x00B5, 0x00B6, 0x00B7, // B0-B7
    0x00B8, 0x00B9, 0x061B, 0x00BB, 0x00BC, 0x00BD, 0x00BE, 0x061F, // B8-BF (BA = ؛, BF = ؟)
    0x06C1, 0x0621, 0x0622, 0x0623, 0x0624, 0x0625, 0x0626, 0x0627, // C0-C7
    0x0628, 0x0629, 0x062A, 0x062B, 0x062C, 0x062D, 0x062E, 0x062F, // C8-CF
    0x0630, 0x0631, 0x0632, 0x0633, 0x0634, 0x0635, 0x0636, 0x00D7, // D0-D7
    0x0637, 0x0638, 0x0639, 0x063A, 0x0640, 0x0641, 0x0642, 0x0643, // D8-DF
    0x00E0, 0x0644, 0x00E2, 0x0645, 0x0646, 0x0647, 0x0648, 0x00E7, // E0-E7
    0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x0649, 0x064A, 0x00EE, 0x00EF, // E8-EF
    0x064B, 0x064C, 0x064D, 0x064E, 0x064F, 0x0650, 0x0651, 0x00F7, // F0-F7
    0x0652, 0x00F9, 0x00FA, 0x00FB, 0x00FC, 0x200E, 0x200F, 0x06D2, // F8-FF
  ];

  static final RegExp _persianArabicChars = RegExp(r'[\u0600-\u06FF]');
  static final RegExp _srtTimingLine = RegExp(
    r'^(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2})[,.](\d{3})(.*)$',
  );
  static final RegExp _indexLine = RegExp(r'^\d+$');

  /// Decodes raw `.srt` bytes and repairs encoding, Persian glyphs, and RTL marks.
  static String repairBytes(Uint8List bytes) {
    final decoded = decodeBestEffort(bytes);
    return repairText(decoded);
  }

  /// Auto-detects UTF-8, UTF-16LE, UTF-16BE, or Windows-1256 (Persian legacy ANSI).
  static String decodeBestEffort(Uint8List bytes) {
    if (bytes.isEmpty) return '';

    // UTF-8 BOM
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }

    // UTF-16 LE BOM
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return _decodeUtf16(bytes.sublist(2), littleEndian: true);
    }

    // UTF-16 BE BOM
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return _decodeUtf16(bytes.sublist(2), littleEndian: false);
    }

    // Try strict UTF-8 first; if it throws, the file is almost certainly CP1256.
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return decodeWindows1256(bytes);
    }
  }

  static String decodeWindows1256(Uint8List bytes) {
    final codeUnits = List<int>.filled(bytes.length, 0);
    for (int i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      codeUnits[i] = b < 0x80 ? b : _cp1256Table[b - 0x80];
    }
    return String.fromCharCodes(codeUnits);
  }

  static String _decodeUtf16(Uint8List bytes, {required bool littleEndian}) {
    final len = bytes.length ~/ 2;
    final codeUnits = List<int>.filled(len, 0);
    for (int i = 0; i < len; i++) {
      final b0 = bytes[i * 2];
      final b1 = bytes[i * 2 + 1];
      codeUnits[i] = littleEndian ? (b0 | (b1 << 8)) : ((b0 << 8) | b1);
    }
    return String.fromCharCodes(codeUnits);
  }

  /// Normalizes Persian characters and injects RTL BiDi embedding on Persian dialogue lines.
  static String repairText(String raw) {
    final normalized = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\uFEFF', '')
        .replaceAll('ي', 'ی')
        .replaceAll('ى', 'ی')
        .replaceAll('ك', 'ک')
        .replaceAll('ة', 'ه');

    final lines = normalized.split('\n');
    final fixedLines = <String>[];

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty ||
          _indexLine.hasMatch(trimmed) ||
          _srtTimingLine.hasMatch(trimmed)) {
        fixedLines.add(trimmed);
        continue;
      }

      if (_persianArabicChars.hasMatch(trimmed)) {
        // Strip stale directional marks before wrapping cleanly with RLE..PDF.
        final clean = trimmed.replaceAll(RegExp(r'[\u200E\u200F\u202A-\u202E]'), '');
        fixedLines.add('\u202B$clean\u202C');
      } else {
        fixedLines.add(trimmed);
      }
    }

    return fixedLines.join('\n');
  }

  /// Shifts every SRT cue timestamp by [offsetSec] seconds (clamped at 00:00:00,000).
  static String shiftSrtTimestamps(String srtContent, double offsetSec) {
    if (offsetSec.abs() < 0.001) return srtContent;

    final offsetMs = (offsetSec * 1000).round();
    final lines = srtContent.split('\n');
    final out = <String>[];

    for (final line in lines) {
      final match = _srtTimingLine.firstMatch(line);
      if (match == null) {
        out.add(line);
        continue;
      }

      final startMs = _toMs(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
        int.parse(match.group(4)!),
      );
      final endMs = _toMs(
        int.parse(match.group(5)!),
        int.parse(match.group(6)!),
        int.parse(match.group(7)!),
        int.parse(match.group(8)!),
      );
      final trailing = match.group(9) ?? '';

      final shiftedStart = (startMs + offsetMs).clamp(0, 359999999);
      final shiftedEnd = (endMs + offsetMs).clamp(shiftedStart + 50, 359999999);

      out.add('${_formatMs(shiftedStart)} --> ${_formatMs(shiftedEnd)}$trailing');
    }

    return out.join('\n');
  }

  static int _toMs(int h, int m, int s, int ms) {
    return (((h * 60 + m) * 60) + s) * 1000 + ms;
  }

  static String _formatMs(int totalMs) {
    final h = totalMs ~/ 3600000;
    final m = (totalMs % 3600000) ~/ 60000;
    final s = (totalMs % 60000) ~/ 1000;
    final ms = totalMs % 1000;

    final hh = h.toString().padLeft(2, '0');
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    final mmm = ms.toString().padLeft(3, '0');
    return '$hh:$mm:$ss,$mmm';
  }
}
