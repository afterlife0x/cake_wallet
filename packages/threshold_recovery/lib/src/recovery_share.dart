part of "../engine.dart";

final class RecoveryShare {
  final int formatVersion = 1;
  final int shareIndex;
  final int threshold;
  final int totalShares;
  final String userLabel;
  final _bytes = Uint8List(32);
  final _checksum = Uint8List(32);
  bool _disposed = false;
  RecoveryShare._(
    this.shareIndex,
    this.threshold,
    this.totalShares,
    this.userLabel,
  );

  /// Defensive copies. The caller owns and wipes them.
  Uint8List get shareBytes => Uint8List.fromList(_bytes);
  Uint8List get checksum => Uint8List.fromList(_checksum);

  void dispose() {
    memory.zeroize(_bytes);
    memory.zeroize(_checksum);
    _disposed = true;
  }

  void _header(Uint8List out) {
    out[0] = formatVersion;
    out[1] = shareIndex;
    out[2] = threshold;
    out[3] = totalShares;
  }

  void _hashInto(Uint8List output) {
    final label = utf8.encode(userLabel);
    final input = Uint8List(4 + label.length + 32);
    try {
      _header(input);
      input.setAll(4, label);
      input.setAll(4 + label.length, _bytes);
      output.setAll(0, sha256.convert(input).bytes);
    } finally {
      memory.zeroize(input);
    }
  }

  void _validate() {
    if (_disposed) throw CorruptShareException();
    final digest = Uint8List(32);
    try {
      _hashInto(digest);
      if (!_equal(digest, _checksum)) throw CorruptShareException();
    } finally {
      memory.zeroize(digest);
    }
  }

  Uint8List toBytes() {
    _validate();
    final label = utf8.encode(userLabel);
    final out = Uint8List(70 + label.length);
    var transferred = false;
    try {
      _header(out);
      ByteData.sublistView(out).setUint16(4, label.length, Endian.big);
      out.setAll(6, label);
      out.setAll(6 + label.length, _bytes);
      out.setAll(38 + label.length, _checksum);
      transferred = true;
      return out;
    } finally {
      if (!transferred) memory.zeroize(out);
    }
  }

  factory RecoveryShare.fromBytes(Uint8List bytes) {
    if (bytes.length < 70 || bytes[0] != 1) {
      throw const FormatException("Invalid share header");
    }
    final size = ByteData.sublistView(bytes).getUint16(4, Endian.big);
    if (bytes.length != 70 + size ||
        !_validParameters(bytes[2], bytes[3]) ||
        bytes[1] < 1 ||
        bytes[1] > bytes[3]) {
      throw const FormatException("Invalid share fields");
    }
    final labelBytes = Uint8List.sublistView(bytes, 6, 6 + size);
    // Utf8Decoder discards a leading BOM. Preserve it as label data.
    String label;
    try {
      label = _decodeLabel(labelBytes);
    } on FormatException {
      throw const FormatException("Invalid UTF-8 label");
    }
    final share = RecoveryShare._(bytes[1], bytes[2], bytes[3], label);
    var transferred = false;
    try {
      share._bytes.setRange(0, 32, bytes, 6 + size);
      share._checksum.setRange(0, 32, bytes, 38 + size);
      share._validate();
      transferred = true;
      return share;
    } finally {
      if (!transferred) share.dispose();
    }
  }
}

String _decodeLabel(Uint8List bytes) {
  final bom = bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf;
  return (bom ? "\uFEFF" : "") + utf8.decode(bytes);
}
