import 'dart:convert';

import 'agent_files.dart';

/// An SSH destination typed into the phone app: `user@host`, `user@host:port`, or `demo-*`.
class ParsedTarget {
  final String user;
  final String host;
  final int port;

  const ParsedTarget(this.user, this.host, this.port);

  String get hostPort => '$host:$port';

  static final _re = RegExp(r'^([A-Za-z0-9._-]+)@([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(?::(\d{1,5}))?$');
  static final _demo = RegExp(r'^demo-[a-z]+$');

  static bool isDemo(String t) => _demo.hasMatch(t.trim());

  static ParsedTarget? parse(String raw) {
    final m = _re.firstMatch(raw.trim());
    if (m == null) return null;
    final portStr = m.group(3);
    final port = (portStr == null || portStr.isEmpty) ? 22 : (int.tryParse(portStr) ?? 0);
    if (port < 1 || port > 65535) return null;
    var host = m.group(2)!;
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    return ParsedTarget(m.group(1)!, host, port);
  }

  /// Human-friendly validation error, or null when valid.
  static String? problem(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 'Enter user@address (for example, sam@100.64.0.10).';
    if (isDemo(t) || parse(t) != null) return null;
    if (t == 'local') return 'On mobile, add your computers over SSH as user@address.';
    if (!t.contains('@')) return 'Include your SSH username: user@$t';
    return '"$t" is not a valid SSH target. Use user@address or user@address:port.';
  }
}

class HealthCheck {
  final String name;
  final String url;

  const HealthCheck({required this.name, required this.url});

  Map<String, dynamic> toJson() => {'name': name, 'url': url};

  static HealthCheck? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final url = (raw['url'] ?? '').toString().trim();
    if (url.isEmpty) return null;
    final name = (raw['name'] ?? '').toString().trim();
    return HealthCheck(name: name.isEmpty ? url : name, url: url);
  }
}

class HostConfig {
  final String id;
  final String name;
  final String target;
  final List<String> services;
  final List<HealthCheck> checks;

  const HostConfig({
    required this.id,
    required this.name,
    required this.target,
    this.services = const [],
    this.checks = const [],
  });

  HostConfig copyWith({
    String? name,
    String? target,
    List<String>? services,
    List<HealthCheck>? checks,
  }) =>
      HostConfig(
        id: id,
        name: name ?? this.name,
        target: target ?? this.target,
        services: services ?? this.services,
        checks: checks ?? this.checks,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'target': target,
        'services': services,
        'checks': checks.map((c) => c.toJson()).toList(),
      };

  static HostConfig? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final target = (raw['target'] ?? '').toString().trim();
    if (ParsedTarget.problem(target) != null) return null;
    final id = (raw['id'] ?? '').toString().trim();
    final name = (raw['name'] ?? '').toString().trim();
    final services = (raw['services'] is List)
        ? (raw['services'] as List).map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
        : <String>[];
    final checks = (raw['checks'] is List)
        ? (raw['checks'] as List).map(HealthCheck.fromJson).whereType<HealthCheck>().toList()
        : <HealthCheck>[];
    return HostConfig(
      id: id.isEmpty ? DateTime.now().microsecondsSinceEpoch.toString() : id,
      name: name.isEmpty ? target : name,
      target: target,
      services: services,
      checks: checks,
    );
  }
}

/// Single-quotes a value for bash, matching web/hostdeck.py and macos/SSH.swift.
String shq(String s) => "'${s.replaceAll("'", r"'\''")}'";

class AgentScripts {
  static const Map<String, int> commands = {
    'volume': 1,
    'mute': 0,
    'brightness': 1,
    'lock': 0,
    'unlock': 0,
    'login': 0,
    'media': 1,
    'open': 3,
    'quit-browser': 1,
    'profile': 1,
    'awake': 1,
    'night': 1,
    'dnd': 1,
    'notify': 2,
    'docker': 2,
    'service': 2,
    'sleep': 0,
    'shutdown': 0,
  };

  static String env(HostConfig h) {
    final checksJson = jsonEncode(h.checks.map((c) => c.toJson()).toList());
    return 'export HOSTDECK_SERVICES=${shq(h.services.join(' '))}\n'
        'export HOSTDECK_CHECKS=${shq(checksJson)}\n';
  }

  static String control(HostConfig h, String osName, List<String> command) {
    final script = agentFiles['$osName/control.sh'];
    if (script == null) throw StateError('Missing control agent for $osName');
    return '${env(h)}$script\nhd ${command.map(shq).join(' ')}\n';
  }

