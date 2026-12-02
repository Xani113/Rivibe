/// Offline rule-based phonetic Romanizer for lyrics written in Devanagari
/// (Hindi/Marathi), Gurmukhi (Punjabi), Hangul (Korean), and Japanese Kana.
class LyricRomanizer {
  const LyricRomanizer._();

  /// Returns `true` when [text] contains any supported non-Latin script characters.
  static bool hasNonLatinScript(String text) {
    for (final code in text.runes) {
      if (_isDevanagari(code) || _isGurmukhi(code) || _isHangulSyllable(code) || _isKana(code)) {
        return true;
      }
    }
    return false;
  }

  /// Transliterates supported non-Latin scripts inside [text] into readable
  /// Latin phonetics while preserving Latin words, punctuation, and line breaks.
  static String romanize(String text) {
    if (text.isEmpty || !hasNonLatinScript(text)) return text;

    final runes = text.runes.toList(growable: false);
    final out = StringBuffer();
    var i = 0;

    while (i < runes.length) {
      final code = runes[i];

      if (_isDevanagari(code)) {
        i = _consumeIndicWord(
          runes,
          i,
          out,
          rangeStart: 0x0900,
          rangeEnd: 0x097F,
          vowels: _devaVowels,
          consonants: _devaConsonants,
          matras: _devaMatras,
          marks: _devaMarks,
          virama: 0x094D,
          nukta: 0x093C,
          nuktaMap: _devaNukta,
          doubleMark: -1,
        );
        continue;
      }

      if (_isGurmukhi(code)) {
        i = _consumeIndicWord(
          runes,
          i,
          out,
          rangeStart: 0x0A00,
          rangeEnd: 0x0A7F,
          vowels: _gurmukhiVowels,
          consonants: _gurmukhiConsonants,
          matras: _gurmukhiMatras,
          marks: _gurmukhiMarks,
          virama: 0x0A4D,
          nukta: 0x0A3C,
          nuktaMap: _gurmukhiNukta,
          doubleMark: 0x0A71, // addak
        );
        continue;
      }

      if (_isHangulSyllable(code)) {
        final sIndex = code - 0xAC00;
        final initial = sIndex ~/ (21 * 28);
        final medial = (sIndex % (21 * 28)) ~/ 28;
        final finalIdx = sIndex % 28;
        out.write(_hangulInitials[initial]);
        out.write(_hangulMedials[medial]);
        out.write(_hangulFinals[finalIdx]);
        i++;
        continue;
      }

      if (_isKana(code)) {
        i = _consumeKana(runes, i, out);
        continue;
      }

      out.writeCharCode(code);
      i++;
    }

    return out.toString();
  }

  static bool _isDevanagari(int c) => c >= 0x0900 && c <= 0x097F;
  static bool _isGurmukhi(int c) => c >= 0x0A00 && c <= 0x0A7F;
  static bool _isHangulSyllable(int c) => c >= 0xAC00 && c <= 0xD7A3;
  static bool _isKana(int c) => (c >= 0x3040 && c <= 0x309F) || (c >= 0x30A0 && c <= 0x30FF);

