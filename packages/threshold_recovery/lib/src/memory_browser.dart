import "dart:typed_data";

/// Best effort in managed browser memory, including JS and Wasm builds.
void zeroize(Uint8List? buffer) {
  buffer?.fillRange(0, buffer.length, 0);
}
