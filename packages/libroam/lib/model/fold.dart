/// Latin, Greek, and Cyrillic letters by what they are without an accent. Has every one
/// that Unicode can take apart (NFD), since Dart can't, and some that it can't.
const _plain = {
  'a': 'àáâãäåāăąǎǟǡǻȁȃȧḁạảấầẩẫậắằẳẵặ',
  'b': 'ḃḅḇ',
  'c': 'çćĉċčḉ',
  'd': 'ðďđḋḍḏḑḓ',
  'e': 'èéêëēĕėęěȅȇȩḕḗḙḛḝẹẻẽếềểễệ',
  'f': 'ḟ',
  'g': 'ĝğġģǧǵḡ',
  'h': 'ĥħȟḣḥḧḩḫẖ',
  'i': 'ìíîïĩīĭįıǐȉȋḭḯỉị',
  'j': 'ĵǰ',
  'k': 'ķǩḱḳḵ',
  'l': 'ĺļľŀłḷḹḻḽ',
  'm': 'ḿṁṃ',
  'n': 'ñńņňŋǹṅṇṉṋ',
  'o': 'òóôõöøǿōŏőơǒǫǭȍȏȫȭȯȱṍṏṑṓọỏốồổỗộớờởỡợ',
  'p': 'ṕṗ',
  'r': 'ŕŗřȑȓṙṛṝṟ',
  's': 'śŝşšșṡṣṥṧṩ',
  't': 'ţťŧțṫṭṯṱẗ',
  'u': 'ùúûüũūŭůűųưǔǖǘǚǜȕȗṳṵṷṹṻụủứừửữự',
  'v': 'ṽṿ',
  'w': 'ŵẁẃẅẇẉẘ',
  'x': 'ẋẍ',
  'y': 'ýÿŷȳẏẙỳỵỷỹ',
  'z': 'źżžẑẓẕ',
  'ſ': 'ẛ',
  'ʒ': 'ǯ',
  'α': 'άἀἁἂἃἄἅἆἇὰάᾀᾁᾂᾃᾄᾅᾆᾇᾰᾱᾲᾳᾴᾶᾷ',
  'ε': 'έἐἑἒἓἔἕὲέ',
  'η': 'ήἠἡἢἣἤἥἦἧὴήᾐᾑᾒᾓᾔᾕᾖᾗῂῃῄῆῇ',
  'ι': 'ΐίϊἰἱἲἳἴἵἶἷὶίιῐῑῒΐῖῗ',
  'ο': 'όὀὁὂὃὄὅὸό',
  'ρ': 'ῤῥ',
  'υ': 'ΰϋύὐὑὒὓὔὕὖὗὺύῠῡῢΰῦῧ',
  'ω': 'ώὠὡὢὣὤὥὦὧὼώᾠᾡᾢᾣᾤᾥᾦᾧῲῳῴῶῷ',
  'а': 'ӑӓ',
  'г': 'ѓ',
  'е': 'ѐёӗ',
  'ж': 'ӂӝ',
  'з': 'ӟ',
  'и': 'йѝӣӥ',
  'к': 'ќ',
  'о': 'ӧ',
  'у': 'ўӯӱӳ',
  'ч': 'ӵ',
  'ы': 'ӹ',
  'э': 'ӭ',
  'і': 'ї',
  'ѵ': 'ѷ',
  'ә': 'ӛ',
  'ө': 'ӫ',
  'ae': 'æǣǽ',
  'oe': 'œ',
  'ss': 'ß',
  'th': 'þ',
};

final _folded = {
  for (final MapEntry(key: plain, value: letters) in _plain.entries)
    for (final letter in letters.runes) letter: plain,
};

/// Apostrophes, also those that are letters, and the period.
const _insideWords = {0x27, 0x2018, 0x2019, 0x2bb, 0x2bc, 0x2e};

final _word = RegExp(r'[\p{L}\p{M}\p{N}]', unicode: true);

/// Text to compare what people type or write differently: without case, accents, and
/// punctuation, and with one space between words.
String fold(String text) {
  final folded = StringBuffer();
  var needsSpace = false;
  for (final rune in text.toLowerCase().runes) {
    final String? letters;
    if (rune >= 0x61 && rune <= 0x7a || rune >= 0x30 && rune <= 0x39) {
      letters = String.fromCharCode(rune);
    } else if (_insideWords.contains(rune)) {
      // Such as in `J.R.R.`.
      continue;
    } else if (rune < 0x80) {
      letters = null;
    } else if (rune >= 0x300 && rune <= 0x36f) {
      // An accent on its own.
      continue;
    } else {
      final letter = String.fromCharCode(rune);
      letters = _folded[rune] ?? (_word.hasMatch(letter) ? letter : null);
    }
    if (letters == null) {
      needsSpace = folded.isNotEmpty;
      continue;
    }
    if (needsSpace) folded.write(' ');
    needsSpace = false;
    folded.write(letters);
  }
  return folded.toString();
}
