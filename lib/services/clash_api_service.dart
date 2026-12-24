import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:luci_mobile/models/clash_models.dart';
import 'package:luci_mobile/utils/logger.dart';

/// Failure talking to the Mihomo external controller REST API.
class ClashApiException implements Exception {
  const ClashApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() =>
      statusCode == null ? message : 'HTTP $statusCode: $message';
}

/// Client for Mihomo's external controller REST API (default `:9090`).
///
/// Uses an independent [Dio] instance so long-lived `/traffic` streams never
/// contend with LuCI's `_GatedAdapter` request slot.
class ClashApiService {
  ClashApiService({
    required String hostWithPort,
    int port = 9090,
    String? secret,
    Dio? dio,
  }) : baseUrl = buildBaseUrl(hostWithPort, port),
       _secret = secret?.trim(),
       _ownsDio = dio == null,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 5),
               receiveTimeout: const Duration(seconds: 8),
               sendTimeout: const Duration(seconds: 8),
             ),
           );

  final String baseUrl;
  final String? _secret;
  final bool _ownsDio;
  final Dio _dio;

  static const String defaultDelayTestUrl =
      'https://www.gstatic.com/generate_204';
  static const int defaultDelayTimeoutMs = 5000;

  static const Set<String> _groupTypes = {
    'Selector',
    'URLTest',
    'Fallback',
    'LoadBalance',
  };

  /// Extracts a clean hostname/IP from a LuCI router address that may carry a
  /// scheme or port (e.g. `192.168.5.1:443`, `[fd00::1]:443`, `fd00::1`).
  static String extractHost(String raw) {
    var input = raw.trim();
    if (input.startsWith('http://') || input.startsWith('https://')) {
      final parsed = Uri.tryParse(input);
      if (parsed != null && parsed.host.isNotEmpty) {
        return parsed.host;
      }
    }
    if (input.startsWith('[')) {
      final end = input.indexOf(']');
      if (end != -1) {
        return input.substring(1, end);
      }
    }
    if (':'.allMatches(input).length > 1) {
      // Bare IPv6 literal.
      return input;
    }
    final colon = input.lastIndexOf(':');
    if (colon != -1) {
      final maybePort = input.substring(colon + 1);
      if (maybePort.isNotEmpty && int.tryParse(maybePort) != null) {
        return input.substring(0, colon);
      }
    }
    return input;
  }

  /// Builds `http://<host>:<port>`, bracketing IPv6 literals.
  static String buildBaseUrl(String hostWithPort, int port) {
    final host = extractHost(hostWithPort);
    final formattedHost = host.contains(':') ? '[$host]' : host;
    return 'http://$formattedHost:$port';
  }

  Map<String, String> get _headers => {
    if (_secret != null && _secret.isNotEmpty)
      'Authorization': 'Bearer $_secret',
  };

  Options _options({Duration? receiveTimeout, ResponseType? responseType}) {
    return Options(
      headers: _headers,
      receiveTimeout: receiveTimeout,
      responseType: responseType,
      validateStatus: (status) => status != null && status < 500,
    );
  }

  Map<String, dynamic> _decodeMap(Response<dynamic> response, String op) {
    final status = response.statusCode ?? 0;
    if (status == 401) {
      throw const ClashApiException('Unauthorized', statusCode: 401);
    }
    if (status < 200 || status >= 300) {
      final body = response.data;
      final detail = body is Map ? body['message']?.toString() : null;
      throw ClashApiException(
        detail ?? '$op failed',
        statusCode: status == 0 ? null : status,
      );
    }
    final data = response.data is String
        ? jsonDecode(response.data as String)
        : response.data;
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    throw ClashApiException('Invalid response for $op');
  }

  Future<ClashVersion> fetchVersion() async {
    try {
      final response = await _dio.get<dynamic>(
        '$baseUrl/version',
        options: _options(),
      );
      return ClashVersion.fromJson(_decodeMap(response, 'GET /version'));
    } on DioException catch (e) {
      throw _wrapDio(e, 'GET /version');
    }
  }

  Future<ClashConfig> fetchConfig() async {
    try {
      final response = await _dio.get<dynamic>(
        '$baseUrl/configs',
        options: _options(),
      );
      return ClashConfig.fromJson(_decodeMap(response, 'GET /configs'));
    } on DioException catch (e) {
      throw _wrapDio(e, 'GET /configs');
    }
  }

  Future<void> setMode(String mode) async {
    final normalised = mode.trim().toLowerCase();
    try {
      final response = await _dio.patch<dynamic>(
        '$baseUrl/configs',
        data: {'mode': normalised},
        options: _options(),
      );
      final status = response.statusCode ?? 0;
      if (status == 401) {
        throw const ClashApiException('Unauthorized', statusCode: 401);
      }
      if (status < 200 || status >= 300) {
        throw ClashApiException(
          'PATCH /configs failed',
          statusCode: status == 0 ? null : status,
        );
      }
    } on DioException catch (e) {
      throw _wrapDio(e, 'PATCH /configs');
    }
  }

  Future<List<ClashProxyGroup>> fetchProxies() async {
    try {
      final response = await _dio.get<dynamic>(
        '$baseUrl/proxies',
        options: _options(),
      );
      final root = _decodeMap(response, 'GET /proxies');
      return parseProxyGroups(root);
    } on DioException catch (e) {
      throw _wrapDio(e, 'GET /proxies');
    }
  }

  /// Parses Mihomo's `GET /proxies` payload into ordered policy groups.
  static List<ClashProxyGroup> parseProxyGroups(Map<String, dynamic> root) {
    final rawProxies = root['proxies'];
    if (rawProxies is! Map) return const [];
    final proxies = <String, Map<String, dynamic>>{};
    for (final entry in rawProxies.entries) {
      if (entry.value is Map) {
        proxies[entry.key.toString()] = Map<String, dynamic>.from(
          entry.value as Map,
        );
      }
    }

    int? latestDelay(String name) {
      final node = proxies[name];
      if (node == null) return null;
      final history = node['history'];
      if (history is! List || history.isEmpty) return null;
      final last = history.last;
      if (last is! Map) return null;
      final delay = last['delay'];
      if (delay is int) return delay > 0 ? delay : null;
      if (delay is num) return delay > 0 ? delay.toInt() : null;
      return null;
    }

    ClashProxyGroup? buildGroup(String name) {
      final data = proxies[name];
      if (data == null) return null;
      final type = data['type']?.toString() ?? '';
      if (!_groupTypes.contains(type)) return null;
      final rawAll = data['all'];
      final all = rawAll is List
          ? [for (final item in rawAll) item.toString()]
          : const <String>[];
      final delays = <String, int?>{
        for (final member in all) member: latestDelay(member),
      };
      return ClashProxyGroup(
        name: name,
        type: type,
        now: data['now']?.toString() ?? '',
        all: all,
        delays: delays,
      );
    }

    final orderedNames = <String>[];
    final seen = <String>{};
    final global = proxies['GLOBAL'];
    if (global != null && global['all'] is List) {
      for (final item in global['all'] as List) {
        final name = item.toString();
        if (name == 'GLOBAL') continue;
        if (proxies.containsKey(name) && seen.add(name)) {
          orderedNames.add(name);
        }
      }
    }
    final remaining =
        proxies.keys
            .where((name) => name != 'GLOBAL' && !seen.contains(name))
            .toList()
          ..sort();
    orderedNames.addAll(remaining);
    if (proxies.containsKey('GLOBAL')) {
      orderedNames.add('GLOBAL');
    }

    return [
      for (final name in orderedNames)
        if (buildGroup(name) case final group?) group,
    ];
  }

  Future<void> selectProxy(String group, String proxy) async {
    final encodedGroup = Uri.encodeComponent(group);
    try {
      final response = await _dio.put<dynamic>(
        '$baseUrl/proxies/$encodedGroup',
        data: {'name': proxy},
        options: _options(),
      );
      final status = response.statusCode ?? 0;
      if (status == 401) {
        throw const ClashApiException('Unauthorized', statusCode: 401);
      }
      if (status < 200 || status >= 300) {
        throw ClashApiException(
          'PUT /proxies/$group failed',
          statusCode: status == 0 ? null : status,
        );
      }
    } on DioException catch (e) {
      throw _wrapDio(e, 'PUT /proxies/$group');
    }
  }

  /// Runs Mihomo's native group delay test (`GET /group/<group>/delay`).
  Future<Map<String, int>> testGroupDelay(
    String group, {
    String url = defaultDelayTestUrl,
    int timeoutMs = defaultDelayTimeoutMs,
  }) async {
    final encodedGroup = Uri.encodeComponent(group);
    try {
      final response = await _dio.get<dynamic>(
        '$baseUrl/group/$encodedGroup/delay',
        queryParameters: {'url': url, 'timeout': timeoutMs},
        options: _options(
          receiveTimeout: Duration(milliseconds: timeoutMs + 5000),
        ),
      );
      final map = _decodeMap(response, 'GET /group/$group/delay');
      final delays = <String, int>{};
      for (final entry in map.entries) {
        final val = entry.value;
        if (val is int && val > 0) {
          delays[entry.key] = val;
        } else if (val is num && val > 0) {
          delays[entry.key] = val.toInt();
        }
      }
      return delays;
    } on DioException catch (e) {
      throw _wrapDio(e, 'GET /group/$group/delay');
    }
  }

  /// Runs a single proxy delay test (`GET /proxies/<proxy>/delay`).
  Future<int?> testProxyDelay(
    String proxy, {
    String url = defaultDelayTestUrl,
    int timeoutMs = defaultDelayTimeoutMs,
  }) async {
    final encodedProxy = Uri.encodeComponent(proxy);
    try {
      final response = await _dio.get<dynamic>(
        '$baseUrl/proxies/$encodedProxy/delay',
        queryParameters: {'url': url, 'timeout': timeoutMs},
        options: _options(
          receiveTimeout: Duration(milliseconds: timeoutMs + 3000),
        ),
      );
      final map = _decodeMap(response, 'GET /proxies/$proxy/delay');
      final delay = map['delay'];
      if (delay is int && delay > 0) return delay;
      if (delay is num && delay > 0) return delay.toInt();
      return null;
    } on DioException catch (e) {
      throw _wrapDio(e, 'GET /proxies/$proxy/delay');
    }
  }

  Future<ClashConnectionSummary> fetchConnections() async {
    try {
      final response = await _dio.get<dynamic>(
        '$baseUrl/connections',
        options: _options(),
      );
      return ClashConnectionSummary.fromJson(
        _decodeMap(response, 'GET /connections'),
      );
    } on DioException catch (e) {
      throw _wrapDio(e, 'GET /connections');
    }
  }

  /// Streams live upload/download rates from Mihomo's chunked `GET /traffic`.
  ///
  /// Keeps a bounded header/connect timeout while allowing the chunked body to
  /// stay open indefinitely. Pass [cancelToken] and cancel it when leaving the
  /// screen so the socket is closed immediately.
  Stream<ClashTraffic> trafficStream({CancelToken? cancelToken}) async* {
    final response = await _dio
        .get<ResponseBody>(
          '$baseUrl/traffic',
          cancelToken: cancelToken,
          options: _options(
            receiveTimeout: Duration.zero,
            responseType: ResponseType.stream,
          ),
        )
        .timeout(const Duration(seconds: 8));
    final status = response.statusCode ?? 0;
    if (status == 401) {
      throw const ClashApiException('Unauthorized', statusCode: 401);
    }
    if (status < 200 || status >= 300 || response.data == null) {
      throw ClashApiException(
        'GET /traffic failed',
        statusCode: status == 0 ? null : status,
      );
    }

    final lines = response.data!.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          yield ClashTraffic.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (e) {
        Logger.debug('Ignoring malformed /traffic line: $e');
      }
    }
  }

  ClashApiException _wrapDio(DioException e, String op) {
    final status = e.response?.statusCode;
    if (status == 401) {
      return const ClashApiException('Unauthorized', statusCode: 401);
    }
    return ClashApiException(
      e.message ?? '$op failed',
      statusCode: status,
    );
  }

  void close() {
    if (_ownsDio) {
      _dio.close(force: true);
    }
  }
}
