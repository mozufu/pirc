import 'dart:io';

/// Whether [address] is one a remote image may be fetched from: a public,
/// globally routed unicast address.
///
/// Refused: unspecified, loopback, private (RFC 1918), link-local, shared
/// address space (CGNAT, 100.64.0.0/10), unique-local (fc00::/7), multicast,
/// broadcast and the reserved and documentation ranges. An IPv6 address that
/// carries an IPv4 one (IPv4-mapped `::ffff:a.b.c.d`, NAT64 `64:ff9b::/96`,
/// 6to4 `2002::/16`) is judged by the IPv4 address inside it.
bool isPublicAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  return switch (address.type) {
    InternetAddressType.IPv4 => _isPublicV4(bytes, 0),
    InternetAddressType.IPv6 => _isPublicV6(bytes),
    _ => false,
  };
}

bool _isPublicV4(List<int> b, int at) {
  if (b.length < at + 4) return false;
  final a = b[at], c = b[at + 1], d = b[at + 2];
  if (a == 0) return false; // "this network", unspecified
  if (a == 10) return false; // private
  if (a == 127) return false; // loopback
  if (a == 100 && (c & 0xC0) == 64) return false; // CGNAT 100.64.0.0/10
  if (a == 169 && c == 254) return false; // link-local
  if (a == 172 && (c & 0xF0) == 16) return false; // private
  if (a == 192 && c == 0 && d == 0) return false; // IETF protocol assignments
  if (a == 192 && c == 0 && d == 2) return false; // documentation
  if (a == 192 && c == 88 && d == 99) return false; // 6to4 relay anycast
  if (a == 192 && c == 168) return false; // private
  if (a == 198 && (c & 0xFE) == 18) return false; // benchmarking
  if (a == 198 && c == 51 && d == 100) return false; // documentation
  if (a == 203 && c == 0 && d == 113) return false; // documentation
  if (a >= 224) return false; // multicast, reserved, broadcast
  return true;
}

bool _isPublicV6(List<int> b) {
  if (b.length != 16) return false;
  bool zeros(int from, int to) {
    for (var i = from; i < to; i++) {
      if (b[i] != 0) return false;
    }
    return true;
  }

  // ::ffff:a.b.c.d (IPv4-mapped).
  if (zeros(0, 10) && b[10] == 0xff && b[11] == 0xff) {
    return _isPublicV4(b, 12);
  }
  // 64:ff9b::/96 (NAT64): the address it translates to.
  if (b[0] == 0x00 &&
      b[1] == 0x64 &&
      b[2] == 0xff &&
      b[3] == 0x9b &&
      zeros(4, 12)) {
    return _isPublicV4(b, 12);
  }
  // Only global unicast, 2000::/3: not ::, ::1, ::a.b.c.d, fe80::/10
  // (link-local), fc00::/7 (unique-local), ff00::/8 (multicast), fec0::/10.
  if ((b[0] & 0xE0) != 0x20) return false;
  // 2002::/16 (6to4): the IPv4 address in it.
  if (b[0] == 0x20 && b[1] == 0x02) return _isPublicV4(b, 2);
  // 2001:db8::/32 (documentation) and 2001::/32 (Teredo).
  if (b[0] == 0x20 && b[1] == 0x01) {
    if (b[2] == 0x0d && b[3] == 0xb8) return false;
    if (b[2] == 0x00 && b[3] == 0x00) return false;
  }
  // 3fff::/20 (documentation).
  if (b[0] == 0x3f && b[1] == 0xff && (b[2] & 0xF0) == 0) return false;
  return true;
}
