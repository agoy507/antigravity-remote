class ServerStatus {
  final double cpuPercent;
  final int ramUsedMb;
  final int ramTotalMb;
  final String osName;
  final String workspaceRoot;
  final bool isOnline;

  const ServerStatus({
    this.cpuPercent = 0.0,
    this.ramUsedMb = 0,
    this.ramTotalMb = 0,
    this.osName = 'Windows',
    this.workspaceRoot = '',
    this.isOnline = false,
  });

  factory ServerStatus.fromJson(Map<String, dynamic> json) {
    final system = json['system'] as Map<String, dynamic>? ?? {};
    final workspace = json['workspace'] as Map<String, dynamic>? ?? {};
    final antigravity = json['antigravity'] as Map<String, dynamic>? ?? {};

    return ServerStatus(
      cpuPercent: (system['cpu_percent'] as num?)?.toDouble() ?? 0.0,
      ramUsedMb: system['ram_used_mb'] as int? ?? 0,
      ramTotalMb: system['ram_total_mb'] as int? ?? 0,
      osName: system['os'] as String? ?? 'Windows',
      workspaceRoot: workspace['root'] as String? ?? '',
      isOnline: antigravity['status'] == 'ONLINE',
    );
  }

  ServerStatus copyWith({
    double? cpuPercent,
    int? ramUsedMb,
    int? ramTotalMb,
    String? osName,
    String? workspaceRoot,
    bool? isOnline,
  }) {
    return ServerStatus(
      cpuPercent: cpuPercent ?? this.cpuPercent,
      ramUsedMb: ramUsedMb ?? this.ramUsedMb,
      ramTotalMb: ramTotalMb ?? this.ramTotalMb,
      osName: osName ?? this.osName,
      workspaceRoot: workspaceRoot ?? this.workspaceRoot,
      isOnline: isOnline ?? this.isOnline,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ServerStatus &&
          runtimeType == other.runtimeType &&
          cpuPercent == other.cpuPercent &&
          ramUsedMb == other.ramUsedMb &&
          ramTotalMb == other.ramTotalMb &&
          osName == other.osName &&
          workspaceRoot == other.workspaceRoot &&
          isOnline == other.isOnline;

  @override
  int get hashCode => Object.hash(
        cpuPercent,
        ramUsedMb,
        ramTotalMb,
        osName,
        workspaceRoot,
        isOnline,
      );
}
