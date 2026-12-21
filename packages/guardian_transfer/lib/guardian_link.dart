import 'dart:convert';

/// Only invitations and recipient-encrypted deposits can enter Cupcake through a URL.
class GuardianLink {
  static const prefix = 'cupcake-guardian://import/';

  static String? fromPacket(String packet) {
    if (packet.length > 2200) return null;
    final parts = packet.split('.');
    if (parts.length != 4 || parts[0] != 'cake-guardian' || parts[1] != '1') return null;
    final kind = parts[2];
    if (kind != 'offer' && kind != 'deposit-reply') return null;
    try {
      final bytes = base64.decode(parts[3]);
      if (base64.encode(bytes) != parts[3]) return null;
      if (kind == 'offer' ? bytes.length != 36 : bytes.length < 215 || bytes.length > 1390)
        return null;
      return '$prefix$kind/${base64Url.encode(bytes).replaceAll('=', '')}';
    } on FormatException {
      return null;
    }
  }

  static String? packet(String link) {
    if (link.length > 2200 || !link.startsWith(prefix)) return null;
    final parts = link.substring(prefix.length).split('/');
    if (parts.length != 2) return null;
    try {
      final text =
          'cake-guardian.1.${parts.first}.${base64.encode(base64Url.decode(base64Url.normalize(parts.last)))}';
      return fromPacket(text) == link ? text : null;
    } on FormatException {
      return null;
    }
  }
}