  static int _consumeIndicWord(
    List<int> runes,
    int start,
    StringBuffer out, {
    required int rangeStart,
    required int rangeEnd,
    required Map<int, String> vowels,
    required Map<int, String> consonants,
    required Map<int, String> matras,
    required Map<int, String> marks,
    required int virama,
    required int nukta,
    required Map<int, String> nuktaMap,
    required int doubleMark,
  }) {
    final word = StringBuffer();
    var i = start;
    var doubleNext = false;

    while (i < runes.length && runes[i] >= rangeStart && runes[i] <= rangeEnd) {
      final c = runes[i];

      if (c == doubleMark) {
        doubleNext = true;
        i++;
        continue;
      }

      if (vowels.containsKey(c)) {
        word.write(vowels[c]);
        i++;
        continue;
      }

      if (marks.containsKey(c)) {
        word.write(marks[c]);
        i++;
        continue;
      }

      if (consonants.containsKey(c)) {
        var cons = consonants[c]!;
        var nextIdx = i + 1;
        if (nextIdx < runes.length && runes[nextIdx] == nukta && nuktaMap.containsKey(c)) {
          cons = nuktaMap[c]!;
          nextIdx++;
        }

        if (doubleNext && cons.isNotEmpty) {
          word.write(cons[0]);
          doubleNext = false;
        }
        word.write(cons);

        if (nextIdx < runes.length && runes[nextIdx] == virama) {
          i = nextIdx + 1;
          continue;
        }
        if (nextIdx < runes.length && matras.containsKey(runes[nextIdx])) {
          word.write(matras[runes[nextIdx]]);
          i = nextIdx + 1;
          continue;
        }

        // Standard schwa deletion at word-final consonant when preceded by letters.
        final hasMoreInWord =
            nextIdx < runes.length && runes[nextIdx] >= rangeStart && runes[nextIdx] <= rangeEnd;
        if (hasMoreInWord || word.length == cons.length) {
          word.write('a');
        }
        i = nextIdx;
        continue;
      }

      if (matras.containsKey(c)) {
        word.write(matras[c]);
        i++;
        continue;
      }

      // Digits or unknown symbol in same Unicode block
      if (c >= 0x0966 && c <= 0x096F) {
        word.writeCharCode(0x30 + (c - 0x0966));
      } else if (c >= 0x0A66 && c <= 0x0A6F) {
        word.writeCharCode(0x30 + (c - 0x0A66));
      }
      i++;
    }

    out.write(word.toString());
    return i;
  }

  static int _consumeKana(List<int> runes, int i, StringBuffer out) {
    final normalized = _normalizeKanaRune(runes[i]);
    if (normalized == 0x3063) {
      // Sokuon (small tsu): double next initial consonant if available.
      if (i + 1 < runes.length) {
        final next = _kanaTable[_normalizeKanaRune(runes[i + 1])];
        if (next != null && next.isNotEmpty && !_isLatinVowel(next[0])) {
          out.write(next[0]);
        }
      }
      return i + 1;
    }
    if (normalized == 0x30FC) {
      // Chōonpu (long vowel mark): repeat last written vowel if any.
      return i + 1;
    }

    // Check digraph yōon (e.g. き + ゃ -> kya)
    if (i + 1 < runes.length) {
      final pair = '${String.fromCharCode(normalized)}${String.fromCharCode(_normalizeKanaRune(runes[i + 1]))}';
      final digraph = _kanaDigraphs[pair];
      if (digraph != null) {
        out.write(digraph);
        return i + 2;
      }
    }

    out.write(_kanaTable[normalized] ?? String.fromCharCode(runes[i]));
    return i + 1;
  }

  static int _normalizeKanaRune(int c) {
    // Map Katakana block (30A1..30F6) onto Hiragana (3041..3096)
    if (c >= 0x30A1 && c <= 0x30F6) return c - 0x60;
    return c;
  }

  static bool _isLatinVowel(String ch) =>
      ch == 'a' || ch == 'e' || ch == 'i' || ch == 'o' || ch == 'u';

  static const Map<int, String> _devaVowels = {
    0x0904: 'a',
    0x0905: 'a',
    0x0906: 'aa',
    0x0907: 'i',
    0x0908: 'ee',
    0x0909: 'u',
    0x090A: 'oo',
    0x090B: 'ri',
    0x090F: 'e',
    0x0910: 'ai',
    0x0913: 'o',
    0x0914: 'au',
  };

