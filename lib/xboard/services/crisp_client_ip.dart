import 'dart:io';

import 'exit_ip_probe.dart';

/// Use the current public exit address, independently of geolocation coverage.
String? crispClientIp(XbExitIpResult? result) {
  if (result == null || result.ip.contains('%')) return null;
  final ip = InternetAddress.tryParse(result.ip);
  if (ip == null) return null;
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv6) {
    // Global unicast (2000::/3) only; exclude special-purpose, documentation
    // and deprecated 6to4 prefixes rather than reporting a synthetic exit.
    if ((b[0] & 0xe0) != 0x20 ||
        (b[0] == 0x20 && b[1] == 0x01 &&
            (b[2] < 2 || (b[2] == 0x0d && b[3] == 0xb8))) ||
        (b[0] == 0x20 && b[1] == 0x02) ||
        (b[0] == 0x3f && b[1] == 0xff && (b[2] & 0xf0) == 0)) {
      return null;
    }
    return ip.address;
  }
  if (ip.type != InternetAddressType.IPv4 || ip.address != result.ip) return null;
  final a = b[0], n = b[1], c = b[2];
  if (a == 0 || a == 10 || a == 127 || a >= 224 ||
      (a == 100 && n >= 64 && n <= 127) || (a == 169 && n == 254) ||
      (a == 172 && n >= 16 && n <= 31) ||
      (a == 192 && (n == 168 || (n == 0 && (c == 0 || c == 2)) || (n == 88 && c == 99))) ||
      (a == 198 && (n == 18 || n == 19 || (n == 51 && c == 100))) ||
      (a == 203 && n == 0 && c == 113)) {
    return null;
  }
  return ip.address;
}
