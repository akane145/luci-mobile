import 'package:flutter/foundation.dart';

import 'package:luci_mobile/models/service_status.dart';

/// Per-router Clashoo / Mihomo connection parameters.
@immutable
class ClashConnectionSettings {
  const ClashConnectionSettings({
    required this.routerId,
    required this.host,
    this.port = 9090,
    this.secret,
    this.serviceName = 'clashoo',
  });

  final String routerId;
  final String host;
  final int port;
  final String? secret;
  final String serviceName;

  bool get hasSecret => secret != null && secret!.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClashConnectionSettings &&
          other.routerId == routerId &&
          other.host == host &&
          other.port == port &&
          other.secret == secret &&
          other.serviceName == serviceName;

  @override
  int get hashCode => Object.hash(routerId, host, port, secret, serviceName);
}

/// Response from Mihomo `GET /version`.
@immutable
class ClashVersion {
  const ClashVersion({required this.version, this.meta = false});

  final String version;
  final bool meta;

  factory ClashVersion.fromJson(Map<String, dynamic> json) {
    return ClashVersion(
      version: json['version']?.toString() ?? 'Unknown',
      meta: json['meta'] == true,
    );
  }
}

/// Subset of Mihomo `GET /configs`.
@immutable
class ClashConfig {
  const ClashConfig({
    required this.mode,
    this.mixedPort,
    this.allowLan = false,
    this.tunEnabled = false,
  });

  /// Normalised lowercase mode: `rule`, `global`, or `direct`.
  final String mode;
  final int? mixedPort;
  final bool allowLan;
  final bool tunEnabled;

  factory ClashConfig.fromJson(Map<String, dynamic> json) {
    final rawMode = (json['mode']?.toString() ?? 'rule').trim().toLowerCase();
    final mode = switch (rawMode) {
      'global' => 'global',
      'direct' => 'direct',
      _ => 'rule',
    };
    final tun = json['tun'];
    return ClashConfig(
      mode: mode,
      mixedPort: _toInt(json['mixed-port']) ?? _toInt(json['port']),
      allowLan: json['allow-lan'] == true,
      tunEnabled: tun is Map && tun['enable'] == true,
    );
  }

  ClashConfig copyWith({
    String? mode,
    int? mixedPort,
    bool? allowLan,
    bool? tunEnabled,
  }) {
    return ClashConfig(
      mode: mode ?? this.mode,
      mixedPort: mixedPort ?? this.mixedPort,
      allowLan: allowLan ?? this.allowLan,
      tunEnabled: tunEnabled ?? this.tunEnabled,
    );
  }
}

/// One Mihomo proxy group (`Selector`, `URLTest`, `Fallback`, `LoadBalance`).
@immutable
class ClashProxyGroup {
  const ClashProxyGroup({
    required this.name,
    required this.type,
    required this.now,
    required this.all,
    this.delays = const {},
  });

  final String name;
  final String type;
  final String now;
  final List<String> all;

  /// Latest measured delay in ms per proxy name (0 or null means untested / timeout).
  final Map<String, int?> delays;

  bool get isSelectable => type == 'Selector';

  int? delayOf(String proxyName) => delays[proxyName];

  ClashProxyGroup copyWith({
    String? now,
    Map<String, int?>? delays,
  }) {
    return ClashProxyGroup(
      name: name,
      type: type,
      now: now ?? this.now,
      all: all,
      delays: delays ?? this.delays,
    );
  }
}

/// One sample from Mihomo `GET /traffic`.
@immutable
class ClashTraffic {
  const ClashTraffic({required this.up, required this.down});

  static const zero = ClashTraffic(up: 0, down: 0);

  /// Upload bytes per second.
  final int up;

  /// Download bytes per second.
  final int down;

  factory ClashTraffic.fromJson(Map<String, dynamic> json) {
    return ClashTraffic(
      up: _toInt(json['up']) ?? 0,
      down: _toInt(json['down']) ?? 0,
    );
  }
}

/// Summary from Mihomo `GET /connections`.
@immutable
class ClashConnectionSummary {
  const ClashConnectionSummary({
    required this.count,
    required this.uploadTotal,
    required this.downloadTotal,
    this.memory = 0,
  });

  static const empty = ClashConnectionSummary(
    count: 0,
    uploadTotal: 0,
    downloadTotal: 0,
  );

  final int count;
  final int uploadTotal;
  final int downloadTotal;
  final int memory;

  factory ClashConnectionSummary.fromJson(Map<String, dynamic> json) {
    final list = json['connections'];
    return ClashConnectionSummary(
      count: list is List ? list.length : 0,
      uploadTotal: _toInt(json['uploadTotal']) ?? 0,
      downloadTotal: _toInt(json['downloadTotal']) ?? 0,
      memory: _toInt(json['memory']) ?? 0,
    );
  }
}

/// One `config lan_acl` section in `/etc/config/clashoo`.
@immutable
class ClashLanAclRule {
  const ClashLanAclRule({
    required this.section,
    required this.name,
    required this.enabled,
    required this.proxy,
    required this.dns,
    required this.ips,
  });

  final String section;
  final String name;
  final bool enabled;
  final bool proxy;
  final bool dns;
  final List<String> ips;

  /// Rules without an `ip` list act as the default fallback rule.
  bool get isDefault => ips.isEmpty;

  ClashLanAclRule copyWith({
    bool? enabled,
    bool? proxy,
    bool? dns,
    List<String>? ips,
  }) {
    return ClashLanAclRule(
      section: section,
      name: name,
      enabled: enabled ?? this.enabled,
      proxy: proxy ?? this.proxy,
      dns: dns ?? this.dns,
      ips: ips ?? this.ips,
    );
  }
}

/// Combined snapshot rendered by the Clashoo control screen.
@immutable
class ClashOverview {
  const ClashOverview({
    required this.settings,
    this.serviceStatus,
    this.version,
    this.config,
    this.groups = const [],
    this.connections,
    this.lanAclRules = const [],
    this.apiError,
    this.isUnauthorized = false,
  });

  final ClashConnectionSettings settings;
  final ServiceStatus? serviceStatus;
  final ClashVersion? version;
  final ClashConfig? config;
  final List<ClashProxyGroup> groups;
  final ClashConnectionSummary? connections;
  final List<ClashLanAclRule> lanAclRules;
  final String? apiError;
  final bool isUnauthorized;

  bool get isApiReachable => version != null && config != null;

  ClashOverview copyWith({
    ServiceStatus? serviceStatus,
    ClashVersion? version,
    ClashConfig? config,
    List<ClashProxyGroup>? groups,
    ClashConnectionSummary? connections,
    List<ClashLanAclRule>? lanAclRules,
    String? apiError,
    bool clearApiError = false,
    bool? isUnauthorized,
  }) {
    return ClashOverview(
      settings: settings,
      serviceStatus: serviceStatus ?? this.serviceStatus,
      version: version ?? this.version,
      config: config ?? this.config,
      groups: groups ?? this.groups,
      connections: connections ?? this.connections,
      lanAclRules: lanAclRules ?? this.lanAclRules,
      apiError: clearApiError ? null : (apiError ?? this.apiError),
      isUnauthorized: isUnauthorized ?? this.isUnauthorized,
    );
  }
}

int? _toInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
