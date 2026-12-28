import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart';

/// For covers that can't be read.
const _neutral = 0xFF2A2A2E;

/// A dark color that goes with an image, as ARGB. Light text is readable on it.
int coverColor(Uint8List bytes) {
  final Image? image;
  try {
    image = decodeImage(bytes);
  } catch (_) {
    // Decoders throw all kinds of errors for broken files.
    return _neutral;
  }
  if (image == null) return _neutral;

  // Colorful pixels count more, or most covers would come out gray.
  var (red, green, blue, weights) = (0.0, 0.0, 0.0, 0.0);
  const samples = 32;
  for (var y = 0; y < samples; y++) {
    for (var x = 0; x < samples; x++) {
      final pixel = image.getPixel(
        x * image.width ~/ samples,
        y * image.height ~/ samples,
      );
      final (r, g, b) = (
        pixel.rNormalized.toDouble(),
        pixel.gNormalized.toDouble(),
        pixel.bNormalized.toDouble(),
      );
      final weight = 0.05 + max(r, max(g, b)) - min(r, min(g, b));
      red += r * weight;
      green += g * weight;
      blue += b * weight;
      weights += weight;
    }
  }
  return _darken(red / weights, green / weights, blue / weights);
}

/// Keeps the hue, and limits how bright and how colorful it is.
int _darken(double red, double green, double blue) {
  const lightness = 0.2;
  const maxSaturation = 0.5;
  final high = max(red, max(green, blue));
  final low = min(red, min(green, blue));
  final middle = (high + low) / 2;
  final spread = high - low;
  final saturation = spread == 0
      ? 0.0
      : min(maxSaturation, spread / (1 - (2 * middle - 1).abs()));

  // How far each part is from the middle stays the same, compared to the others.
  int part(double value) {
    final distance = spread == 0 ? 0.0 : (value - middle) / (spread / 2);
    return ((lightness + distance * saturation * lightness) * 255).round();
  }

  return 0xFF << 24 | part(red) << 16 | part(green) << 8 | part(blue);
}
