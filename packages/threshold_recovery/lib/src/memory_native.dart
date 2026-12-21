import "dart:ffi";
import "dart:typed_data";

// An opaque, side-effecting call into the system C runtime is a DSE
// boundary for Dart AOT. Leaf .address pins this view for this call only.
// GC copies made before this point remain outside our control.
@Native<Pointer<Void> Function(Pointer<Uint8>, Int, Size)>(
  symbol: "memset",
  isLeaf: true,
)
external Pointer<Void> _memset(Pointer<Uint8> bytes, int value, int length);

/// Wipes a writable buffer (only the supplied view). Null is accepted.
void zeroize(Uint8List? buffer) {
  if (buffer != null && buffer.isNotEmpty) {
    _memset(buffer.address, 0, buffer.length);
  }
}
