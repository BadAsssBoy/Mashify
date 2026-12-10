/// Converts Urdu / Arabic-script text to English letters (Roman Urdu) — offline fallback.
/// Urdu doesn't write short vowels, so this is only an approximate conversion.
library;

bool hasArabicScript(String s) {
  for (var i = 0; i < s.length; i++) {
    final cu = s.codeUnitAt(i);
    if ((cu >= 0x0600 && cu <= 0x06FF) ||
        (cu >= 0x0750 && cu <= 0x077F) ||
        (cu >= 0xFB50 && cu <= 0xFDFF) ||
        (cu >= 0xFE70 && cu <= 0xFEFF)) {
      return true;
    }
  }
  return false;
}

bool _isArabic(String ch) => hasArabicScript(ch);

const _cons = <String, String>{
  'ب': 'b', 'پ': 'p', 'ت': 't', 'ٹ': 't', 'ث': 's', 'ج': 'j', 'چ': 'ch', 'ح': 'h',
  'خ': 'kh', 'د': 'd', 'ڈ': 'd', 'ذ': 'z', 'ر': 'r', 'ڑ': 'r', 'ز': 'z', 'ژ': 'zh',
  'س': 's', 'ش': 'sh', 'ص': 's', 'ض': 'z', 'ط': 't', 'ظ': 'z', 'غ': 'gh', 'ف': 'f',
  'ق': 'q', 'ک': 'k', 'ك': 'k', 'گ': 'g', 'ل': 'l', 'م': 'm', 'ن': 'n', 'ں': 'n',
  'ہ': 'h', 'ه': 'h', 'ۂ': 'h', 'ع': '', 'ء': '',
};

const _digits = '٠١٢٣٤٥٦٧٨٩';
const _digitsUr = '۰۱۲۳۴۵۶۷۸۹';

class _Tok {
  _Tok(this.s, this.cons);
  String s;
  final bool cons;
}

String _word(String w) {
  final toks = <_Tok>[];
  _Tok? last() => toks.isEmpty ? null : toks.last;
  for (var i = 0; i < w.length; i++) {
    final ch = w[i];
    final prevCons = last()?.cons ?? false;
    final atStart = toks.isEmpty;
    if (_cons.containsKey(ch)) {
      toks.add(_Tok(_cons[ch]!, _cons[ch]!.isNotEmpty));
    } else if (ch == 'ھ') {
      final l = last();
      if (l != null && l.cons) {
        l.s += 'h';
      } else {
        toks.add(_Tok('h', true));
      }
    } else if (ch == 'ا') {
      toks.add(_Tok(atStart ? 'a' : 'a', false));
    } else if (ch == 'آ') {
      toks.add(_Tok('aa', false));
    } else if (ch == 'و') {
      if (atStart || !prevCons) {
        toks.add(_Tok('v', true));
      } else {
        toks.add(_Tok('o', false));
      }
    } else if (ch == 'ی' || ch == 'ي' || ch == 'ى') {
      if (atStart || !prevCons) {
        toks.add(_Tok('y', true));
      } else {
        toks.add(_Tok('i', false));
      }
    } else if (ch == 'ے' || ch == 'ۓ' || ch == 'ئ') {
      toks.add(_Tok('e', false));
    } else if (ch == 'َ') {
      toks.add(_Tok('a', false));
    } else if (ch == 'ِ') {
      toks.add(_Tok('i', false));
    } else if (ch == 'ُ') {
      toks.add(_Tok('u', false));
    } else if (ch == 'ً') {
      toks.add(_Tok('an', false));
    } else if (ch == 'ٰ') {
      toks.add(_Tok('a', false));
    } else if (ch == 'ّ') {
      final l = last();
      if (l != null && l.cons) toks.add(_Tok(l.s, true)); // shadda = doubled consonant
    }
    // the rest (sukun, etc.) is ignored
  }
  final out = StringBuffer();
  for (var i = 0; i < toks.length; i++) {
    out.write(toks[i].s);
    // insert 'a' between two consonants (not at the end of a word)
    if (toks[i].cons && i + 1 < toks.length && toks[i + 1].cons && toks[i].s != toks[i + 1].s) {
      out.write('a');
    }
  }
  return out.toString();
}

String romanizeArabic(String text) {
  if (!hasArabicScript(text)) return text;
  final out = StringBuffer();
  final w = StringBuffer();
  void flush() {
    if (w.isNotEmpty) {
      out.write(_word(w.toString()));
      w.clear();
    }
  }

  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    if (ch == '‌' || ch == '‍' || ch == '‏' || ch == '‎') continue;
    if (_isArabic(ch)) {
      final d = _digits.indexOf(ch);
      final d2 = _digitsUr.indexOf(ch);
      if (d >= 0 || d2 >= 0) {
        flush();
        out.write(d >= 0 ? d : d2);
      } else if (ch == '،') {
        flush();
        out.write(',');
      } else if (ch == '؟') {
        flush();
        out.write('?');
      } else if (ch == '۔') {
        flush();
        out.write('.');
      } else {
        w.write(ch);
      }
    } else {
      flush();
      out.write(ch);
    }
  }
  flush();
  return out.toString();
}
