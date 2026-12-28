part of "engine.dart";

final class RecoveryShare {
  final int formatVersion = 1;
  final int shareIndex;
  final int threshold;
  final int totalShares;
  final String userLabel;
  final Uint8List _bytes;
  final Uint8List _checksum;
  RecoveryShare._(
    this.shareIndex,
    this.threshold,
    this.totalShares,
    this.userLabel,
    _Allocate allocate,
  )   : _bytes = allocate(32),
        _checksum = allocate(32);

  /// Defensive copies. The caller owns and wipes them.
  Uint8List get shareBytes => Uint8List.fromList(_bytes);
  Uint8List get checksum => Uint8List.fromList(_checksum);

  void dispose() {
    memory.zeroize(_bytes);
    memory.zeroize(_checksum);
  }

  void _header(Uint8List out) {
    out[0] = formatVersion;
    out[1] = shareIndex;
    out[2] = threshold;
    out[3] = totalShares;
  }

  void _hashInto(Uint8List output) {
    final header = Uint8List(4);
    _header(header);
    sha256([header, utf8.encode(userLabel), _bytes], output);
  }

  /// False for a disposed share too: no digest is all zeros.
  bool get _intact {
    final digest = Uint8List(32);
    _hashInto(digest);
    return _equal(digest, _checksum);
  }

  /// Shares that may be combined. Other backups can carry the same values.
  bool _sameSet(RecoveryShare other) =>
      formatVersion == other.formatVersion &&
      threshold == other.threshold &&
      totalShares == other.totalShares &&
      userLabel == other.userLabel;

  bool _sameAs(RecoveryShare other) =>
      _sameSet(other) &&
      shareIndex == other.shareIndex &&
      _equal(_bytes, other._bytes);

  bool _survivesSerialization() {
    final file = _write(memory.secretBuffer);
    try {
      final copy = RecoveryShare._parse(file, memory.secretBuffer);
      final same = copy._sameAs(this);
      copy.dispose();
      return same;
    } finally {
      memory.zeroize(file);
    }
  }

  Uint8List toBytes() => _write(Uint8List.new);

  Uint8List _write(_Allocate allocate) {
    if (!_intact) throw const CorruptShareException();
    final label = utf8.encode(userLabel);
    final out = allocate(70 + label.length);
    _header(out);
    ByteData.sublistView(out).setUint16(4, label.length, Endian.big);
    out.setAll(6, label);
    out.setAll(6 + label.length, _bytes);
    out.setAll(38 + label.length, _checksum);
    return out;
  }

  factory RecoveryShare.fromBytes(Uint8List bytes) =>
      RecoveryShare._parse(bytes, Uint8List.new);

  factory RecoveryShare._parse(Uint8List bytes, _Allocate allocate) {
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
    final share =
        RecoveryShare._(bytes[1], bytes[2], bytes[3], label, allocate);
    var transferred = false;
    try {
      share._bytes.setRange(0, 32, bytes, 6 + size);
      share._checksum.setRange(0, 32, bytes, 38 + size);
      if (!share._intact) throw const CorruptShareException();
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
