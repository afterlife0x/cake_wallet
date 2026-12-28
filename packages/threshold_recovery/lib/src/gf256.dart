import "dart:typed_data";

import "memory.dart";

// Shamir sharing over GF(256) with modulus x^8+x^4+x^3+x+1 (0x11b), as in AES.
// Not exported: hosts use engine.dart, tests check this file exhaustively.

/// Fixed eight rounds, masks instead of secret branches or indexed tables.
int multiply(int a, int b) {
  var product = 0;
  for (var bit = 0; bit < 8; bit++) {
    product ^= a & -(b & 1);
    a = ((a << 1) & 255) ^ (0x1b & -(a >> 7));
    b >>= 1;
  }
  return product;
}

/// x^254 for nonzero x. Denominators use distinct public indices.
int inverse(int x) {
  var result = 1;
  for (var bit = 7; bit >= 0; bit--) {
    result = multiply(result, result);
    if (bit != 0) result = multiply(result, x);
  }
  return result;
}

/// Writes the points 1..[n] of one random polynomial of degree [t] - 1 per
/// byte. The byte is the constant term. [random] returns uniform bytes.
void sharePoints(
    Uint8List secret, int t, int n, int Function() random, Uint8List output) {
  final coefficients = secretBuffer(t - 1);
  try {
    for (var byte = 0; byte < secret.length; byte++) {
      // Independent uniform coefficients, including zero. Excluding zero would
      // leak a little about the secret each time it is shared again.
      for (var k = 0; k < coefficients.length; k++) {
        coefficients[k] = random();
      }
      for (var x = 1; x <= n; x++) {
        var y = coefficients.last;
        for (var k = coefficients.length - 2; k >= 0; k--) {
          y = multiply(y, x) ^ coefficients[k];
        }
        output[(x - 1) * secret.length + byte] = multiply(y, x) ^ secret[byte];
      }
    }
  } finally {
    zeroize(coefficients);
  }
}

/// Whether the last [t] of the [n] points rebuild [secret] and every other
/// point lies on the same polynomials.
bool pointsEncode(Uint8List secret, int t, int n, Uint8List points) {
  final size = secret.length;
  final base = Uint8List.sublistView(points, (n - t) * size, n * size);
  final line =
      Interpolation(Uint8List.fromList(List.generate(t, (i) => n - t + 1 + i)));
  final value = secretBuffer(size);
  var difference = 0;
  try {
    for (var x = 0; x <= n - t; x++) {
      line.evaluate(base, value, at: x);
      for (var k = 0; k < size; k++) {
        difference |=
            value[k] ^ (x == 0 ? secret[k] : points[(x - 1) * size + k]);
      }
    }
    return difference == 0;
  } finally {
    zeroize(value);
  }
}

/// The indices are public, distinct and nonzero. Each Lagrange denominator is
/// reused across all extra-share checks and recovery at x = 0.
final class Interpolation {
  Interpolation(this._xs) : _weights = Uint8List(_xs.length) {
    for (var i = 0; i < _xs.length; i++) {
      var denominator = 1;
      for (var j = 0; j < _xs.length; j++) {
        if (j != i) {
          denominator = multiply(denominator, _xs[i] ^ _xs[j]);
        }
      }
      _weights[i] = inverse(denominator);
    }
  }

  final Uint8List _xs;
  final Uint8List _weights;

  /// Prefix and suffix products give every numerator in two linear passes.
  /// Only public coordinates are held in temporary arrays.
  void evaluate(Uint8List points, Uint8List output, {int at = 0}) {
    final prefix = Uint8List(_xs.length);
    var product = 1;
    for (var i = 0; i < _xs.length; i++) {
      prefix[i] = product;
      product = multiply(product, at ^ _xs[i]);
    }
    var suffix = 1;
    zeroize(output);
    for (var i = _xs.length - 1; i >= 0; i--) {
      final weight = multiply(_weights[i], multiply(prefix[i], suffix));
      for (var k = 0; k < output.length; k++) {
        output[k] ^= multiply(points[i * output.length + k], weight);
      }
      suffix = multiply(suffix, at ^ _xs[i]);
    }
  }
}
