import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../deck_controller.dart';
import '../ui.dart';

class MonitoringViewTab extends StatelessWidget {
  final DeckController deck;

  const MonitoringViewTab({super.key, required this.deck});

  @override
  Widget build(BuildContext context) {
    final tab = deck.tab;
    final data = deck.views[tab];

    if (data == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          DeckCard(
            child: Row(
              children: [
                if (deck.viewLoading) ...[
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: C.lime),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    deck.viewLoading
                        ? 'Loading $tab view…'
                        : (deck.viewErr.isNotEmpty ? deck.viewErr : 'Pull to refresh.'),
                    style: TextStyle(color: deck.viewErr.isNotEmpty ? C.red : C.muted),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
      children: switch (tab) {
        'health' => _healthCards(data, isLinux: deck.currentOs == 'linux'),
        'network' => _networkCards(data),
        'usb' => _usbCards(data),
        _ => const [],
      },
    );
  }

  List<Widget> _healthCards(Map<String, dynamic> d, {required bool isLinux}) {
    final out = <Widget>[];
    final failedLogins = (d['failed_logins_24h'] as num?)?.toInt() ?? 0;
    final failedUnits = (d['failed_units'] as List?)?.map((e) => e.toString()).toList() ?? [];
    final rebootReq = d['reboot_required'] == true;

    final alerts = <Widget>[
      if (failedLogins > 0) PillBadge('$failedLogins failed SSH logins in 24 h', color: C.red),
      if (failedUnits.isNotEmpty) PillBadge('Failed: ${failedUnits.join(', ')}', color: C.red),
      if (rebootReq) const PillBadge('Restart required for updates', color: C.amber),
    ];
    if (alerts.isNotEmpty) {
      out.add(Wrap(spacing: 8, runSpacing: 8, children: alerts));
      out.add(const SizedBox(height: 12));
    }

    final monitor = d['monitor'] is Map ? Map<String, dynamic>.from(d['monitor'] as Map) : null;
    final daemonRunning = monitor?['daemon_running'] == true;

    if (isLinux && !daemonRunning) {
      out.add(
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: C.amber.withValues(alpha: 0.09),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: C.amber.withValues(alpha: 0.30)),
          ),
          child: const Text(
            'For 24-hour temperature, battery and Wi-Fi history, install the optional monitor on this host: sh helpers/linux/install-monitor.sh (no sudo).',
            style: TextStyle(fontSize: 13, color: C.text, height: 1.35),
          ),
        ),
      );
    }

    if (daemonRunning && monitor != null) {
      final hist = _asMapList(monitor['history']);
      final thermal = _thermalCard(hist);
      if (thermal != null) {
        out.add(thermal);
        out.add(const SizedBox(height: 12));
      }
      if (monitor['battery'] is Map) {
        out.add(_batteryCard(Map<String, dynamic>.from(monitor['battery'] as Map), hist));
        out.add(const SizedBox(height: 12));
      }
    }

    // Services and checks
    final services = _asMapList(d['services']);
    final upCount = services.where((s) => s['up'] == true).length;
    out.add(
      DeckCard(
        title: 'Services and checks · $upCount of ${services.length} up',
        child: services.isEmpty
            ? const Text('No checks configured.', style: TextStyle(color: C.muted))
            : Column(
                children: [
                  for (final x in services)
                    Container(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                      decoration: BoxDecoration(
                        color: const Color(0x0DFFFFFF),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: x['up'] == true ? C.line : C.red.withValues(alpha: 0.40),
                        ),
                      ),
                      child: Row(
                        children: [
                          StatusDot(up: x['up'] == true),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${x['name'] ?? ''}${x['port'] != null ? ':${x['port']}' : ''}',
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                ),
                                Text(
                                  [
                                    (x['detail'] ?? '').toString(),
                                    if (x['latency_ms'] is num)
                                      '${(x['latency_ms'] as num).round()} ms',
                                  ].where((s) => s.isNotEmpty).join(' · '),
                                  style: const TextStyle(color: C.muted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
    out.add(const SizedBox(height: 12));

    // Active sessions & recent logins
    final active = _asMapList(d['active_sessions']);
    final history = _asMapList(d['login_history']);
    out.add(
      DeckCard(
        title: 'Who is logged in',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (active.isEmpty)
              const Text('Nobody.', style: TextStyle(color: C.muted, fontSize: 13.5))
            else
              for (final s in active)
                Container(
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0x0FFFFFFF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const StatusDot(up: true),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  (s['user'] ?? '').toString(),
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                ),
                                PillBadge((s['kind'] ?? '').toString(), color: C.lime),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_nonEmpty(s['device_name'], s['source_ip'])} · since ${fmtWhen(s['start_ts'] as num?)}',
                              style: const TextStyle(color: C.muted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        fmtDur(s['duration_sec'] as num?),
                        style: const TextStyle(color: C.muted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
            if (history.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'RECENT LOGINS',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                  color: C.muted,
                ),
              ),
              const SizedBox(height: 8),
              for (final x in history.take(15))
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  (x['user'] ?? '').toString(),
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                                if ((x['kind'] ?? '').toString().contains('Failed'))
                                  PillBadge((x['kind'] ?? '').toString(), color: C.red)
                                else
                                  Text(
                                    (x['kind'] ?? '').toString(),
                                    style: const TextStyle(color: C.muted, fontSize: 12),
                                  ),
                              ],
                            ),
                            Text(
                              '${_fromLabel(x)} · ${fmtWhen(x['start_ts'] as num?)}',
                              style: const TextStyle(color: C.muted, fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        x['active'] == true ? 'now' : fmtDur(x['duration_sec'] as num?),
                        style: const TextStyle(color: C.muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
    out.add(const SizedBox(height: 12));

    // CPU procs
    final cpuProcs = _asMapList(d['cpu_procs']);
    if (cpuProcs.isNotEmpty) {
      out.add(
        DeckCard(
          title: 'Using the CPU',
          child: Column(
            children: [
              for (final p in cpuProcs.take(10))
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (p['name'] ?? '').toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5),
                            ),
                            if ((p['service'] ?? '').toString().isNotEmpty)
                              Text(
                                p['service'].toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: C.muted, fontSize: 11.5),
                              ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 58,
                        child: Text(
                          '${((p['cpu_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 13,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 58,
                        child: Text(
                          '${((p['mem_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 13,
                            color: C.muted,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
      out.add(const SizedBox(height: 12));
    }

    // GPU procs
    final gpuProcs = _asMapList(d['gpu_procs']);
    if (gpuProcs.isNotEmpty) {
      out.add(
        DeckCard(
          title: 'Using the GPU',
          child: Column(
            children: [
              for (final p in gpuProcs)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${p['name'] ?? ''}${(p['service'] ?? '').toString().isNotEmpty ? ' · ${p['service']}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5),
                        ),
                      ),
                      Text(
                        '${((p['vram_mb'] as num?) ?? 0).round()} MB',
                        style: const TextStyle(
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
      out.add(const SizedBox(height: 12));
    }

    // Docker stats
    final dockerStats = _asMapList(d['docker_stats']);
    if (dockerStats.isNotEmpty) {
      out.add(
        DeckCard(
          title: 'Containers',
          child: Column(
            children: [
              for (final c in dockerStats)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              (c['name'] ?? '').toString(),
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                            ),
                          ),
                          Text(
                            (c['cpu_pct'] ?? '').toString(),
                            style: const TextStyle(
                              fontSize: 13,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'MEM ${c['mem_usage'] ?? ''} · NET ${c['net_io'] ?? ''}',
                        style: const TextStyle(color: C.muted, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return out;
  }

  Widget? _thermalCard(List<Map<String, dynamic>> history) {
    final cpuPts = <(double, double)>[];
    final gpuPts = <(double, double)>[];
    for (final p in history) {
      final ts = (p['ts'] as num?)?.toDouble();
      if (ts == null) continue;
      final ct = (p['cpu_t'] as num?)?.toDouble();
      final gt = (p['gpu_t'] as num?)?.toDouble();
      if (ct != null) cpuPts.add((ts, ct));
      if (gt != null) gpuPts.add((ts, gt));
    }
    if (cpuPts.length < 2) return null;
    return DeckCard(
      title: 'Temperatures',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HistoryChart(
            t0: cpuPts.first.$1,
            t1: cpuPts.last.$1,
            lo: 20,
            hi: 105,
            thresholdY: 90,
            lines: [
              ChartLine(cpuPts, C.cyan),
              if (gpuPts.length >= 2) ChartLine(gpuPts, C.lime),
            ],
          ),
          const SizedBox(height: 8),
          const Text.rich(
            TextSpan(
              style: TextStyle(color: C.muted, fontSize: 12),
              children: [
                TextSpan(text: 'Last 24 hours · '),
                TextSpan(text: 'CPU', style: TextStyle(color: C.cyan)),
                TextSpan(text: ' · '),
                TextSpan(text: 'GPU', style: TextStyle(color: C.lime)),
                TextSpan(text: ' · dashed line is 90°C'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _batteryCard(Map<String, dynamic> b, List<Map<String, dynamic>> history) {
    final charging = b['charging'] == true;
    final ac = b['ac'] == true;
    final status = (b['status'] ?? '').toString();
    final state = charging
        ? 'charging'
        : ac
            ? (status == 'Full' ? 'full, plugged in' : 'plugged in, not charging')
            : 'on battery';

    final pts = <(double, double)>[];
    final spans = <ChartSpan>[];
    for (final p in history) {
      final ts = (p['ts'] as num?)?.toDouble();
      if (ts == null) continue;
      final bat = (p['bat'] as num?)?.toDouble();
      if (bat != null) pts.add((ts, bat));
      if (p['ac'] == true) {
        final tStart = ((p['ts_start'] as num?) ?? ts).toDouble();
        spans.add(
          ChartSpan(
            tStart,
            ts + 60,
            C.lime.withValues(alpha: p['chg'] == true ? 0.20 : 0.08),
          ),
        );
      }
    }

    final healthParts = <String>[
      if (b['health_pct'] is num) '${(b['health_pct'] as num).round()}% of design capacity',
      if (b['cycles'] is num) '${b['cycles']} cycles',
    ];
    final min24 = b['min_24h'] as num?;
    final max24 = b['max_24h'] as num?;
    final onBatSec = (b['on_battery_24h_sec'] as num?) ?? 0;

    return DeckCard(
      title: 'Battery',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KvRow(label: 'Charge', value: Text('${b['percent']}% · $state')),
          KvRow(
            label: charging ? 'Charging rate' : 'Power draw',
            value: Text(
              b['power_w'] is num ? '${(b['power_w'] as num).toStringAsFixed(1)} W' : '—',
            ),
          ),
          KvRow(
            label: 'Health',
            value: Text(healthParts.isEmpty ? '—' : healthParts.join(' · ')),
          ),
          KvRow(
            label: '24 h range',
            value: Text(
              min24 != null
                  ? '$min24–$max24% · ${onBatSec > 0 ? 'on battery ${fmtDur(onBatSec)}' : 'plugged in the whole time'}'
                  : '—',
            ),
          ),
          if (pts.length >= 2) ...[
            const SizedBox(height: 10),
            HistoryChart(
              t0: ((history.first['ts_start'] as num?) ?? pts.first.$1).toDouble(),
              t1: math.max(DateTime.now().millisecondsSinceEpoch / 1000.0, pts.last.$1),
              lo: 0,
              hi: 100,
              lines: [ChartLine(pts, C.lime)],
              spans: spans,
              height: 110,
            ),
            const SizedBox(height: 6),
            const Text.rich(
              TextSpan(
                style: TextStyle(color: C.muted, fontSize: 12),
                children: [
                  TextSpan(text: 'Last 24 hours · '),
                  TextSpan(text: 'charge', style: TextStyle(color: C.lime)),
                  TextSpan(text: ' · shaded while plugged in'),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _networkCards(Map<String, dynamic> d) {
    final out = <Widget>[];
    final monitor = d['monitor'] is Map ? Map<String, dynamic>.from(d['monitor'] as Map) : null;
    if (monitor?['daemon_running'] == true) {
      out.add(_wifiCard(monitor!));
      out.add(const SizedBox(height: 12));
    }

    final snmp = d['snmp'] is Map ? Map<String, dynamic>.from(d['snmp'] as Map) : <String, dynamic>{};
    final tcpIn = (snmp['tcp_in'] as num?)?.toInt() ?? 0;
    final tcpOut = (snmp['tcp_out'] as num?)?.toInt() ?? 0;
    final retrans = (snmp['tcp_retrans'] as num?)?.toInt() ?? 0;
    final retransPct = tcpOut > 0 ? (retrans / tcpOut * 100).toStringAsFixed(2) : '0';

    out.add(
      DeckCard(
        title: 'Since boot',
        child: Column(
          children: [
            KvRow(label: 'TCP in / out', value: Text('$tcpIn / $tcpOut')),
            KvRow(label: 'TCP retransmits', value: Text('$retrans ($retransPct%)')),
            KvRow(label: 'Open TCP', value: Text('${snmp['tcp_curr_estab'] ?? 0}')),
            KvRow(
              label: 'UDP in / out',
              value: Text('${snmp['udp_in'] ?? 0} / ${snmp['udp_out'] ?? 0} (${snmp['udp_err'] ?? 0} err)'),
            ),
          ],
        ),
      ),
    );
    out.add(const SizedBox(height: 12));

    final ifaces = _asMapList(d['interfaces']);
    out.add(
      DeckCard(
        title: 'Interfaces',
        child: Column(
          children: [
            for (final i in ifaces)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        (i['name'] ?? '').toString(),
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                    ),
                    Text(
                      '↓ ${fmtBytes(i['rx_bytes'] as num?)} · ↑ ${fmtBytes(i['tx_bytes'] as num?)}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: C.muted,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    out.add(const SizedBox(height: 12));

    final conns = _asMapList(d['connections']);
    out.add(
      DeckCard(
        title: 'Connections',
        child: conns.isEmpty
            ? const Text('No active connections.', style: TextStyle(color: C.muted))
            : Column(
                children: [
                  for (final c in conns.take(40))
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_nonEmpty(c['peer_name'], c['remote_addr'])}:${c['remote_port']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13),
                                ),
                                Text(
                                  '${c['proto']} ${c['state']} · :${c['local_port']}${(c['process'] ?? '').toString().isNotEmpty ? ' · ${c['process']}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: C.muted, fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                          if (c['rtt_ms'] != null)
                            Text(
                              '${c['rtt_ms']} ms',
                              style: const TextStyle(
                                color: C.muted,
                                fontSize: 12,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
    return out;
  }

  Widget _wifiCard(Map<String, dynamic> monitor) {
    final rawW = monitor['wifi'];
    if (rawW is! Map) {
      return const DeckCard(
        title: 'Wi-Fi and internet',
        child: Text(
          "This host's monitor is an older version that doesn't record Wi-Fi. Run helpers/linux/install-monitor.sh on it again.",
          style: TextStyle(color: C.muted, fontSize: 13),
        ),
      );
    }
    final w = Map<String, dynamic>.from(rawW);
    final sig = (w['signal_dbm'] as num?)?.toDouble();
    final quality = sig == null
        ? 'no signal'
        : sig >= -55
            ? 'excellent'
            : sig >= -67
                ? 'good'
                : sig >= -75
                    ? 'fair'
                    : 'weak';
    final okChecks = (w['checks_ok_24h'] as num?)?.toInt() ?? 0;
    final failChecks = (w['checks_fail_24h'] as num?)?.toInt() ?? 0;
    final totalChecks = okChecks + failChecks;
    final outages = _asMapList(w['outages']);
    final live = outages.cast<Map<String, dynamic>?>().firstWhere(
          (o) => o?['active'] == true,
          orElse: () => null,
        );

    final history = _asMapList(monitor['history']);
    final pts = <(double, double)>[];
    for (final p in history) {
      final ts = (p['ts'] as num?)?.toDouble();
      final dbm = (p['wifi_dbm'] as num?)?.toDouble();
      if (ts != null && dbm != null) pts.add((ts, dbm));
    }
    final spans = outages.map((o) {
      final st = ((o['start_ts'] as num?) ?? 0).toDouble();
      final et = math.max(((o['end_ts'] as num?) ?? st).toDouble(), st + 240);
      final isWifi = o['kind'] == 'wifi';
      return ChartSpan(st, et, (isWifi ? C.amber : C.red).withValues(alpha: 0.28));
    }).toList();

    final outCount = (w['outage_count_24h'] as num?)?.toInt() ?? 0;

    return DeckCard(
      title: 'Wi-Fi and internet',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KvRow(
            label: 'Wi-Fi',
            value: w['link_up'] == true
                ? Text(
                    '${_nonEmpty(w['ssid'], 'Connected')}${sig != null ? ' · ${sig.round()} dBm, $quality' : ''}',
                  )
                : const Align(
                    alignment: Alignment.centerLeft,
                    child: PillBadge('Disconnected', color: C.red),
                  ),
          ),
          KvRow(
            label: 'Internet',
            value: w['internet_up'] == null
                ? const Text('Checking…')
                : Align(
                    alignment: Alignment.centerLeft,
                    child: w['internet_up'] == true
                        ? const PillBadge('Online', color: C.lime)
                        : PillBadge(
                            'Offline${live != null ? ' since ${fmtWhen(live['start_ts'] as num?)}' : ''}',
                            color: C.red,
                          ),
                  ),
          ),
          KvRow(
            label: 'Outages (24 h)',
            value: Text(
              outCount > 0
                  ? '$outCount · down ${fmtDur(w['downtime_24h_sec'] as num?)} · longest ${fmtDur(w['longest_outage_sec'] as num?)}'
                  : 'None',
            ),
          ),
          KvRow(
            label: 'Reachable',
            value: Text(
              totalChecks > 0
                  ? '${(100 * okChecks / totalChecks).toStringAsFixed(1)}% of $totalChecks checks'
                  : '—',
            ),
          ),
          if (pts.length >= 2) ...[
            const SizedBox(height: 10),
            HistoryChart(
              t0: ((history.first['ts_start'] as num?) ?? pts.first.$1).toDouble(),
              t1: math.max(DateTime.now().millisecondsSinceEpoch / 1000.0, pts.last.$1),
              lo: -95,
              hi: -25,
              lines: [ChartLine(pts, C.cyan)],
              spans: spans,
              height: 110,
            ),
            const SizedBox(height: 6),
            const Text.rich(
              TextSpan(
                style: TextStyle(color: C.muted, fontSize: 12),
                children: [
                  TextSpan(text: 'Last 24 hours · '),
                  TextSpan(text: 'signal', style: TextStyle(color: C.cyan)),
                  TextSpan(text: ' · '),
                  TextSpan(text: 'no internet', style: TextStyle(color: C.red)),
                  TextSpan(text: ' · '),
                  TextSpan(text: 'Wi-Fi dropped', style: TextStyle(color: C.amber)),
                ],
              ),
            ),
          ],
          if (outages.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final o in outages)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            o['kind'] == 'wifi' ? 'Wi-Fi dropped' : 'Wi-Fi up, no internet',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${fmtWhen(o['start_ts'] as num?)} · ${_nonEmpty(o['ssid'], '—')}',
                            style: const TextStyle(color: C.muted, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${o['active'] == true ? 'now, ' : ''}${fmtDur(o['duration_sec'] as num?)}',
                      style: const TextStyle(color: C.muted, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  List<Widget> _usbCards(Map<String, dynamic> d) {
    final devs = _asMapList(d['connected']).where((x) => x['is_hub'] != true).toList();
    final events = _asMapList(d['events_24h']);
    return [
      DeckCard(
        title: 'Connected',
        child: devs.isEmpty
            ? const Text('No USB devices.', style: TextStyle(color: C.muted))
            : Column(
                children: [
                  for (final x in devs)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (x['name'] ?? '').toString(),
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                ),
                                Text(
                                  [
                                    (x['manufacturer'] ?? '').toString(),
                                    (x['device_class'] ?? '').toString(),
                                    (x['speed'] ?? '').toString(),
                                  ].where((s) => s.isNotEmpty).join(' · '),
                                  style: const TextStyle(color: C.muted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${x['vendor_id']}:${x['product_id']}',
                            style: const TextStyle(
                              color: C.cyan,
                              fontSize: 12,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
      if (events.isNotEmpty) ...[
        const SizedBox(height: 12),
        DeckCard(
          title: 'Last 24 hours',
          child: Column(
            children: [
              for (final e in events.take(30))
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
                  child: Row(
                    children: [
                      PillBadge(
                        (e['action'] ?? '').toString(),
                        color: e['action'] == 'connected' ? C.lime : null,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          (e['name'] ?? '').toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      Text(
                        fmtWhen(e['timestamp'] as num?),
                        style: const TextStyle(color: C.muted, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    ];
  }

  static List<Map<String, dynamic>> _asMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
  }

  static String _nonEmpty(dynamic a, dynamic b) {
    final sa = (a ?? '').toString().trim();
    return sa.isNotEmpty ? sa : (b ?? '').toString().trim();
  }

  static String _fromLabel(Map<String, dynamic> x) {
    final dev = (x['device_name'] ?? '').toString().trim();
    final ip = (x['source_ip'] ?? '').toString().trim();
    if (dev.isNotEmpty && ip.isNotEmpty && dev != ip) return '$dev ($ip)';
    return dev.isNotEmpty ? dev : ip;
  }
}
