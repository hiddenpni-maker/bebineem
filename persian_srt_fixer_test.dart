import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bebineem/features/subtitle/persian_srt_fixer.dart';

void main() {
  group('PersianSrtFixer', () {
    test('decodes Windows-1256 Persian bytes and wraps RTL marks', () {
      // CP1256 for "سلام!" -> س(0xD3) ل(0xE1) ا(0xC7) م(0xE3) !(0x21)
      final cp1256Bytes = Uint8List.fromList([
        0x31, 0x0A, // "1\n"
        ...('00:00:01,000 --> 00:00:03,000\n'.codeUnits),
        0xD3, 0xE1, 0xC7, 0xE3, 0x21, // "سلام!"
      ]);

      final repaired = PersianSrtFixer.repairBytes(cp1256Bytes);
      expect(repaired, contains('\u202Bسلام!\u202C'));
    });

    test('normalizes Arabic Yeh and Kaf to standard Persian', () {
      const input = '1\n00:00:01,000 --> 00:00:02,000\nكتاب خوبي بود.';
      final repaired = PersianSrtFixer.repairText(input);
      expect(repaired, contains('کتاب خوبی بود.'));
    });

    test('shifts SRT timestamps forward and backward accurately', () {
      const srt = '1\n00:00:02,500 --> 00:00:05,000\nتست زیرنویس';
      final shiftedPlus = PersianSrtFixer.shiftSrtTimestamps(srt, 1.5);
      expect(shiftedPlus, contains('00:00:04,000 --> 00:00:06,500'));

      final shiftedMinus = PersianSrtFixer.shiftSrtTimestamps(srt, -3.0);
      expect(shiftedMinus, contains('00:00:00,000 --> 00:00:02,000'));
    });
  });
}
