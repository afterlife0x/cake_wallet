part of "../engine.dart";

// Polynomial basis, modulus x^8+x^4+x^3+x+1 (0x11b).
// Fixed eight rounds, masks instead of secret branches or indexed tables.
int _multiply(int a, int b) {
  var product = 0;
  for (var bit = 0; bit < 8; bit++) {
    product ^= a & -(b & 1);
    a = ((a << 1) & 255) ^ (0x1b & -(a >> 7));
    b >>= 1;
  }
  return product;
}

int _inverse(int x) {
  // x^254 for nonzero x. Denominators use distinct public indices.
  var result = 1;
  for (var bit = 7; bit >= 0; bit--) {
    result = _multiply(result, result);
    if (bit != 0) result = _multiply(result, x);
  }
  return result;
}

void _split(Uint8List secret, int t, int n, Uint8List output) {
  final random = Random.secure();
  final coefficients = Uint8List(t - 1);
  try {
    for (var byte = 0; byte < 32; byte++) {
      // Independent uniform coefficients, including zero.
      for (var k = 0; k < coefficients.length; k++) {
        coefficients[k] = random.nextInt(256);
      }
      for (var x = 1; x <= n; x++) {
        var y = coefficients.last;
        for (var k = coefficients.length - 2; k >= 0; k--) {
          y = _multiply(y, x) ^ coefficients[k];
        }
        output[(x - 1) * 32 + byte] = _multiply(y, x) ^ secret[byte];
      }
    }
  } finally {
    memory.zeroize(coefficients);
  }
}

// The indices are public, distinct and nonzero. Reuse each Lagrange
// denominator across all extra-share checks and recovery at x = 0.
final class _Interpolation {
  _Interpolation(this._xs) : _weights = Uint8List(_xs.length) {
    for (var i = 0; i < _xs.length; i++) {
      var denominator = 1;
      for (var j = 0; j < _xs.length; j++) {
        if (j != i) {
          denominator = _multiply(denominator, _xs[i] ^ _xs[j]);
        }
      }
      _weights[i] = _inverse(denominator);
    }
  }

  final Uint8List _xs;
  final Uint8List _weights;

  // Prefix and suffix products give every numerator in two linear passes.
  // Only public coordinates are held in temporary arrays.
  void evaluate(Uint8List points, Uint8List output, {int at = 0}) {
    final prefix = Uint8List(_xs.length);
    var product = 1;
    for (var i = 0; i < _xs.length; i++) {
      prefix[i] = product;
      product = _multiply(product, at ^ _xs[i]);
    }
    var suffix = 1;
    memory.zeroize(output);
    for (var i = _xs.length - 1; i >= 0; i--) {
      final weight = _multiply(_weights[i], _multiply(prefix[i], suffix));
      for (var k = 0; k < 32; k++) {
        output[k] ^= _multiply(points[i * 32 + k], weight);
      }
      suffix = _multiply(suffix, at ^ _xs[i]);
    }
  }
}
