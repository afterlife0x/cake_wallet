import "dart:typed_data";

// Native code owns its memory. Browsers expose only managed byte arrays.
import "memory_browser.dart" if (dart.library.ffi) "memory_native.dart";

export "memory_browser.dart" if (dart.library.ffi) "memory_native.dart"
    show withSteadyTiming, zeroize;

// Only tests set this, when they compile. Other builds leave the list out.
const _tracking = bool.fromEnvironment("threshold_recovery.track_buffers");

/// Every buffer handed out, so that a test can check that all were wiped.
final trackedBuffers = <Uint8List>[];

/// A zeroed buffer for a key or a share. On native platforms it lives outside
/// the Dart heap, so the garbage collector never moves it and leaves an old copy
/// behind that nobody can wipe. In browsers wiping is best effort.
///
/// Call [zeroize] when done. The memory is freed once nothing refers to it, or
/// when the isolate that made it ends. Never let the host have such a buffer:
/// it may pass it on to another isolate, which would then read freed memory.
Uint8List secretBuffer(int length) {
  final buffer = allocate(length);
  if (_tracking) trackedBuffers.add(buffer);
  return buffer;
}

/// A copy of [source] in a [secretBuffer].
Uint8List secretCopy(Uint8List source) =>
    secretBuffer(source.length)..setAll(0, source);
