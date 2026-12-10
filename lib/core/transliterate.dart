/// Converts Bangla (and Hindi) script to English letters (Banglish / Hinglish).
/// For example: "আমি তোমাকে ভালোবাসি" -> "Ami tomake bhalobashi"
library;

import 'transliterate_ur.dart';

class _Script {
  const _Script({
    required this.lo,
    required this.hi,
    required this.cons,
    required this.nukta,
    required this.vowels,
    required this.signs,
    required this.marks,
    required this.special,
    required this.nuktaCh,
    required this.inherent,
    required this.digits,
    required this.danda,
    this.bengali = false,
  });

  final int lo, hi;
  final Map<String, String> cons, nukta, vowels, signs, marks, special, danda;
  final String nuktaCh, inherent, digits;
  final bool bengali;

  static const virama = '्'; // Devanagari
  static const viramaBn = '্';

  String get vir => bengali ? viramaBn : virama;

  bool has(int cu) => cu >= lo && cu <= hi;

  bool isLetter(String c) =>
      cons.containsKey(c) || vowels.containsKey(c) || signs.containsKey(c) || marks.containsKey(c);
}

const _bn = _Script(
  lo: 0x0980,
  hi: 0x09FF,
  bengali: true,
  cons: {
    'ক': 'k', 'খ': 'kh', 'গ': 'g', 'ঘ': 'gh', 'ঙ': 'ng',
    'চ': 'ch', 'ছ': 'chh', 'জ': 'j', 'ঝ': 'jh', 'ঞ': 'n',
    'ট': 't', 'ঠ': 'th', 'ড': 'd', 'ঢ': 'dh', 'ণ': 'n',
    'ত': 't', 'থ': 'th', 'দ': 'd', 'ধ': 'dh', 'ন': 'n',
    'প': 'p', 'ফ': 'f', 'ব': 'b', 'ভ': 'bh', 'ম': 'm',
    'য': 'j', 'র': 'r', 'ল': 'l', 'শ': 'sh', 'ষ': 'sh', 'স': 'sh', 'হ': 'h',
    'ড়': 'r', 'ঢ়': 'rh', 'য়': 'y', 'ৎ': 't',
  },
  nukta: {'ড': 'r', 'ঢ': 'rh', 'য': 'y'},
  vowels: {
    'অ': 'o', 'আ': 'a', 'ই': 'i', 'ঈ': 'i', 'উ': 'u', 'ঊ': 'u',
    'ঋ': 'ri', 'এ': 'e', 'ঐ': 'oi', 'ও': 'o', 'ঔ': 'ou',
  },
  signs: {
    'া': 'a', 'ি': 'i', 'ী': 'i', 'ু': 'u', 'ূ': 'u', 'ৃ': 'ri',
    'ে': 'e', 'ৈ': 'oi', 'ো': 'o', 'ৌ': 'ou',
  },
  marks: {'ং': 'ng', 'ঃ': 'h', 'ঁ': 'n'},
  special: {'ক্ষ': 'kkh', 'জ্ঞ': 'gg'},
  nuktaCh: '়',
  inherent: 'o',
  digits: '০১২৩৪৫৬৭৮৯',
  danda: {'।': '.'},
);

const _hi = _Script(
  lo: 0x0900,
  hi: 0x097F,
  cons: {
    'क': 'k', 'ख': 'kh', 'ग': 'g', 'घ': 'gh', 'ङ': 'ng',
    'च': 'ch', 'छ': 'chh', 'ज': 'j', 'झ': 'jh', 'ञ': 'n',
    'ट': 't', 'ठ': 'th', 'ड': 'd', 'ढ': 'dh', 'ण': 'n',
    'त': 't', 'थ': 'th', 'द': 'd', 'ध': 'dh', 'न': 'n',
    'प': 'p', 'फ': 'f', 'ब': 'b', 'भ': 'bh', 'म': 'm',
    'य': 'y', 'र': 'r', 'ल': 'l', 'व': 'v', 'श': 'sh', 'ष': 'sh', 'स': 's', 'ह': 'h', 'ळ': 'l',
    'क़': 'q', 'ख़': 'kh', 'ग़': 'g', 'ज़': 'z', 'ड़': 'd', 'ढ़': 'rh', 'फ़': 'f',
  },
  nukta: {'क': 'q', 'ख': 'kh', 'ग': 'g', 'ज': 'z', 'ड': 'd', 'ढ': 'rh', 'फ': 'f'},
  vowels: {
    'अ': 'a', 'आ': 'a', 'इ': 'i', 'ई': 'i', 'उ': 'u', 'ऊ': 'u',
    'ऋ': 'ri', 'ए': 'e', 'ऐ': 'ai', 'ओ': 'o', 'औ': 'au', 'ऑ': 'o',
  },
  signs: {
    'ा': 'a', 'ि': 'i', 'ी': 'i', 'ु': 'u', 'ू': 'u', 'ृ': 'ri',
    'े': 'e', 'ै': 'ai', 'ो': 'o', 'ौ': 'au', 'ॉ': 'o',
  },
  marks: {'ं': 'n', 'ः': 'h', 'ँ': 'n'},
  special: {'क्ष': 'ksh', 'ज्ञ': 'gy'},
  nuktaCh: '़',
  inherent: 'a',
  digits: '०१२३४५६७८९',
  danda: {'।': '.', '॥': '.'},
);

