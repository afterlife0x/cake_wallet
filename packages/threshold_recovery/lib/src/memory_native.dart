import "dart:ffi";
import "dart:typed_data";

// Opaque calls into the system C runtime. The compiler cannot see through them,
// so it cannot drop a wipe that nobody reads afterwards. The names must stay
// public: Dart 3.5 to 3.7 crash while compiling a private @Native function
// called with .address. memory.dart does not export them.
@Native<Pointer<Void> Function(Pointer<Uint8>, Int, Size)>(
  symbol: "memset",
  isLeaf: true,
)
external Pointer<Void> nativeMemset(
    Pointer<Uint8> bytes, int value, int length);

@Native<Pointer<Uint8> Function(Size, Size)>(symbol: "calloc", isLeaf: true)
external Pointer<Uint8> nativeCalloc(int count, int size);

@Native<Void Function(Pointer<Void>)>(symbol: "free", isLeaf: true)
external void nativeFree(Pointer<Void> memory);

final _free =
    Native.addressOf<NativeFunction<Void Function(Pointer<Void>)>>(nativeFree);

/// Apple's switch for data-independent timing. macOS 15.2, iOS 18.2 and later.
final _timing = () {
  final system = DynamicLibrary.process();
  if (!system.providesSymbol("timingsafe_restore_if_supported")) return null;
  return (
    enable: system.lookupFunction<Uint64 Function(), int Function()>(
        "timingsafe_enable_if_supported",
        isLeaf: true),
    restore: system.lookupFunction<Void Function(Uint64), void Function(int)>(
        "timingsafe_restore_if_supported",
        isLeaf: true),
  );
}();

/// Runs [work] with that switch on, where the system has it. Without it an A19
/// multiplied 256 equal bytes 2% faster than random ones. Values that look
/// random, like keys and shares, made no difference.
///
/// The switch belongs to the thread, so [work] must not be asynchronous.
T withSteadyTiming<T>(T Function() work) {
  final timing = _timing;
  if (timing == null) return work();
  final before = timing.enable();
  try {
    return work();
  } finally {
    timing.restore(before);
  }
}

/// Wipes a writable buffer (only the supplied view). Null is accepted.
void zeroize(Uint8List? buffer) {
  if (buffer != null && buffer.isNotEmpty) {
    // Throws for a read-only view, which memset would silently write through.
    buffer[0] = 0;
    nativeMemset(buffer.address, 0, buffer.length);
  }
}

/// Zeroed memory outside the Dart heap, freed when the list is unreachable.
Uint8List allocate(int length) {
  if (length == 0) return Uint8List(0);
  final memory = nativeCalloc(length, 1);
  if (memory == nullptr) throw OutOfMemoryError();
  return memory.asTypedList(length, finalizer: _free);
}
