import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:luci_mobile/models/clash_models.dart';
import 'package:luci_mobile/services/clash_api_service.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  RequestOptions? lastRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    lastRequest = options;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object body, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  group('ClashApiService URL handling', () {
    test('extracts host from IPv4, IPv4:port, IPv6, and full URLs', () {
      expect(
        ClashApiService.buildBaseUrl('192.168.5.1', 9090),
        'http://192.168.5.1:9090',
      );
      expect(
        ClashApiService.buildBaseUrl('192.168.5.1:443', 9090),
        'http://192.168.5.1:9090',
      );
      expect(
        ClashApiService.buildBaseUrl('https://192.168.5.1:8443', 9090),
        'http://192.168.5.1:9090',
      );
      expect(
        ClashApiService.buildBaseUrl('[fd00::1]:443', 9090),
        'http://[fd00::1]:9090',
      );
      expect(
        ClashApiService.buildBaseUrl('fd00::1', 9090),
        'http://[fd00::1]:9090',
      );
    });
  });

  group('ClashApiService REST methods', () {
    test('sends Authorization header only when secret is non-empty', () async {
      final adapter = _MockAdapter(
        (_) async => _jsonResponse({'version': 'v1.19.0', 'meta': true}),
      );
      final dio = Dio()..httpClientAdapter = adapter;

      final noSecret = ClashApiService(hostWithPort: '192.168.5.1', dio: dio);
      final version = await noSecret.fetchVersion();
      expect(version.version, 'v1.19.0');
      expect(version.meta, isTrue);
      expect(
        adapter.lastRequest?.headers.containsKey('Authorization'),
        isFalse,
      );

      final withSecret = ClashApiService(
        hostWithPort: '192.168.5.1',
        secret: 'my-secret',
        dio: dio,
      );
      await withSecret.fetchVersion();
      expect(adapter.lastRequest?.headers['Authorization'], 'Bearer my-secret');
    });

    test('maps HTTP 401 to ClashApiException.isUnauthorized', () async {
      final adapter = _MockAdapter(
        (_) async => _jsonResponse({'message': 'Unauthorized'}, status: 401),
      );
      final service = ClashApiService(
        hostWithPort: '192.168.5.1',
        dio: Dio()..httpClientAdapter = adapter,
      );

      await expectLater(
        service.fetchVersion(),
        throwsA(
          isA<ClashApiException>().having(
            (e) => e.isUnauthorized,
            'isUnauthorized',
            isTrue,
          ),
        ),
      );
    });

    test('parses ordered proxy groups and latest node delays', () async {
      final adapter = _MockAdapter(
        (_) async => _jsonResponse({
          'proxies': {
            'GLOBAL': {
              'type': 'Selector',
              'now': 'Proxy',
              'all': ['Proxy', 'Auto', 'DIRECT'],
            },
            'Proxy': {
              'type': 'Selector',
              'now': 'HK-01',
              'all': ['HK-01', 'JP-01', 'DIRECT'],
            },
            'Auto': {
              'type': 'URLTest',
              'now': 'JP-01',
              'all': ['HK-01', 'JP-01'],
            },
            'HK-01': {
              'type': 'Shadowsocks',
              'history': [
                {'delay': 42},
              ],
            },
            'JP-01': {
              'type': 'Vmess',
              'history': [
                {'delay': 0},
              ],
            },
          },
        }),
      );
      final service = ClashApiService(
        hostWithPort: '192.168.5.1',
        dio: Dio()..httpClientAdapter = adapter,
      );

      final groups = await service.fetchProxies();
      expect(groups.map((g) => g.name).toList(), ['Proxy', 'Auto', 'GLOBAL']);
      expect(groups.first.isSelectable, isTrue);
      expect(groups.first.delayOf('HK-01'), 42);
      expect(groups.first.delayOf('JP-01'), isNull);
      expect(groups[1].isSelectable, isFalse);
    });

    test('parses group delay test and connections summary', () async {
      String? requestedGroupPath;
      final adapter = _MockAdapter((options) async {
        if (options.path.contains('/group/')) {
          requestedGroupPath = options.path;
          return _jsonResponse({'HK-01': 35, 'JP-01': 0, 'SG-01': 68});
        }
        return _jsonResponse({
          'uploadTotal': 1024,
          'downloadTotal': 4096,
          'memory': 2048,
          'connections': [
            {'id': '1'},
            {'id': '2'},
          ],
        });
      });
      final service = ClashApiService(
        hostWithPort: '192.168.5.1',
        dio: Dio()..httpClientAdapter = adapter,
      );

      const groupName = '🚀 节点选择';
      final delays = await service.testGroupDelay(groupName);
      expect(delays, {'HK-01': 35, 'SG-01': 68});
      expect(
        requestedGroupPath,
        'http://192.168.5.1:9090/group/${Uri.encodeComponent(groupName)}/delay',
      );

      final conn = await service.fetchConnections();
      expect(conn.count, 2);
      expect(conn.uploadTotal, 1024);
      expect(conn.downloadTotal, 4096);
      expect(conn.memory, 2048);
    });

    test('streams chunked /traffic JSON lines', () async {
      final adapter = _MockAdapter((_) async {
        final stream = Stream<Uint8List>.fromIterable([
          Uint8List.fromList(utf8.encode('{"up":120,"down":340}\n')),
          Uint8List.fromList(
            utf8.encode('invalid-line\n{"up":500,"down":900}\n'),
          ),
        ]);
        return ResponseBody(stream, 200);
      });
      final service = ClashApiService(
        hostWithPort: '192.168.5.1',
        dio: Dio()..httpClientAdapter = adapter,
      );

      final samples = await service.trafficStream().toList();
      expect(samples.length, 2);
      expect(samples[0], isA<ClashTraffic>());
      expect(samples[0].up, 120);
      expect(samples[0].down, 340);
      expect(samples[1].up, 500);
      expect(samples[1].down, 900);
    });
  });
}
