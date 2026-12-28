import 'package:webview_flutter/webview_flutter.dart';

/// Parsed host and optional explicit port from a router address string.
typedef ParsedHostPort = ({String host, int? port});

/// Pure URI and authentication cookie helpers for the embedded router WebView.
abstract final class RouterWebHelper {
  /// Default Mihomo / Clashoo external controller port.
  static const int defaultClashPort = 9090;

  /// Extracts a clean hostname/IP (without brackets for IPv6) and optional
  /// explicit port from [raw].
  ///
  /// Accepts bare IPv4 (`192.168.1.1`), host with port (`192.168.1.1:8080`),
  /// bare IPv6 (`fd00::1`), bracketed IPv6 (`[fd00::1]`, `[fd00::1]:8443`),
  /// or full HTTP/HTTPS URLs (`https://192.168.1.1:8443/`).
  static ParsedHostPort parseHostPort(String raw) {
    var input = raw.trim();
    while (input.endsWith('/')) {
      input = input.substring(0, input.length - 1);
    }
    if (input.isEmpty) {
      return (host: '', port: null);
    }

    if (input.startsWith('http://') || input.startsWith('https://')) {
      final parsed = Uri.tryParse(input);
      if (parsed != null && parsed.host.isNotEmpty) {
        return (host: parsed.host, port: parsed.hasPort ? parsed.port : null);
      }
    }

    if (input.startsWith('[')) {
      final end = input.indexOf(']');
      if (end != -1) {
        final host = input.substring(1, end);
        int? port;
        if (end + 1 < input.length && input[end + 1] == ':') {
          final parsedPort = int.tryParse(input.substring(end + 2));
          if (parsedPort != null && parsedPort >= 1 && parsedPort <= 65535) {
            port = parsedPort;
          }
        }
        return (host: host, port: port);
      }
    }

    if (':'.allMatches(input).length > 1) {
      // Bare IPv6 literal without brackets or port.
      return (host: input, port: null);
    }

    final colon = input.lastIndexOf(':');
    if (colon != -1) {
      final maybePort = int.tryParse(input.substring(colon + 1));
      if (maybePort != null && maybePort >= 1 && maybePort <= 65535) {
        return (host: input.substring(0, colon), port: maybePort);
      }
    }

    return (host: input, port: null);
  }

  /// Builds `http(s)://<host>[:<port>]/cgi-bin/luci/` for the router's LuCI
  /// admin interface, preserving any custom port in [ipAddress].
  static Uri buildLuciAdminUri(String ipAddress, {required bool useHttps}) {
    final parsed = parseHostPort(ipAddress);
    return Uri(
      scheme: useHttps ? 'https' : 'http',
      host: parsed.host,
      port: parsed.port,
      path: '/cgi-bin/luci/',
    );
  }

  /// Builds `http://<host>:<clashPort>/ui/` for the router's Zashboard UI.
  static Uri buildZashboardUri(
    String ipAddress, {
    int clashPort = defaultClashPort,
  }) {
    final parsed = parseHostPort(ipAddress);
    return Uri(
      scheme: 'http',
      host: parsed.host,
      port: clashPort,
      path: '/ui/',
    );
  }

  /// Builds the LuCI session cookies (`sysauth_http` / `sysauth_https` plus
  /// legacy `sysauth`) for injection into [WebViewCookieManager] so the user
  /// enters LuCI without logging in a second time.
  ///
  /// Returns an empty list when [sysauth] or the parsed host is empty.
  static List<WebViewCookie> buildLuciAuthCookies(
    String ipAddress,
    String sysauth, {
    required bool useHttps,
  }) {
    final token = sysauth.trim();
    final domain = parseHostPort(ipAddress).host;
    if (token.isEmpty || domain.isEmpty) {
      return const <WebViewCookie>[];
    }
    final primaryName = useHttps ? 'sysauth_https' : 'sysauth_http';
    return <WebViewCookie>[
      WebViewCookie(name: primaryName, value: token, domain: domain, path: '/'),
      WebViewCookie(name: 'sysauth', value: token, domain: domain, path: '/'),
    ];
  }
}
