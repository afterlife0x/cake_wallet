part of "engine.dart";

/// One share. Both formats use the same layout:
///
///     version  index  threshold  total   1 byte each
///     backup ID                          16 bytes, format 2 only
///     label length, label                2 bytes, then UTF-8
///     points                             32 bytes, or 97 in format 2
///     SHA-256                            32 bytes
///
/// The checksum covers everything before it. In format 1 it skips the length.
final class RecoveryShare {
  final int formatVersion;
  final int shareIndex;
  final int threshold;
  final int totalShares;
  final String userLabel;

  /// Random, and common to all the shares of one backup. Empty in format 1.
  final Uint8List _backupId;
  final Uint8List _bytes;
  final Uint8List _checksum;
  RecoveryShare._(
    this.formatVersion,
    this.shareIndex,
    this.threshold,
    this.totalShares,
    Uint8List backupId,
    this.userLabel,
    _Allocate allocate,
  )   : _backupId = Uint8List.fromList(backupId),
        _bytes = allocate(_pointBytes(formatVersion)),
        _checksum = allocate(32);

  /// Tells apart the backups of one wallet, in hexadecimal. Null in format 1.
  String? get backupId => _backupId.isEmpty
      ? null
      : [for (final b in _backupId) b.toRadixString(16).padLeft(2, "0")].join();

  /// Defensive copies. The caller owns and wipes them.
  Uint8List get shareBytes => Uint8List.fromList(_bytes);
  Uint8List get checksum => Uint8List.fromList(_checksum);

  void dispose() {
    memory.zeroize(_bytes);
    memory.zeroize(_checksum);
  }

  /// The start of the file, up to and including the label.
  Uint8List _header(int index) {
    final label = utf8.encode(userLabel);
    final start = 6 + _backupId.length;
    final out = Uint8List(start + label.length);
    out[0] = formatVersion;
    out[1] = index;
    out[2] = threshold;
    out[3] = totalShares;
    out.setAll(4, _backupId);
    ByteData.sublistView(out).setUint16(start - 2, label.length);
    out.setAll(start, label);
    return out;
  }

  /// Everything the shares of one backup have in common.
  Uint8List get _context => _header(0);

  void _hashInto(Uint8List output) {
    final header = _header(shareIndex);
    sha256(
        formatVersion == 1
            ? [
                Uint8List.sublistView(header, 0, 4),
                Uint8List.sublistView(header, 6),
                _bytes,
              ]
            : [header, _bytes],
        output);
  }

  /// What is shared byte by byte. Format 2 mixes the secret with random bytes and
  /// with the header, so that parts of the shares reveal nothing and shares that
  /// do not belong together are noticed.
  void _seal(Uint8List secret, HedgedRandom random, Uint8List payload) {
    if (formatVersion == 1) {
      payload.setAll(0, secret);
      return;
    }
    final seed = memory.secretBuffer(32);
    try {
      for (var i = 0; i < seed.length; i++) {
        seed[i] = random.nextByte();
      }
      oaepEncode(secret, _context, seed, payload);
    } finally {
      memory.zeroize(seed);
    }
  }

  /// Reverses [_seal]. False when the payload does not belong to this backup,
  /// which format 1 cannot tell.
  bool _open(Uint8List payload, Uint8List secret) {
    if (formatVersion != 1) return oaepDecode(payload, _context, secret);
    secret.setAll(0, payload);
    return true;
  }

  /// False for a disposed share too: no digest is all zeros.
  bool get _intact {
    final digest = Uint8List(32);
    _hashInto(digest);
    return _equal(digest, _checksum);
  }

  /// Shares that may be combined. In format 1 other backups can look the same.
  bool _sameSet(RecoveryShare other) => _equal(_context, other._context);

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
    final header = _header(shareIndex);
    return allocate(header.length + _bytes.length + 32)
      ..setAll(0, header)
      ..setAll(header.length, _bytes)
      ..setAll(header.length + _bytes.length, _checksum);
  }

  factory RecoveryShare.fromBytes(Uint8List bytes) =>
      RecoveryShare._parse(bytes, Uint8List.new);

  factory RecoveryShare._parse(Uint8List bytes, _Allocate allocate) {
    final version = bytes.isEmpty ? 0 : bytes[0];
    if (version != 1 && version != 2) {
      throw const FormatException("Unsupported share version");
    }
    final start = version == 1 ? 6 : 22;
    final points = _pointBytes(version);
    if (bytes.length < start + points + 32) {
      throw const FormatException("Invalid share header");
    }
    final end = start + ByteData.sublistView(bytes).getUint16(start - 2);
    if (bytes.length != end + points + 32 ||
        !_validParameters(bytes[2], bytes[3]) ||
        bytes[1] < 1 ||
        bytes[1] > bytes[3]) {
      throw const FormatException("Invalid share fields");
    }
    String label;
    try {
      label = _decodeLabel(Uint8List.sublistView(bytes, start, end));
    } on FormatException {
      throw const FormatException("Invalid UTF-8 label");
    }
    final share = RecoveryShare._(version, bytes[1], bytes[2], bytes[3],
        Uint8List.sublistView(bytes, 4, start - 2), label, allocate);
    var transferred = false;
    try {
      share._bytes.setRange(0, points, bytes, end);
      share._checksum.setRange(0, 32, bytes, end + points);
      if (!share._intact) throw const CorruptShareException();
      transferred = true;
      return share;
    } finally {
      if (!transferred) share.dispose();
    }
  }
}

int _pointBytes(int version) => version == 1 ? 32 : oaepBytes;

String _decodeLabel(Uint8List bytes) {
  // Utf8Decoder discards a leading BOM. Preserve it as label data.
  final bom = bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf;
  return (bom ? "\uFEFF" : "") + utf8.decode(bytes);
}
