import 'package:flutter_test/flutter_test.dart';
import 'package:luci_mobile/utils/router_web_helper.dart';

void main() {
  group('RouterWebHelper.buildLuciAdminUri', () {
    test('builds HTTP URI for bare IPv4', () {
      final uri = RouterWebHelper.buildLuciAdminUri(
        '192.168.1.1',
        useHttps: false,
      );
      expect(uri.toString(), 'http://192.168.1.1/cgi-bin/luci/');
    });

    test('builds HTTPS URI for bare IPv4', () {
      final uri = RouterWebHelper.buildLuciAdminUri(
        '192.168.1.1',
        useHttps: true,
      );
      expect(uri.toString(), 'https://192.168.1.1/cgi-bin/luci/');
    });

    test('preserves custom port for IPv4', () {
      final httpUri = RouterWebHelper.buildLuciAdminUri(
        '192.168.1.1:8080',
        useHttps: false,
      );
      expect(httpUri.toString(), 'http://192.168.1.1:8080/cgi-bin/luci/');

      final httpsUri = RouterWebHelper.buildLuciAdminUri(
        '192.168.1.1:8443',
        useHttps: true,
      );
      expect(httpsUri.toString(), 'https://192.168.1.1:8443/cgi-bin/luci/');
    });

    test('handles full URL input with scheme and trailing slash', () {
      final uri = RouterWebHelper.buildLuciAdminUri(
        'https://router.lan:8443/',
        useHttps: true,
      );
      expect(uri.toString(), 'https://router.lan:8443/cgi-bin/luci/');
    });

    test('brackets bare and bracketed IPv6 addresses', () {
      final bare = RouterWebHelper.buildLuciAdminUri(
        'fd00::1',
        useHttps: false,
      );
      expect(bare.toString(), 'http://[fd00::1]/cgi-bin/luci/');

      final bracketed = RouterWebHelper.buildLuciAdminUri(
        '[fd00::1]',
        useHttps: true,
      );
      expect(bracketed.toString(), 'https://[fd00::1]/cgi-bin/luci/');

      final withPort = RouterWebHelper.buildLuciAdminUri(
        '[fd00::1]:8443',
        useHttps: true,
      );
      expect(withPort.toString(), 'https://[fd00::1]:8443/cgi-bin/luci/');
    });
  });

  group('RouterWebHelper.buildZashboardUri', () {
    test('builds Zashboard URI with default and custom clash port', () {
      final defaultUri = RouterWebHelper.buildZashboardUri('192.168.1.1');
      expect(defaultUri.toString(), 'http://192.168.1.1:9090/ui/');

      final customUri = RouterWebHelper.buildZashboardUri(
        '192.168.1.1:8443',
        clashPort: 9099,
      );
      expect(customUri.toString(), 'http://192.168.1.1:9099/ui/');
    });

    test('builds Zashboard URI for IPv6 addresses', () {
      final bare = RouterWebHelper.buildZashboardUri(
        'fd00::1',
        clashPort: 9090,
      );
      expect(bare.toString(), 'http://[fd00::1]:9090/ui/');

      final bracketed = RouterWebHelper.buildZashboardUri(
        '[fd00::1]:443',
        clashPort: 9091,
      );
      expect(bracketed.toString(), 'http://[fd00::1]:9091/ui/');
    });
  });

  group('RouterWebHelper.buildLuciAuthCookies', () {
    test('creates sysauth_http and sysauth cookies for HTTP', () {
      final cookies = RouterWebHelper.buildLuciAuthCookies(
        '192.168.1.1:8080',
        'abc123token',
        useHttps: false,
      );
      expect(cookies, hasLength(2));
      expect(cookies[0].name, 'sysauth_http');
      expect(cookies[0].value, 'abc123token');
      expect(cookies[0].domain, '192.168.1.1');
      expect(cookies[0].path, '/');
      expect(cookies[1].name, 'sysauth');
      expect(cookies[1].value, 'abc123token');
      expect(cookies[1].domain, '192.168.1.1');
      expect(cookies[1].path, '/');
    });

    test('creates sysauth_https and sysauth cookies for HTTPS', () {
      final cookies = RouterWebHelper.buildLuciAuthCookies(
        '[fd00::1]:8443',
        '  securetoken  ',
        useHttps: true,
      );
      expect(cookies, hasLength(2));
      expect(cookies[0].name, 'sysauth_https');
      expect(cookies[0].value, 'securetoken');
      expect(cookies[0].domain, 'fd00::1');
      expect(cookies[1].name, 'sysauth');
      expect(cookies[1].value, 'securetoken');
      expect(cookies[1].domain, 'fd00::1');
    });

    test('returns empty list when token or host is empty', () {
      expect(
        RouterWebHelper.buildLuciAuthCookies(
          '192.168.1.1',
          '',
          useHttps: false,
        ),
        isEmpty,
      );
      expect(
        RouterWebHelper.buildLuciAuthCookies(
          '192.168.1.1',
          '   ',
          useHttps: true,
        ),
        isEmpty,
      );
      expect(
        RouterWebHelper.buildLuciAuthCookies('', 'abc123', useHttps: false),
        isEmpty,
      );
    });
  });
}