  static String? view(HostConfig h, String osName, String name) {
    final py = agentFiles['$osName/$name.py'];
    if (py != null) {
      return "${env(h)}python3 - <<'HOSTDECK_EOF'\n$py\nHOSTDECK_EOF\n";
    }
    final js = agentFiles['$osName/$name.js'];
    if (js != null) {
      return "${env(h)}osascript -l JavaScript - <<'HOSTDECK_EOF'\n$js\nHOSTDECK_EOF\n";
    }
    return null;
  }
}

class HostState {
  String? os;
  (double, double)? prevCpu;
  (double, double, double)? prevNet;
  double? cpuPct;
}

class GpuInfo {
  final String name;
  final double util;
  final double? vramUsedMb;
  final double? vramTotalMb;
  final double? temp;
  final double? powerW;

  const GpuInfo({
    required this.name,
    required this.util,
    this.vramUsedMb,
    this.vramTotalMb,
    this.temp,
    this.powerW,
  });
}

class ContainerInfo {
  final String name;
  final String state;
  final String status;

  const ContainerInfo({required this.name, required this.state, required this.status});
  bool get running => state == 'running';
}

class ServiceInfo {
  final String spec;
  final String state;

  const ServiceInfo({required this.spec, required this.state});
  bool get active => state == 'active';
  bool get isSystem => spec.startsWith('system:');
  String get displayName => spec.replaceFirst(RegExp(r'^(user|system):'), '');
}

class ProcInfo {
  final double cpu;
  final double mem;
  final String name;

  const ProcInfo({required this.cpu, required this.mem, required this.name});
}

class HostStatus {
  String os = '';
  String host = '';
  String distro = '';
  String kernel = '';
  String arch = '';
  String desktop = '';
  String load = '';
  String seat = '';
  String profile = '';
  String ip = '';
  String vpn = '';
  String player = '';
  String pstatus = '';
  String title = '';
  String artist = '';
  int uptime = 0;
  int ncpu = 0;
  double? cpu;
  double? memTotal;
  double? memAvail;
  double? swapTotal;
  double? swapFree;
  double? diskSize;
  double? diskUsed;
  double? diskAvail;
  GpuInfo? gpu;
  double? cpuTemp;
  double? nvmeTemp;
  List<int> fans = [];
  int? battery;
  String batteryStatus = '';
  double? volume;
  bool muted = false;
  bool awake = false;
  bool night = false;
  bool dnd = false;
  bool locked = false;
  double? brightness;
  double? rx;
  double? tx;
  String? wifiSsid;
  String? wifiSignal;
  List<ContainerInfo> containers = [];
  List<ServiceInfo> services = [];
  List<ProcInfo> procs = [];
  List<String> browsers = [];
  Set<String> caps = {};

  bool can(String cap) => caps.contains(cap);
}

