import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:luci_mobile/services/api_service.dart';
import 'package:luci_mobile/services/clash_uci_service.dart';
import 'package:luci_mobile/services/mock_api_service.dart';
import 'package:luci_mobile/state/router_session.dart';

class _ClashMockApi extends MockApiService {
  Map<String, dynamic>? uciValues;
  Object? uciError;
  bool rcInitResult = true;
  final List<String> calls = [];

  @override
  Future<dynamic> uciGetAll(
    String ipAddress,
    String sysauth,
    bool useHttps, {
    required String config,
    BuildContext? context,
  }) async {
    if (uciError != null) throw uciError!;
    return [
      0,
      {'values': uciValues ?? <String, dynamic>{}},
    ];
  }

  @override
  Future<dynamic> uciSet(
    String ipAddress,
    String sysauth,
    bool useHttps, {
    required String config,
    required String section,
    required Map<String, Object> values,
    BuildContext? context,
  }) async {
    calls.add('set:$config.$section:$values');
    return [0, null];
  }

  @override
  Future<dynamic> uciCommit(
    String ipAddress,
    String sysauth,
    bool useHttps, {
    required String config,
    BuildContext? context,
  }) async {
    calls.add('commit:$config');
    return [0, null];
  }

  @override
  Future<bool> rcInit(
    String ipAddress,
    String sysauth,
    bool useHttps, {
    required String name,
    required String action,
    BuildContext? context,
  }) async {
    calls.add('rc:$name:$action');
    return rcInitResult;
  }
}

void main() {
  const session = RouterSession(
    routerId: 'r1',
    ipAddress: '192.168.5.1',
    sysauth: 'sid',
    useHttps: false,
    token: 1,
  );

  test(
    'parses clashoo lan_acl sections including default fallback rule',
    () async {
      final api = _ClashMockApi()
        ..uciValues = {
          'config': {'.type': 'clashoo', 'enabled': '1'},
          'acl_nas': {
            '.type': 'lan_acl',
            'enabled': '1',
            'name': 'Unraid-NAS',
            'ip': ['192.168.5.220', '192.168.5.236'],
            'proxy': '1',
            'dns': '0',
          },
          'acl_default': {
            '.type': 'lan_acl',
            'enabled': '1',
            'name': 'Default-Direct',
            'proxy': '0',
            'dns': '0',
          },
        };

      final rules = await ClashUciService(api).fetchLanAclRules(session);
      expect(rules.length, 2);

      expect(rules[0].section, 'acl_nas');
      expect(rules[0].name, 'Unraid-NAS');
      expect(rules[0].enabled, isTrue);
      expect(rules[0].proxy, isTrue);
      expect(rules[0].dns, isFalse);
      expect(rules[0].ips, ['192.168.5.220', '192.168.5.236']);
      expect(rules[0].isDefault, isFalse);

      expect(rules[1].section, 'acl_default');
      expect(rules[1].name, 'Default-Direct');
      expect(rules[1].proxy, isFalse);
      expect(rules[1].ips, isEmpty);
      expect(rules[1].isDefault, isTrue);
    },
  );

  test('returns empty list gracefully when clashoo config is absent', () async {
    final api = _ClashMockApi()
      ..uciError = const RpcException(object: 'uci', method: 'get', status: 4);

    final rules = await ClashUciService(api).fetchLanAclRules(session);
    expect(rules, isEmpty);
  });

  test('updateLanAclRule sets values, commits, and reloads clashoo', () async {
    final api = _ClashMockApi();
    final reloaded = await ClashUciService(api).updateLanAclRule(
      session,
      section: 'acl_nas',
      proxy: false,
      enabled: true,
    );

    expect(reloaded, isTrue);
    expect(api.calls, [
      'set:clashoo.acl_nas:{proxy: 0, enabled: 1}',
      'commit:clashoo',
      'rc:clashoo:reload',
    ]);
  });

  test('updateLanAclRule returns false when reload fails', () async {
    final api = _ClashMockApi()..rcInitResult = false;
    final reloaded = await ClashUciService(
      api,
    ).updateLanAclRule(session, section: 'acl_nas', proxy: true);

    expect(reloaded, isFalse);
  });
}
