import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/cryptoaes/js_unpacker.dart';

const _digits =
    '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';

String _encode(int value, int radix) {
  var out = '';
  do {
    out = _digits[value % radix] + out;
    value ~/= radix;
  } while (value > 0);
  return out;
}

/// What Dean Edwards' packer emits: every word replaced by its index in the
/// symbol table, written in [radix].
String _pack(List<String> words, int radix) {
  final payload = [for (var i = 0; i < words.length; i++) _encode(i, radix)]
      .join(';');
  return "eval(function(p,a,c,k,e,d){return p}('$payload',$radix,"
      "${words.length},'${words.join('|')}'.split('|'),0,{}))";
}

void main() {
  // The packer uses the word count as radix when a script has fewer than 62
  // words. Only 52 and 54 had an alphabet, so any other radix between 37 and
  // 61 decoded every word as the first one.
  for (final count in [30, 40, 45, 52, 54, 58, 62, 80]) {
    test('$count words unpack to the original text', () {
      final words = [for (var i = 0; i < count; i++) 'w$i'];
      final radix = count < 62 ? count : 62;
      expect(JsUnpacker.unpackAndCombine(_pack(words, radix)), words.join(';'));
    });
  }

  test('a word outside the symbol table is kept', () {
    expect(
      JsUnpacker.unpackAndCombine(
        "eval(function(p,a,c,k,e,d){return p}('0;Z',40,1,'one'.split('|'),0,{}))",
      ),
      'one;Z',
    );
  });
}