  static const Map<int, String> _devaConsonants = {
    0x0915: 'k',
    0x0916: 'kh',
    0x0917: 'g',
    0x0918: 'gh',
    0x0919: 'ng',
    0x091A: 'ch',
    0x091B: 'chh',
    0x091C: 'j',
    0x091D: 'jh',
    0x091E: 'ny',
    0x091F: 't',
    0x0920: 'th',
    0x0921: 'd',
    0x0922: 'dh',
    0x0923: 'n',
    0x0924: 't',
    0x0925: 'th',
    0x0926: 'd',
    0x0927: 'dh',
    0x0928: 'n',
    0x092A: 'p',
    0x092B: 'ph',
    0x092C: 'b',
    0x092D: 'bh',
    0x092E: 'm',
    0x092F: 'y',
    0x0930: 'r',
    0x0932: 'l',
    0x0933: 'l',
    0x0935: 'v',
    0x0936: 'sh',
    0x0937: 'sh',
    0x0938: 's',
    0x0939: 'h',
  };

  static const Map<int, String> _devaNukta = {
    0x0915: 'q',
    0x0916: 'kh',
    0x0917: 'gh',
    0x091C: 'z',
    0x0921: 'r',
    0x0922: 'rh',
    0x092B: 'f',
  };

  static const Map<int, String> _devaMatras = {
    0x093E: 'aa',
    0x093F: 'i',
    0x0940: 'ee',
    0x0941: 'u',
    0x0942: 'oo',
    0x0943: 'ri',
    0x0947: 'e',
    0x0948: 'ai',
    0x094B: 'o',
    0x094C: 'au',
  };

  static const Map<int, String> _devaMarks = {
    0x0901: 'n',
    0x0902: 'n',
    0x0903: 'h',
    0x0964: '.',
    0x0965: '..',
  };

  static const Map<int, String> _gurmukhiVowels = {
    0x0A05: 'a',
    0x0A06: 'aa',
    0x0A07: 'i',
    0x0A08: 'ee',
    0x0A09: 'u',
    0x0A0A: 'oo',
    0x0A0F: 'e',
    0x0A10: 'ai',
    0x0A13: 'o',
    0x0A14: 'au',
  };

  static const Map<int, String> _gurmukhiConsonants = {
    0x0A15: 'k',
    0x0A16: 'kh',
    0x0A17: 'g',
    0x0A18: 'gh',
    0x0A19: 'ng',
    0x0A1A: 'ch',
    0x0A1B: 'chh',
    0x0A1C: 'j',
    0x0A1D: 'jh',
    0x0A1E: 'ny',
    0x0A1F: 't',
    0x0A20: 'th',
    0x0A21: 'd',
    0x0A22: 'dh',
    0x0A23: 'n',
    0x0A24: 't',
    0x0A25: 'th',
    0x0A26: 'd',
    0x0A27: 'dh',
    0x0A28: 'n',
    0x0A2A: 'p',
    0x0A2B: 'ph',
    0x0A2C: 'b',
    0x0A2D: 'bh',
    0x0A2E: 'm',
    0x0A2F: 'y',
    0x0A30: 'r',
    0x0A32: 'l',
    0x0A35: 'v',
    0x0A38: 's',
    0x0A39: 'h',
    0x0A5C: 'r',
    0x0A72: '',
    0x0A73: '',
  };

  static const Map<int, String> _gurmukhiNukta = {
    0x0A38: 'sh',
    0x0A16: 'kh',
    0x0A17: 'gh',
    0x0A1C: 'z',
    0x0A2B: 'f',
    0x0A32: 'l',
  };

  static const Map<int, String> _gurmukhiMatras = {
    0x0A3E: 'aa',
    0x0A3F: 'i',
    0x0A40: 'ee',
    0x0A41: 'u',
    0x0A42: 'oo',
    0x0A47: 'e',
    0x0A48: 'ai',
    0x0A4B: 'o',
    0x0A4C: 'au',
  };

  static const Map<int, String> _gurmukhiMarks = {
    0x0A01: 'n',
    0x0A02: 'n',
    0x0A70: 'n',
  };

  static const List<String> _hangulInitials = [
    'g', 'kk', 'n', 'd', 'tt', 'r', 'm', 'b', 'pp', 's', 'ss', '', 'j', 'jj', 'ch', 'k', 't', 'p', 'h',
  ];

