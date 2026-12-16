import 'dart:io';

import 'app_log.dart';

/// Called for every redirect. Only a checked address may reach the socket.
Future<HttpClientRequest?> openCoverRequest(HttpClient client, Uri uri) async {
  AppLog.instance.trace('lib/services/cover_http.dart::openCoverRequest');
  if (!const {'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.hasPort && uri.port != 80 && uri.port != 443) ||
      uri.toString().length > 16384) {
    throw const FormatException('Invalid cover URL');
  }
  final addresses = await InternetAddress.lookup(uri.host)
      .timeout(const Duration(seconds: 10));
  for (final address in addresses) {
    if (_nonPublic(address)) continue;
    // Keep the lookup's original host for TLS, without resolving it again.
    client.connectionFactory = (target, proxyHost, proxyPort) {
      AppLog.instance.trace(
        'lib/services/cover_http.dart::openCoverRequest.closure#1',
      );
      return target.scheme == 'https'
          ? SecureSocket.startConnect(address, target.port)
          : Socket.startConnect(address, target.port);
    };
    return client.getUrl(uri);
  }
  return null;
}

bool _nonPublic(InternetAddress address) {
  AppLog.instance.trace('lib/services/cover_http.dart::_nonPublic');
  final bytes = address.rawAddress;
  if (address.type != InternetAddressType.IPv4) {
    // Only global IPv6 unicast, never mapped IPv4.
    return (bytes[0] & 0xe0) != 0x20;
  }
  return bytes[0] == 0 ||
      bytes[0] == 10 ||
      bytes[0] == 127 ||
      bytes[0] >= 224 ||
      (bytes[0] == 169 && bytes[1] == 254) ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 &&
          (bytes[1] == 168 ||
              (bytes[1] == 0 && (bytes[2] == 0 || bytes[2] == 2)))) ||
      (bytes[0] == 198 &&
          (bytes[1] == 18 ||
              bytes[1] == 19 ||
              (bytes[1] == 51 && bytes[2] == 100))) ||
      (bytes[0] == 203 && bytes[1] == 0 && bytes[2] == 113) ||
      (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127);
}
