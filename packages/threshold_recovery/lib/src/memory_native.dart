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