/// Port of parse_status() in web/hostdeck.py.
HostStatus parseStatus(String text, HostState st, {double? nowSec}) {
  final s = HostStatus();
  final now = nowSec ?? (DateTime.now().millisecondsSinceEpoch / 1000.0);

  List<double> nums(String v) => v
      .split(RegExp(r'\s+'))
      .where((x) => x.isNotEmpty)
      .map(double.tryParse)
      .whereType<double>()
      .toList();

  for (final line in const LineSplitter().convert(text)) {
    final eq = line.indexOf('=');
    if (eq < 0) continue;
    final k = line.substring(0, eq);
    final v = line.substring(eq + 1).trim();
    switch (k) {
      case 'os':
        s.os = v;
      case 'host':
        s.host = v;
      case 'distro':
        s.distro = v;
      case 'kernel':
        s.kernel = v;
      case 'arch':
        s.arch = v;
      case 'desktop':
        s.desktop = v;
      case 'load':
        s.load = v;
      case 'seat':
        s.seat = v;
      case 'profile':
        s.profile = v;
      case 'ip':
        s.ip = v;
      case 'vpn':
        s.vpn = v;
      case 'player':
        s.player = v;
      case 'pstatus':
        s.pstatus = v;
      case 'title':
        s.title = v;
      case 'artist':
        s.artist = v;
      case 'uptime':
        s.uptime = int.tryParse(v) ?? 0;
      case 'ncpu':
        s.ncpu = int.tryParse(v) ?? 0;
      case 'cpu':
        final p = nums(v);
        if (p.length == 2) {
          final prev = st.prevCpu;
          if (prev != null && p[0] > prev.$1) {
            final pct = 1.0 - (p[1] - prev.$2) / (p[0] - prev.$1);
            st.cpuPct = pct.clamp(0.0, 1.0);
          }
          st.prevCpu = (p[0], p[1]);
          s.cpu = st.cpuPct;
        }
      case 'cpupct':
        s.cpu = double.tryParse(v);
      case 'mem':
        final p = nums(v);
        if (p.length == 2) {
          s.memTotal = p[0] * 1024;
          s.memAvail = p[1] * 1024;
        }
      case 'swap':
        final p = nums(v);
        if (p.length == 2) {
          s.swapTotal = p[0] * 1024;
          s.swapFree = p[1] * 1024;
        }
      case 'disk':
        final p = nums(v);
        if (p.length == 3) {
          s.diskSize = p[0];
          s.diskUsed = p[1];
          s.diskAvail = p[2];
        }
      case 'gpu':
        final p = v.split(',').map((x) => x.trim()).toList();
        if (p.length >= 6) {
          s.gpu = GpuInfo(
            name: p[0].replaceFirst('NVIDIA GeForce ', ''),
            util: (double.tryParse(p[1]) ?? 0) / 100.0,
            vramUsedMb: double.tryParse(p[2]),
            vramTotalMb: double.tryParse(p[3]),
            temp: double.tryParse(p[4]),
            powerW: double.tryParse(p[5]),
          );
        }
      case 'cputemp':
        final n = int.tryParse(v);
        if (n != null) s.cpuTemp = n / 1000.0;
      case 'nvmetemp':
        final n = int.tryParse(v);
        if (n != null) {
          final t = n / 1000.0;
          s.nvmeTemp = (s.nvmeTemp == null || t > s.nvmeTemp!) ? t : s.nvmeTemp;
        }
      case 'fan':
        final n = int.tryParse(v);
        if (n != null) s.fans.add(n);
      case 'bat':
        final sp = v.indexOf(' ');
        if (sp > 0) {
          final pct = int.tryParse(v.substring(0, sp));
          if (pct != null) {
            s.battery = pct;
            s.batteryStatus = v.substring(sp + 1);
          }
        }
      case 'volume':
        s.volume = double.tryParse(v);
      case 'muted':
        s.muted = v == 'true';
      case 'awake':
        s.awake = v == 'true';
      case 'night':
        s.night = v == 'true';
      case 'dnd':
        s.dnd = v == 'true';
      case 'locked':
        s.locked = v == 'yes';
      case 'bright':
        final p = nums(v);
        if (p.length == 2 && p[1] > 0) s.brightness = p[0] / p[1];
      case 'net':
        final p = nums(v);
        if (p.length == 2) {
          final prev = st.prevNet;
          if (prev != null) {
            final dt = (now - prev.$3) < 0.5 ? 0.5 : (now - prev.$3);
            s.rx = (p[0] - prev.$1) < 0 ? 0.0 : (p[0] - prev.$1) / dt;
            s.tx = (p[1] - prev.$2) < 0 ? 0.0 : (p[1] - prev.$2) / dt;
          }
          st.prevNet = (p[0], p[1], now);
        }
      case 'wifi':
        final bar = v.indexOf('|');
        if (bar >= 0) {
          final ssid = v.substring(bar + 1);
          if (ssid.isNotEmpty) {
            s.wifiSignal = v.substring(0, bar);
            s.wifiSsid = ssid;
          }
        }
      case 'docker':
        final p1 = v.indexOf('|');
        final p2 = p1 < 0 ? -1 : v.indexOf('|', p1 + 1);
        if (p1 > 0 && p2 > p1) {
          s.containers.add(ContainerInfo(
            name: v.substring(0, p1),
            state: v.substring(p1 + 1, p2),
            status: v.substring(p2 + 1),
          ));
        }
      case 'svc':
        final bar = v.indexOf('|');
        if (bar > 0) {
          s.services.add(ServiceInfo(spec: v.substring(0, bar), state: v.substring(bar + 1)));
        }
      case 'proc':
        final p1 = v.indexOf('|');
        final p2 = p1 < 0 ? -1 : v.indexOf('|', p1 + 1);
        if (p1 > 0 && p2 > p1) {
          final c = double.tryParse(v.substring(0, p1));
          final m = double.tryParse(v.substring(p1 + 1, p2));
          if (c != null && m != null) {
            s.procs.add(ProcInfo(cpu: c, mem: m, name: v.substring(p2 + 1)));
          }
        }
      case 'browser':
        if (v.isNotEmpty) s.browsers.add(v);
      case 'caps':
        s.caps = v.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toSet();
    }
  }
  s.containers.sort((a, b) => a.name.compareTo(b.name));
  return s;
}
