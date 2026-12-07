import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../deck_controller.dart';
import '../ui.dart';

class ControlTab extends StatefulWidget {
  final DeckController deck;

  const ControlTab({super.key, required this.deck});

  @override
  State<ControlTab> createState() => _ControlTabState();
}

class _ControlTabState extends State<ControlTab> {
  final _linkCtrl = TextEditingController();
  final _msgCtrl = TextEditingController();
  double? _volDraft;
  double? _brightDraft;

  @override
  void dispose() {
    _linkCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(String label, List<String> cmd, {String? okToast}) async {
    final err = await widget.deck.act(cmd);
    if (!mounted) return;
    if (err != null) {
      showToast(context, '$label failed: $err');
    } else if (okToast != null) {
      showToast(context, okToast);
    }
  }

  Future<void> _openLink() async {
    final url = resolveLink(_linkCtrl.text);
    if (url == null) return;
    final h = widget.deck.current;
    final s = widget.deck.status;
    if (h == null || s == null) return;
    final unlock = (widget.deck.unlockFirst && s.can('unlock')) ? '1' : '0';
    final err = await widget.deck.act(['open', url, widget.deck.browser, unlock]);
    if (!mounted) return;
    if (err != null) {
      showToast(context, 'Open link failed: $err');
    } else {
      _linkCtrl.clear();
      FocusScope.of(context).unfocus();
      showToast(context, 'Opened on ${h.name}.');
    }
  }

  Future<void> _sendNotify() async {
    final msg = _msgCtrl.text.trim();
    if (msg.isEmpty) return;
    final err = await widget.deck.act(['notify', msg, 'Message from Hostdeck']);
    if (!mounted) return;
    if (err != null) {
      showToast(context, 'Message failed: $err');
    } else {
      _msgCtrl.clear();
      FocusScope.of(context).unfocus();
      showToast(context, 'Message sent.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final deck = widget.deck;
    final h = deck.current!;
    final s = deck.status!;

    if (!deck.slidersHeld) {
      _volDraft = null;
      _brightDraft = null;
    }

    final stats = <Widget>[
      StatTile(
        label: 'CPU',
        value: fmtPct(s.cpu),
        detail: 'Load ${s.load.split(' ').first} · ${s.ncpu} threads',
        fraction: s.cpu ?? 0,
      ),
      if (s.memTotal != null && s.memTotal! > 0)
        StatTile(
          label: 'Memory',
          value: fmtBytes(s.memTotal! - (s.memAvail ?? 0)),
          detail: 'of ${fmtBytes(s.memTotal)}',
          fraction: (s.memTotal! - (s.memAvail ?? 0)) / s.memTotal!,
        ),
      if (s.diskSize != null && s.diskSize! > 0)
        StatTile(
          label: 'Storage',
          value: '${fmtBytes(s.diskAvail)} free',
          detail: '${fmtBytes(s.diskUsed)} of ${fmtBytes(s.diskSize)}',
          fraction: (s.diskUsed ?? 0) / s.diskSize!,
        ),
      if (s.gpu != null) ...[
        StatTile(
          label: 'GPU',
          value: fmtPct(s.gpu!.util),
          detail: '${s.gpu!.name}${s.gpu!.powerW != null ? ' · ${s.gpu!.powerW!.round()} W' : ''}',
          fraction: s.gpu!.util,
        ),
        StatTile(
          label: 'VRAM',
          value: fmtBytes((s.gpu!.vramUsedMb ?? 0) * 1048576),
          detail: 'of ${fmtBytes((s.gpu!.vramTotalMb ?? 0) * 1048576)}',
          fraction: (s.gpu!.vramTotalMb ?? 0) > 0
              ? (s.gpu!.vramUsedMb ?? 0) / s.gpu!.vramTotalMb!
              : 0,
        ),
      ],
      if (s.cpuTemp != null || s.gpu?.temp != null)
        StatTile(
          label: 'Temperatures',
          value: '${fmtDeg(s.cpuTemp)} CPU',
          detail: [
            if (s.gpu?.temp != null) 'GPU ${fmtDeg(s.gpu!.temp)}',
            if (s.nvmeTemp != null) 'SSD ${fmtDeg(s.nvmeTemp)}',
          ].join(' · '),
          fraction: s.cpuTemp != null ? s.cpuTemp! / 100.0 : null,
        ),
      if (s.fans.isNotEmpty)
        StatTile(
          label: 'Fans',
          value: '${s.fans.reduce(math.max)} rpm',
          detail: '${s.fans.join(' · ')} rpm',
        ),
      if (s.battery != null)
        StatTile(
          label: 'Battery',
          value: '${s.battery}%',
          detail: s.batteryStatus,
          fraction: s.battery! / 100.0,
          highIsGood: true,
        ),
      StatTile(
        label: 'Network',
        value: '↓ ${fmtSpeed(s.rx)}',
        detail: '↑ ${fmtSpeed(s.tx)}',
      ),
    ];

    final volPct = (_volDraft ?? ((s.volume ?? 0) * 100)).round().clamp(0, 100);
    final brightPct = (_brightDraft ?? ((s.brightness ?? 1) * 100)).round().clamp(1, 100);

    return Opacity(
      opacity: deck.online ? 1.0 : 0.58,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
        children: [
          LayoutBuilder(
            builder: (ctx, box) {
              final cols = box.maxWidth >= 640 ? 4 : (box.maxWidth >= 430 ? 3 : 2);
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.48,
                children: stats,
              );
            },
          ),
          const SizedBox(height: 12),

          // Sound & display
          if (s.can('volume') || s.can('brightness') || s.can('night') || s.can('dnd')) ...[
            DeckCard(
              title: 'Sound and display',
              child: Column(
                children: [
                  if (s.can('volume'))
                    Row(
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: s.muted ? 'Unmute' : 'Mute',
                          onPressed: () => _run('Mute', ['mute']),
                          icon: Icon(
                            s.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                            color: s.muted ? C.red : C.text,
                            size: 21,
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            min: 0,
                            max: 100,
                            value: volPct.toDouble(),
                            onChanged: (v) {
                              deck.holdSliders();
                              setState(() => _volDraft = v);
                            },
                            onChangeEnd: (v) {
                              deck.holdSliders();
                              _run('Volume', ['volume', '${v.round()}']);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 42,
                          child: Text(
                            '$volPct%',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              color: C.muted,
                              fontSize: 13,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (s.can('brightness') && s.brightness != null)
                    Row(
                      children: [
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 9),
                          child: Icon(Icons.wb_sunny_outlined, size: 20, color: C.muted),
                        ),
                        Expanded(
                          child: Slider(
                            min: 1,
                            max: 100,
                            value: brightPct.toDouble(),
                            onChanged: (v) {
                              deck.holdSliders();
                              setState(() => _brightDraft = v);
                            },
                            onChangeEnd: (v) {
                              deck.holdSliders();
                              _run('Brightness', ['brightness', '${v.round()}']);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 42,
                          child: Text(
                            '$brightPct%',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              color: C.muted,
                              fontSize: 13,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (s.can('night'))
                    _SwitchRow(
                      label: 'Night light',
                      value: s.night,
                      onChanged: (v) => _run('Night light', ['night', v ? 'on' : 'off']),
                    ),
                  if (s.can('dnd'))
                    _SwitchRow(
                      label: 'Do not disturb',
                      value: s.dnd,
                      onChanged: (v) => _run('Do not disturb', ['dnd', v ? 'on' : 'off']),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Open link / YouTube
          if (s.can('open')) ...[
            DeckCard(
              title: 'Open on ${h.name}',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _linkCtrl,
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => _openLink(),
                    decoration: const InputDecoration(
                      hintText: 'Paste a link, or type to search YouTube',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: C.input,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: C.line2),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: (s.browsers.isNotEmpty ? s.browsers : const ['default'])
                                      .contains(deck.browser)
                                  ? deck.browser
                                  : (s.browsers.isNotEmpty ? s.browsers.first : 'default'),
                              isExpanded: true,
                              dropdownColor: C.panel2,
                              items: (s.browsers.isNotEmpty ? s.browsers : const ['default'])
                                  .map(
                                    (b) => DropdownMenuItem(
                                      value: b,
                                      child: Text(
                                        browserNames[b] ?? b,
                                        style: const TextStyle(fontSize: 13.5),
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) deck.setBrowser(v);
                              },
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton(onPressed: _openLink, child: const Text('Open')),
                    ],
                  ),
                  if (s.can('unlock'))
                    _SwitchRow(
                      label: 'Unlock the screen first',
                      value: deck.unlockFirst,
                      onChanged: deck.setUnlockFirst,
                    ),
                  if (deck.browser != 'default')
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: C.muted,
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        ),
                        onPressed: () async {
                          final label = browserNames[deck.browser] ?? deck.browser;
                          if (await confirmAction(
                            context,
                            title: 'Quit $label?',
                            message: 'This closes every window and tab of $label on ${h.name}.',
                            confirmLabel: 'Quit',
                          )) {
                            await _run('Quit browser', ['quit-browser', deck.browser]);
                          }
                        },
                        child: Text('Quit ${browserNames[deck.browser] ?? deck.browser}…'),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Now playing
          if (s.can('media')) ...[
            DeckCard(
              title: 'Now playing',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (s.player.isNotEmpty) ...[
                    Text(
                      s.title.isEmpty ? 'Unknown title' : s.title,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [s.artist, s.player, s.pstatus].where((x) => x.isNotEmpty).join(' · '),
                      style: const TextStyle(color: C.muted, fontSize: 12.5),
                    ),
                  ] else
                    const Text('Nothing is playing.', style: TextStyle(color: C.muted)),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      OutlinedButton(
                        onPressed: s.player.isEmpty ? null : () => _run('Media', ['media', 'previous']),
                        child: const Icon(Icons.skip_previous_rounded, size: 20),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: s.player.isEmpty ? null : () => _run('Media', ['media', 'play-pause']),
                        icon: Icon(
                          s.pstatus == 'Playing' ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 20,
                        ),
                        label: Text(s.pstatus == 'Playing' ? 'Pause' : 'Play'),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: s.player.isEmpty ? null : () => _run('Media', ['media', 'next']),
                        child: const Icon(Icons.skip_next_rounded, size: 20),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Power and screen
          DeckCard(
            title: 'Power and screen',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (s.can('profile')) ...[
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: C.input,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: C.line2),
                    ),
                    child: Row(
                      children: [
                        for (final (key, label) in const [
                          ('power-saver', 'Saver'),
                          ('balanced', 'Balanced'),
                          ('performance', 'Performance'),
                        ])
                          Expanded(
                            child: GestureDetector(
                              onTap: () => _run('Power mode', ['profile', key]),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: s.profile == key ? C.panel2 : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  border: s.profile == key ? Border.all(color: C.line2) : null,
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: s.profile == key ? C.text : C.muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ] else if (s.profile.isNotEmpty) ...[
                  Text(
                    'Low Power Mode is ${s.profile == 'power-saver' ? 'on' : 'off'}.',
                    style: const TextStyle(color: C.muted, fontSize: 12.5),
                  ),
                  const SizedBox(height: 8),
                ],
                if (s.can('awake'))
                  _SwitchRow(
                    label: 'Stay awake',
                    value: s.awake,
                    onChanged: (v) => _run('Stay awake', ['awake', v ? 'on' : 'off']),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      switch (s.seat) {
                        'user' => s.locked ? 'Screen locked' : 'Screen unlocked',
                        'greeter' => 'At login screen',
                        'other' => 'Another user logged in',
                        _ => 'No desktop session',
                      },
                      style: const TextStyle(color: C.muted, fontSize: 13.5),
                    ),
                    const SizedBox(width: 4),
                    if (s.seat != 'user' && s.can('login'))
                      OutlinedButton(
                        onPressed: () =>
                            _run('Log in', ['login'], okToast: 'Logged in. The screen is locked.'),
                        child: const Text('Log in'),
                      ),
                    if (s.can('lock'))
                      OutlinedButton(
                        onPressed: () => _run('Lock', ['lock']),
                        child: const Text('Lock'),
                      ),
                    if (s.can('unlock'))
                      OutlinedButton(
                        onPressed: () => _run('Unlock', ['unlock']),
                        child: const Text('Unlock'),
                      ),
                  ],
                ),
                if (s.can('sleep') || s.can('shutdown')) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (s.can('sleep'))
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: C.red,
                            side: BorderSide(color: C.red.withValues(alpha: 0.45)),
                            backgroundColor: C.red.withValues(alpha: 0.10),
                          ),
                          onPressed: () async {
                            if (await confirmAction(
                              context,
                              title: 'Put ${h.name} to sleep?',
                              message: 'You may not be able to wake it remotely.',
                              confirmLabel: 'Sleep',
                            )) {
                              await _run('Sleep', ['sleep'], okToast: 'Sleep requested.');
                            }
                          },
                          child: const Text('Sleep…'),
                        ),
                      if (s.can('shutdown'))
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: C.red,
                            side: BorderSide(color: C.red.withValues(alpha: 0.45)),
                            backgroundColor: C.red.withValues(alpha: 0.10),
                          ),
                          onPressed: () async {
                            if (await confirmAction(
                              context,
                              title: 'Shut down ${h.name}?',
                              message:
                                  'Everything running on it stops and you cannot power it back on from here.',
                              confirmLabel: 'Shut down',
                            )) {
                              await _run('Shut down', ['shutdown'], okToast: 'Shutdown requested.');
                            }
                          },
                          child: const Text('Shut down…'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Services and containers
          if (s.can('docker') || s.services.isNotEmpty) ...[
            DeckCard(
              title: 'Services and containers',
              child: (s.services.isEmpty && s.containers.isEmpty)
                  ? const Text(
                      'No containers. Add services to watch in this host\'s settings.',
                      style: TextStyle(color: C.muted, fontSize: 13.5),
                    )
                  : Column(
                      children: [
                        for (final svc in s.services)
                          _ServiceRow(
                            up: svc.active,
                            name: svc.displayName,
                            subtitle: '${svc.isSystem ? 'system' : 'user'} service · ${svc.state}',
                            onRestart: () => _run(
                              'Restart ${svc.displayName}',
                              ['service', 'restart', svc.spec],
                              okToast: '${svc.displayName}: restarted.',
                            ),
                            onToggle: () => _run(
                              '${svc.active ? 'Stop' : 'Start'} ${svc.displayName}',
                              ['service', svc.active ? 'stop' : 'start', svc.spec],
                              okToast: '${svc.displayName}: ${svc.active ? 'stopped' : 'started'}.',
                            ),
                          ),
                        for (final c in s.containers)
                          _ServiceRow(
                            up: c.running,
                            name: c.name,
                            subtitle: c.status,
                            onRestart: () => _run(
                              'Restart ${c.name}',
                              ['docker', 'restart', c.name],
                              okToast: '${c.name}: restarted.',
                            ),
                            onToggle: () => _run(
                              '${c.running ? 'Stop' : 'Start'} ${c.name}',
                              ['docker', c.running ? 'stop' : 'start', c.name],
                              okToast: '${c.name}: ${c.running ? 'stopped' : 'started'}.',
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 12),
          ],

          // Busiest processes
          if (s.procs.isNotEmpty) ...[
            DeckCard(
              title: 'Busiest processes',
              child: Column(
                children: [
                  const Row(
                    children: [
                      Expanded(
                        child: Text('Process', style: TextStyle(color: C.muted, fontSize: 12)),
                      ),
                      SizedBox(
                        width: 64,
                        child: Text(
                          'CPU',
                          textAlign: TextAlign.right,
                          style: TextStyle(color: C.muted, fontSize: 12),
                        ),
                      ),
                      SizedBox(
                        width: 64,
                        child: Text(
                          'RAM',
                          textAlign: TextAlign.right,
                          style: TextStyle(color: C.muted, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  for (final p in s.procs)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: C.line)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5),
                            ),
                          ),
                          SizedBox(
                            width: 64,
                            child: Text(
                              '${p.cpu.toStringAsFixed(1)}%',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 13,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 64,
                            child: Text(
                              '${p.mem.toStringAsFixed(1)}%',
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
            const SizedBox(height: 12),
          ],

          // Send desktop notification
          if (s.can('notify')) ...[
            DeckCard(
              title: 'Send a message',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Shows as a notification on ${h.name}\'s screen.',
                    style: const TextStyle(color: C.muted, fontSize: 12.5),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _msgCtrl,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendNotify(),
                          decoration: const InputDecoration(hintText: 'Message'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(onPressed: _sendNotify, child: const Text('Send')),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // System summary
          DeckCard(
            title: 'System',
            child: Column(
              children: [
                for (final (k, v) in [
                  ('System', s.distro),
                  ('Kernel', [s.kernel, s.arch].where((x) => x.isNotEmpty).join(' · ')),
                  ('Desktop', s.desktop),
                  ('Address', s.ip),
                  ('Tailscale', s.vpn),
                  ('Uptime', fmtDur(s.uptime)),
                ])
                  if (v.isNotEmpty)
                    KvRow(
                      label: k,
                      value: Text(v, style: const TextStyle(fontSize: 13.5)),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchRow({required this.label, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _ServiceRow extends StatelessWidget {
  final bool up;
  final String name;
  final String subtitle;
  final VoidCallback onRestart;
  final VoidCallback onToggle;

  const _ServiceRow({
    required this.up,
    required this.name,
    required this.subtitle,
    required this.onRestart,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0x0FFFFFFF),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          StatusDot(up: up),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: C.muted, fontSize: 11.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          _MiniButton(label: 'Restart', filled: true, onTap: onRestart),
          const SizedBox(width: 6),
          _MiniButton(label: up ? 'Stop' : 'Start', filled: false, onTap: onToggle),
        ],
      ),
    );
  }
}

class _MiniButton extends StatelessWidget {
  final String label;
  final bool filled;
  final VoidCallback onTap;

  const _MiniButton({required this.label, required this.filled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: filled ? C.panel2 : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: C.line2),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
