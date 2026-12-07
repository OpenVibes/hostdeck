import 'dart:convert';
import 'dart:math' as math;

/// Result of running a remote command over SSH (or against a demo host).
class SshExecResult {
  final bool ok;
  final String out;
  final String err;
  final int code;

  const SshExecResult({
    required this.ok,
    required this.out,
    required this.err,
    this.code = 0,
  });
}

/// Canned demo hosts (`demo-linux`, `demo-mac`) matching web/demo.py and macos/Demo.swift.
class DemoHosts {
  static const _linuxCaps =
      'lock unlock volume brightness media open quit-browser awake night dnd profile notify docker services sleep shutdown';
  static const _macCaps = 'lock volume notify media open quit-browser awake services sleep shutdown';

  static double _now() => DateTime.now().millisecondsSinceEpoch / 1000.0;
  static double _r1(double x) => (x * 10).roundToDouble() / 10.0;

  static String status(bool mac) {
    final t = _now();
    final List<String> lines;
    if (mac) {
      final busy = (math.cos(t / 9) + 1) / 2;
      lines = [
        'os=macos',
        'host=MacBook Air',
        'distro=macOS 15.4',
        'kernel=Darwin 24.4.0',
        'arch=arm64',
        'uptime=${t.toInt() % 400000}',
        'ncpu=8',
        'cpupct=${(0.08 + busy * 0.25).toStringAsFixed(3)}',
        'load=1.62 1.80 1.71',
        'mem=16777216 6291456',
        'swap=1048576 838860',
        'disk=494384795648 271828182016 222556613632',
        'bat=81 Discharging',
        'ip=192.168.1.52',
        'net=${(t * 640000).toInt()} ${(t * 120000).toInt()}',
        'seat=user',
        'locked=no',
        'volume=0.30',
        'muted=false',
        'player=music',
        'pstatus=Paused',
        'title=Glass Harbour',
        'artist=Lumen Trio',
        'browser=default',
        'browser=safari',
        'browser=firefox',
        'awake=false',
        'profile=balanced',
        'svc=user:com.example.backup|active',
        'proc=22.4|3.1|Xcode',
        'proc=9.8|1.9|Safari',
        'proc=4.2|0.6|WindowServer',
        'proc=1.4|0.4|Music',
        'caps=$_macCaps',
      ];
    } else {
      final busy = (math.sin(t / 7) + 1) / 2;
      lines = [
        'os=linux',
        'host=studio',
        'distro=Ubuntu 24.04.2 LTS',
        'kernel=6.8.0-51-generic',
        'arch=x86_64',
        'desktop=GNOME (wayland)',
        'uptime=${t.toInt() % 900000}',
        'cpupct=${(0.18 + busy * 0.3).toStringAsFixed(3)}',
        'load=2.14 1.87 1.52',
        'ncpu=16',
        'mem=32768000 19661000',
        'swap=8388608 8100000',
        'disk=1000204886016 412316860416 587888025600',
        'gpu=NVIDIA GeForce RTX 4070, ${(30 + busy * 40).toInt()}, 5210, 12282, ${(54 + busy * 14).toInt()}, ${(60 + busy * 90).toInt()}',
        'cputemp=${((52 + busy * 16) * 1000).toInt()}',
        'nvmetemp=38850',
        'fan=1820',
        'fan=1795',
        'ip=192.168.1.40',
        'wifi=-48|Home',
        'net=${(t * 1900000).toInt()} ${(t * 420000).toInt()}',
        'vpn=100.101.102.103',
        'seat=user',
        'locked=no',
        'volume=0.42',
        'muted=false',
        'bright=180 255',
        'player=spotify',
        'pstatus=Playing',
        'title=Night Drive',
        'artist=The Midnight Static',
        'browser=default',
        'browser=firefox',
        'browser=chrome',
        'awake=true',
        'night=false',
        'dnd=false',
        'profile=balanced',
        'docker=jellyfin|running|Up 3 days (healthy)',
        'docker=postgres|running|Up 3 days',
        'docker=uptime-kuma|running|Up 3 days',
        'docker=nextcloud|exited|Exited (0) 2 hours ago',
        'svc=user:syncthing|active',
        'svc=system:docker|active',
        'proc=38.2|4.1|ffmpeg',
        'proc=12.5|6.3|jellyfin',
        'proc=6.1|2.2|postgres',
        'proc=3.4|1.1|gnome-shell',
        'caps=$_linuxCaps',
      ];
    }
    return '${[...lines, 'end=1'].join('\n')}\n';
  }

  static List<Map<String, dynamic>> _history(double now) {
    final hist = <Map<String, dynamic>>[];
    for (var i = 0; i < 288; i++) {
      final c = 48 + 20 * (math.sin(i / 18) + 1) / 2 + (i > 200 && i < 215 ? 25 : 0);
      final unplugged = i >= 150 && i < 200;
      final bat = i < 150 ? 100 : (unplugged ? 100 - (i - 150) : math.min(100, 50 + (i - 200)));
      final ts = now - (288 - i) * 300;
      hist.add({
        'ts': ts,
        'ts_start': ts - 240,
        'rx_bps': 0,
        'tx_bps': 0,
        'rx_b': 0,
        'tx_b': 0,
        'cpu_t': _r1(c),
        'gpu_t': _r1(c - 6),
        'wifi_dbm': (-48 - 6 * (math.sin(i / 11) + 1) - (i > 230 && i < 240 ? 18 : 0)).round(),
        'inet_ok': 20,
        'inet_fail': 0,
        'bat': bat,
        'ac': !unplugged,
        'chg': !unplugged && bat < 100,
      });
    }
    return hist;
  }

