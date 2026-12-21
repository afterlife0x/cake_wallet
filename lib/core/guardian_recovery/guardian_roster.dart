import 'dart:convert';
import 'dart:typed_data';

import 'package:cake_recovery_engine/cake_recovery_engine.dart';

/// Shares are binary. Only names and delivery status use JSON.
class GuardianRoster {
  GuardianRoster(this.metadata, this.shares);

  final Map<String, dynamic> metadata;
  final List<Uint8List> shares;
  static const maxShareSize = 1245;
  static const maxMetadataSize = 256 * 1024;
  static const _magic = 0x47524431; // GRD1

  Uint8List encode() {
    final metadataBytes = utf8.encode(jsonEncode(metadata));
    if (metadataBytes.length > maxMetadataSize ||
        shares.length > 255 ||
        shares.any((s) => s.length < 70 || s.length > maxShareSize)) {
      throw const FormatException('Invalid guardian archive.');
    }
    final result =
        Uint8List(9 + metadataBytes.length + shares.fold(0, (length, s) => length + 2 + s.length));
    final header = ByteData.sublistView(result)
      ..setUint32(0, _magic)
      ..setUint32(4, metadataBytes.length)
      ..setUint8(8, shares.length);
    result.setAll(9, metadataBytes);
    var offset = 9 + metadataBytes.length;
    for (final share in shares) {
      header.setUint16(offset, share.length);
      result.setAll(offset + 2, share);
      offset += 2 + share.length;
    }
    return result;
  }

  static GuardianRoster decode(Uint8List data) {
    if (data.isEmpty) throw const FormatException();
    final shares = <Uint8List>[];
    try {
      if (data.first == 0x7b) {
        // Migration for authenticated archives written before binary shares.
        final metadata = jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
        final legacy = metadata.remove('shares') as List?;
        if (legacy != null) {
          if (legacy.length > 255) throw const FormatException();
          for (final entry in legacy.cast<String>()) {
            if (entry.length > 1660) throw const FormatException();
            shares.add(base64Decode(entry));
          }
        }
        return GuardianRoster(metadata, shares);
      }
      if (data.length < 9) throw const FormatException();
      final header = ByteData.sublistView(data);
      final size = header.getUint32(4);
      if (header.getUint32(0) != _magic || size > maxMetadataSize || size + 9 > data.length) {
        throw const FormatException();
      }
      final metadata =
          jsonDecode(utf8.decode(Uint8List.sublistView(data, 9, 9 + size))) as Map<String, dynamic>;
      var offset = 9 + size;
      for (var i = 0; i < header.getUint8(8); i++) {
        if (offset + 2 > data.length) throw const FormatException();
        final shareSize = header.getUint16(offset);
        offset += 2;
        if (shareSize < 70 || shareSize > maxShareSize || offset + shareSize > data.length) {
          throw const FormatException();
        }
        shares.add(Uint8List.fromList(Uint8List.sublistView(data, offset, offset + shareSize)));
        offset += shareSize;
      }
      if (offset != data.length) throw const FormatException();
      return GuardianRoster(metadata, shares);
    } catch (_) {
      for (final share in shares) {
        zeroize(share);
      }
      rethrow;
    }
  }

  void dispose() {
    for (final share in shares) {
      zeroize(share);
    }
    shares.clear();
  }
}