  static const List<String> _hangulMedials = [
    'a', 'ae', 'ya', 'yae', 'eo', 'e', 'yeo', 'ye', 'o', 'wa', 'wae', 'oe', 'yo', 'u', 'wo', 'we',
    'wi', 'yu', 'eu', 'ui', 'i',
  ];

  static const List<String> _hangulFinals = [
    '', 'k', 'k', 'ks', 'n', 'nj', 'nh', 't', 'l', 'lk', 'lm', 'lb', 'ls', 'lt', 'lp', 'lh', 'm',
    'p', 'ps', 't', 't', 'ng', 't', 't', 'k', 't', 'p', 'h',
  ];

  static const Map<int, String> _kanaTable = {
    0x3042: 'a', 0x3044: 'i', 0x3046: 'u', 0x3048: 'e', 0x304A: 'o',
    0x304B: 'ka', 0x304D: 'ki', 0x304F: 'ku', 0x3051: 'ke', 0x3053: 'ko',
    0x304C: 'ga', 0x304E: 'gi', 0x3050: 'gu', 0x3052: 'ge', 0x3054: 'go',
    0x3055: 'sa', 0x3057: 'shi', 0x3059: 'su', 0x305B: 'se', 0x305D: 'so',
    0x3056: 'za', 0x3058: 'ji', 0x305A: 'zu', 0x305C: 'ze', 0x305E: 'zo',
    0x305F: 'ta', 0x3061: 'chi', 0x3064: 'tsu', 0x3066: 'te', 0x3068: 'to',
    0x3060: 'da', 0x3062: 'ji', 0x3065: 'zu', 0x3067: 'de', 0x3069: 'do',
    0x306A: 'na', 0x306B: 'ni', 0x306C: 'nu', 0x306D: 'ne', 0x306E: 'no',
    0x306F: 'ha', 0x3072: 'hi', 0x3075: 'fu', 0x3078: 'he', 0x307B: 'ho',
    0x3070: 'ba', 0x3073: 'bi', 0x3076: 'bu', 0x3079: 'be', 0x307C: 'bo',
    0x3071: 'pa', 0x3074: 'pi', 0x3077: 'pu', 0x307A: 'pe', 0x307D: 'po',
    0x307E: 'ma', 0x307F: 'mi', 0x3080: 'mu', 0x3081: 'me', 0x3082: 'mo',
    0x3084: 'ya', 0x3086: 'yu', 0x3088: 'yo',
    0x3089: 'ra', 0x308A: 'ri', 0x308B: 'ru', 0x308C: 're', 0x308D: 'ro',
    0x308F: 'wa', 0x3092: 'wo', 0x3093: 'n',
  };

  static const Map<String, String> _kanaDigraphs = {
    'きゃ': 'kya', 'きゅ': 'kyu', 'きょ': 'kyo',
    'しゃ': 'sha', 'しゅ': 'shu', 'しょ': 'sho',
    'ちゃ': 'cha', 'ちゅ': 'chu', 'ちょ': 'cho',
    'にゃ': 'nya', 'にゅ': 'nyu', 'にょ': 'nyo',
    'ひゃ': 'hya', 'ひゅ': 'hyu', 'ひょ': 'hyo',
    'みゃ': 'mya', 'みゅ': 'myu', 'みょ': 'myo',
    'りゃ': 'rya', 'りゅ': 'ryu', 'りょ': 'ryo',
    'ぎゃ': 'gya', 'ぎゅ': 'gyu', 'ぎょ': 'gyo',
    'じゃ': 'ja',  'じゅ': 'ju',  'じょ': 'jo',
    'びゃ': 'bya', 'びゅ': 'byu', 'びょ': 'byo',
    'ぴゃ': 'pya', 'ぴゅ': 'pyu', 'ぴょ': 'pyo',
  };
}