  static Map<String, dynamic> _monitor(bool mac, double now) {
    final thermal = {
      'current_temp': null,
      'peak_24h': null,
      'peak_24h_ts': null,
      'current_streak_sec': 0,
      'max_streak_24h_sec': 0,
      'max_streak_start': null,
      'max_streak_end': null,
      'total_over90_24h_sec': 0,
      'episodes_count': 0,
      'episodes': [],
    };
    final out = now - 3 * 3600;
    return {
      'daemon_running': !mac,
      'started_at': now - 86400,
      'updated_at': now,
      'primary_iface': 'wlan0',
      'thermal': {'cpu': thermal, 'gpu': thermal},
      'net': {},
      'history': mac ? [] : _history(now),
      if (!mac) ...{
        'wifi': {
          'iface': 'wlan0',
          'ssid': 'Home',
          'signal_dbm': -52,
          'link_up': true,
          'internet_up': true,
          'last_check_ts': now - 8,
          'last_ok_ts': now - 8,
          'recording_since': now - 86400,
          'worst_signal_24h': -71,
          'checks_ok_24h': 5742,
          'checks_fail_24h': 14,
          'outage_count_24h': 1,
          'downtime_24h_sec': 215,
          'longest_outage_sec': 215,
          'outages': [
            {
              'start_ts': out,
              'end_ts': out + 215,
              'duration_sec': 215,
              'kind': 'internet',
              'ssid': 'Home',
              'active': false,
            }
          ],
        },
        'battery': {
          'percent': 100,
          'status': 'Full',
          'ac': true,
          'charging': false,
          'power_w': null,
          'health_pct': 91.4,
          'cycles': 212,
          'recording_since': now - 86400,
          'min_24h': 50,
          'min_24h_ts': now - 88 * 300,
          'max_24h': 100,
          'on_battery_24h_sec': 15000,
        },
      },
    };
  }

  static String health(bool mac) {
    final now = _now();
    Map<String, dynamic> up(String n, String kind, String detail, [int? port, double? ms, bool ok = true]) =>
        {'name': n, 'kind': kind, 'port': port, 'up': ok, 'latency_ms': ms, 'detail': detail};
    Map<String, dynamic> sess(String kind, String src, String dev, int ago, [bool active = true]) => {
          'user': 'sam',
          'kind': kind,
          'source_ip': src,
          'device_name': dev,
          'start_ts': now - ago,
          'end_ts': active ? null : now - ago + 1800,
          'duration_sec': active ? ago : 1800,
          'active': active,
          'detail': '',
        };
    return jsonEncode({
      'monitor': _monitor(mac, now),
      'services': mac
          ? [
              up('SSH', 'TCP', 'Listening', 22, 1.0),
              up('Tailscale', 'app', 'connected'),
              up('backup', 'launchd', 'running'),
            ]
          : [
              up('SSH', 'TCP', 'Listening', 22, 0.4),
              up('Docker', 'systemd', 'active'),
              up('Tailscale', 'systemd', 'active'),
              up('syncthing', 'systemd', 'active'),
              up('Jellyfin', 'HTTP', 'HTTP 200', 8096, 4.2),
              up('Nextcloud', 'HTTP', 'Unreachable', 8080, null, false),
            ],
      'active_sessions': [
        sess(mac ? 'Desktop (macOS)' : 'Desktop (Wayland)', 'local', 'On this computer', 15000),
        sess('SSH', '100.101.102.104', 'laptop', 600),
      ],
      'login_history': [
        sess('SSH', '100.101.102.104', 'laptop', 7200, false),
        {
          'user': 'root',
          'kind': 'Failed SSH',
          'source_ip': '203.0.113.9',
          'device_name': '',
          'start_ts': now - 9000,
          'end_ts': now - 9000,
          'duration_sec': 0,
          'active': false,
          'detail': '',
        },
      ],
      'failed_logins_24h': mac ? 0 : 1,
      'gpu_procs': mac
          ? []
          : [
              {
                'pid': 2210,
                'name': 'ffmpeg',
                'service': 'docker:jellyfin',
                'proc_type': 'Compute',
                'vram_mb': 1320,
                'sm_pct': 41,
                'mem_pct': 12,
              }
            ],
      'cpu_procs': [
        {'pid': 2210, 'name': 'ffmpeg', 'service': 'docker:jellyfin', 'cpu_pct': 38.2, 'mem_pct': 4.1},
        {'pid': 1402, 'name': 'jellyfin', 'service': 'docker:jellyfin', 'cpu_pct': 12.5, 'mem_pct': 6.3},
        {'pid': 990, 'name': 'postgres', 'service': 'docker:postgres', 'cpu_pct': 6.1, 'mem_pct': 2.2},
      ],
      'docker_stats': mac
          ? []
          : [
              {'name': 'jellyfin', 'cpu_pct': '41.20%', 'mem_usage': '2.1GiB / 31GiB', 'net_io': '18.2GB / 1.1GB'},
              {'name': 'postgres', 'cpu_pct': '1.04%', 'mem_usage': '412MiB / 31GiB', 'net_io': '88MB / 120MB'},
            ],
      'failed_units': [],
      'reboot_required': false,
      'checked_at': now,
    });
  }

