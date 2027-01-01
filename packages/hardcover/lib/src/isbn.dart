/// The ISBN-13 for an ISBN in any form, such as with hyphens or with 10 digits. Returns
/// anything else without changing more than spaces and hyphens.
String toIsbn13(String isbn) {
  final digits = isbn.replaceAll(RegExp(r'[\s\-‐‑–]'), '');
  if (!RegExp(r'^\d{9}[\dXx]$').hasMatch(digits)) return digits;
  final start = '978${digits.substring(0, 9)}';
  var sum = 0;
  for (var i = 0; i < start.length; i++) {
    sum += int.parse(start[i]) * (i.isEven ? 1 : 3);
  }
  return '$start${(10 - sum % 10) % 10}';
}
