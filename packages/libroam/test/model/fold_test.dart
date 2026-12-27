import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/model/fold.dart';

void main() {
  for (final (text, folded) in [
    ('The Way of Kings', 'the way of kings'),
    ('J.R.R. Tolkien', 'jrr tolkien'),
    ('J. R. R. Tolkien', 'j r r tolkien'),
    ("The Handmaid's Tale", 'the handmaids tale'),
    ('The Handmaid\u2019s Tale', 'the handmaids tale'),
    ('  Jo Nesbø – Snømannen!  ', 'jo nesbo snomannen'),
    ('Gabriel García Márquez', 'gabriel garcia marquez'),
    // With the accent as a letter of its own.
    ('Garci\u0301a', 'garcia'),
    ('Thích Nhất Hạnh', 'thich nhat hanh'),
    ('Nha\u0302\u0301t', 'nhat'),
    ('Nguyễn Dữ, Trương', 'nguyen du truong'),
    ('Ṣalāḥ', 'salah'),
    ('Hawai\u02bbi', 'hawaii'),
    ('Νίκος Καζαντζάκης', 'νικος καζαντζακης'),
    ('Straße & Œuvre', 'strasse oeuvre'),
    ('İstanbul', 'istanbul'),
    ('Толсто\u0439', fold('Толсто\u0438\u0306')),
    ('Мастер и Маргарита', 'мастер и маргарита'),
    ('三体', '三体'),
    ('हिन्दी', 'हिन्दी'),
    ('1Q84', '1q84'),
    ('?!', ''),
    ('', ''),
  ]) {
    test('folds "$text"', () => expect(fold(text), folded));
  }
}