_Script? _scriptOf(String ch) {
  final cu = ch.codeUnitAt(0);
  if (_bn.has(cu)) return _bn;
  if (_hi.has(cu)) return _hi;
  return null;
}

bool hasIndicScript(String s) {
  for (var i = 0; i < s.length; i++) {
    final cu = s.codeUnitAt(i);
    if (_bn.has(cu) || _hi.has(cu)) return true;
  }
  return hasArabicScript(s);
}

/// Romanizes the whole text. Returns it unchanged if there is no Indic script.
String romanize(String text) {
  if (!hasIndicScript(text)) return text;
  if (hasArabicScript(text)) {
    text = romanizeArabic(text); // Urdu
    if (!hasIndicScript(text)) return text;
  }

  final out = StringBuffer();
  final n = text.length;
  var i = 0;
  var prevKept = false; // was the previous consonant's inherent vowel written?

  while (i < n) {
    final ch = text[i];
    if (ch == '‌' || ch == '‍') {
      i++;
      continue;
    }
    final t = _scriptOf(ch);
    if (t == null) {
      out.write(ch);
      prevKept = false;
      i++;
      continue;
    }

    bool letterAt(int k) => k < n && _scriptOf(text[k]) == t && t.isLetter(text[k]);

    if (t.cons.containsKey(ch)) {
      String base;
      var j = i + 1;
      final sp = text.substring(i, i + 3 <= n ? i + 3 : n);
      if (t.special.containsKey(sp)) {
        base = t.special[sp]!;
        j = i + 3;
      } else {
        base = t.cons[ch]!;
        if (j < n && text[j] == t.nuktaCh) {
          base = t.nukta[ch] ?? base;
          j++;
        }
        // Bangla স: 's' in a conjunct, otherwise 'sh'
        if (t.bengali && ch == 'স' && j < n && text[j] == t.vir) base = 's';
      }

      if (j < n && t.signs.containsKey(text[j])) {
        out.write(base + t.signs[text[j]]!);
        i = j + 1;
        prevKept = false;
        continue;
      }
      if (j < n && text[j] == t.vir) {
        out.write(base);
        i = j + 1;
        prevKept = false;
        continue;
      }
      // inherent vowel: dropped at the end of a word
      if (!letterAt(j)) {
        out.write(base);
        i = j;
        prevKept = false;
        continue;
      }
      // schwa deletion in the middle: "করছি" -> korchhi
      var del = false;
      if (prevKept && t.cons.containsKey(text[j])) {
        var k = j + 1;
        if (k < n && text[k] == t.nuktaCh) k++;
        final yFinal = !letterAt(k) && !(k < n && text[k] == t.vir);
        del = !yFinal;
      }
      if (del) {
        out.write(base);
        prevKept = false;
      } else {
        out.write(base + t.inherent);
        prevKept = true;
      }
      i = j;
      continue;
    }

    prevKept = false;
    if (t.vowels.containsKey(ch)) {
      out.write(t.vowels[ch]);
    } else if (t.signs.containsKey(ch)) {
      out.write(t.signs[ch]);
    } else if (t.marks.containsKey(ch)) {
      out.write(t.marks[ch]);
    } else if (t.digits.contains(ch)) {
      out.write(t.digits.indexOf(ch));
    } else if (t.danda.containsKey(ch)) {
      out.write(t.danda[ch]);
    }
    i++;
  }
  return out.toString();
}

/// A lyrics line: romanized, with the first letter capitalized.
String romanizeLine(String line) {
  if (!hasIndicScript(line)) return line;
  final r = romanize(line).trim();
  if (r.isEmpty) return r;
  return r[0].toUpperCase() + r.substring(1);
}