  static String network() {
    final now = _now();
    return jsonEncode({
      'monitor': _monitor(false, now),
      'snmp': {
        'tcp_in': 48213377,
        'tcp_out': 39120554,
        'tcp_retrans': 21340,
        'tcp_curr_estab': 37,
        'udp_in': 1203345,
        'udp_out': 998120,
        'udp_err': 0,
      },
      'interfaces': [
        {'name': 'wlan0', 'rx_bytes': 182334112000, 'tx_bytes': 21002331000, 'rx_errors': 0, 'tx_errors': 0, 'rx_drops': 12, 'tx_drops': 0},
        {'name': 'tailscale0', 'rx_bytes': 9120442000, 'tx_bytes': 4402118000, 'rx_errors': 0, 'tx_errors': 0, 'rx_drops': 0, 'tx_drops': 0},
        {'name': 'docker0', 'rx_bytes': 1220003000, 'tx_bytes': 880120000, 'rx_errors': 0, 'tx_errors': 0, 'rx_drops': 0, 'tx_drops': 0},
      ],
      'connections': [
        {'proto': 'tcp', 'state': 'ESTAB', 'local_addr': '192.168.1.40', 'local_port': 22, 'remote_addr': '100.101.102.104', 'remote_port': 52144, 'peer_name': 'laptop', 'process': 'sshd', 'rtt_ms': 3.1},
        {'proto': 'tcp', 'state': 'ESTAB', 'local_addr': '192.168.1.40', 'local_port': 8096, 'remote_addr': '192.168.1.31', 'remote_port': 41022, 'peer_name': 'living-room-tv', 'process': 'jellyfin', 'rtt_ms': 1.2},
        {'proto': 'tcp', 'state': 'ESTAB', 'local_addr': '192.168.1.40', 'local_port': 44120, 'remote_addr': '140.82.112.25', 'remote_port': 443, 'peer_name': 'github.com', 'process': 'syncthing', 'rtt_ms': 41.8},
        {'proto': 'tcp', 'state': 'LISTEN', 'local_addr': '0.0.0.0', 'local_port': 8096, 'remote_addr': '0.0.0.0', 'remote_port': 0, 'peer_name': '', 'process': 'jellyfin', 'rtt_ms': null},
      ],
      'tcpdump_available': false,
      'captured_at': now,
    });
  }

  static final String usb = jsonEncode({
    'connected': [
      {
        'bus': '001',
        'dev_num': '004',
        'vendor_id': '046d',
        'product_id': 'c548',
        'name': 'USB Receiver',
        'manufacturer': 'Logitech',
        'product': 'USB Receiver',
        'serial': '',
        'speed': 'USB 2.0 (480 Mbps)',
        'device_class': 'HID (Keyboard/Mouse)',
        'is_hub': false,
        'port_path': '1-2',
      },
      {
        'bus': '002',
        'dev_num': '002',
        'vendor_id': '0781',
        'product_id': '5583',
        'name': 'Ultra Fit',
        'manufacturer': 'SanDisk',
        'product': 'Ultra Fit',
        'serial': '',
        'speed': 'USB 3.0 (5 Gbps)',
        'device_class': 'Mass Storage',
        'is_hub': false,
        'port_path': '2-1',
      },
    ],
    'events_24h': [],
    'checked_at': 0,
  });

  static SshExecResult answer(String target, String script) {
    final mac = target.contains('mac');
    if (script == 'uname -s\n') {
      return SshExecResult(ok: true, out: mac ? 'Darwin\n' : 'Linux\n', err: '');
    }
    if (script == 'true\n' || script.startsWith('uname -sr')) {
      return SshExecResult(ok: true, out: mac ? 'Darwin 24.4.0\nMacBook Air\n' : 'Linux 6.8.0\nstudio\n', err: '');
    }
    if (script.contains("\nhd 'status'\n")) {
      return SshExecResult(ok: true, out: status(mac), err: '');
    }
    if (script.contains('Hostdeck health check')) {
      return SshExecResult(ok: true, out: health(mac), err: '');
    }
    if (script.contains('Hostdeck USB view') || script.contains('CLASS_MAP')) {
      return SshExecResult(ok: true, out: usb, err: '');
    }
    if (script.contains('tcpdump_available')) {
      return SshExecResult(ok: true, out: network(), err: '');
    }
    if (script.contains('\nhd ')) {
      return const SshExecResult(ok: true, out: '', err: '');
    }
    return const SshExecResult(ok: false, out: '', err: 'Not available in the demo.', code: 1);
  }
}
