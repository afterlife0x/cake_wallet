// The VM uses an opaque FFI call. Browsers expose only managed byte arrays.
export "memory_browser.dart" if (dart.library.ffi) "memory_native.dart";
