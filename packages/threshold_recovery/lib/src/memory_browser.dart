import "dart:typed_data";

/// Wipes a writable buffer (only the supplied view). Null is accepted.
void zeroize(Uint8List? buffer) {
  buffer?.fillRange(0, buffer.length, 0);
}

/// Browsers offer no control over how a processor times its work.
T withSteadyTiming<T>(T Function() work) => work();

/// Browsers manage all memory and may copy it.
Uint8List allocate(int length) => Uint8List(length);
