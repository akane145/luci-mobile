class Router {
  static const int defaultClashPort = 9090;
  static const String defaultClashServiceName = 'clashoo';
  static const String defaultWolInterface = 'br-lan';

  final String id;
  final String ipAddress;
  final String username;
  final String password;
  final bool useHttps;
  final String? lastKnownHostname;
  final String? alternateAddress;
  final bool? alternateUseHttps;
  final int activeAddressIndex;
  final int clashPort;
  final String clashServiceName;
  final String wolInterface;

  Router({
    required this.id,
    required this.ipAddress,
    required this.username,
    required this.password,
    required this.useHttps,
    this.lastKnownHostname,
    this.alternateAddress,
    this.alternateUseHttps,
    this.activeAddressIndex = 0,
    this.clashPort = defaultClashPort,
    this.clashServiceName = defaultClashServiceName,
    this.wolInterface = defaultWolInterface,
  });

  /// The address currently in use (based on last successful connection).
  String get activeAddress =>
      activeAddressIndex == 1 && hasFallback ? alternateAddress! : ipAddress;

  /// The protocol for the currently active address.
  bool get activeUseHttps =>
      activeAddressIndex == 1 && hasFallback ? alternateUseHttps! : useHttps;

  /// The other address (if any).
  String? get inactiveAddress => !hasFallback
      ? null
      : activeAddressIndex == 0
      ? alternateAddress
      : ipAddress;

  /// The protocol for the inactive address.
  bool? get inactiveUseHttps => !hasFallback
      ? null
      : activeAddressIndex == 0
      ? alternateUseHttps
      : useHttps;

  /// Whether this router has a fallback address configured.
  bool get hasFallback =>
      alternateAddress != null &&
      alternateAddress!.isNotEmpty &&
      alternateUseHttps != null;

  factory Router.fromJson(Map<String, dynamic> json) {
    return Router(
      id: json['id'] as String,
      ipAddress: json['ipAddress'] as String,
      username: json['username'] as String,
      password: json['password'] as String,
      useHttps: json['useHttps'] == true || json['useHttps'] == 'true',
      lastKnownHostname: json['lastKnownHostname'] as String?,
      alternateAddress: json['alternateAddress'] as String?,
      alternateUseHttps: json['alternateUseHttps'] == null
          ? null
          : json['alternateUseHttps'] == true ||
                json['alternateUseHttps'] == 'true',
      activeAddressIndex: json['activeAddressIndex'] as int? ?? 0,
      clashPort: _parsePort(json['clashPort']) ?? defaultClashPort,
      clashServiceName:
          _parseNonEmpty(json['clashServiceName']) ?? defaultClashServiceName,
      wolInterface: _parseNonEmpty(json['wolInterface']) ?? defaultWolInterface,
    );
  }

  static int? _parsePort(dynamic value) {
    final parsed = value is int
        ? value
        : value is String
        ? int.tryParse(value.trim())
        : null;
    if (parsed == null || parsed < 1 || parsed > 65535) return null;
    return parsed;
  }

  static String? _parseNonEmpty(dynamic value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'ipAddress': ipAddress,
    'username': username,
    'password': password,
    'useHttps': useHttps,
    if (lastKnownHostname != null) 'lastKnownHostname': lastKnownHostname,
    if (alternateAddress != null) 'alternateAddress': alternateAddress,
    if (alternateUseHttps != null) 'alternateUseHttps': alternateUseHttps,
    if (activeAddressIndex != 0) 'activeAddressIndex': activeAddressIndex,
    if (clashPort != defaultClashPort) 'clashPort': clashPort,
    if (clashServiceName != defaultClashServiceName)
      'clashServiceName': clashServiceName,
    if (wolInterface != defaultWolInterface) 'wolInterface': wolInterface,
  };

  Router copyWith({
    String? id,
    String? ipAddress,
    String? username,
    String? password,
    bool? useHttps,
    String? lastKnownHostname,
    String? alternateAddress,
    bool? alternateUseHttps,
    int? activeAddressIndex,
    int? clashPort,
    String? clashServiceName,
    String? wolInterface,
    bool clearAlternate = false,
  }) {
    return Router(
      id: id ?? this.id,
      ipAddress: ipAddress ?? this.ipAddress,
      username: username ?? this.username,
      password: password ?? this.password,
      useHttps: useHttps ?? this.useHttps,
      lastKnownHostname: lastKnownHostname ?? this.lastKnownHostname,
      alternateAddress: clearAlternate
          ? null
          : alternateAddress ?? this.alternateAddress,
      alternateUseHttps: clearAlternate
          ? null
          : alternateUseHttps ?? this.alternateUseHttps,
      activeAddressIndex: clearAlternate
          ? 0
          : activeAddressIndex ?? this.activeAddressIndex,
      clashPort: clashPort ?? this.clashPort,
      clashServiceName: clashServiceName ?? this.clashServiceName,
      wolInterface: wolInterface ?? this.wolInterface,
    );
  }
}
