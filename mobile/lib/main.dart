import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'deck_controller.dart';
import 'models.dart';
import 'screens/control_tab.dart';
import 'screens/sheets.dart';
import 'screens/views_tab.dart';
import 'ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: C.bg2,
  ));
  final deck = DeckController();
  await deck.init();
  runApp(HostdeckApp(deck: deck));
}

class HostdeckApp extends StatefulWidget {
  final DeckController deck;

  const HostdeckApp({super.key, required this.deck});

  @override
  State<HostdeckApp> createState() => _HostdeckAppState();
}

class _HostdeckAppState extends State<HostdeckApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      widget.deck.setPaused(true);
    } else if (state == AppLifecycleState.resumed) {
      widget.deck.setPaused(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hostdeck',
      debugShowCheckedModeBanner: false,
      theme: hostdeckTheme(),
      home: DeckShell(deck: widget.deck),
    );
  }
}

class DeckShell extends StatelessWidget {
  final DeckController deck;

  const DeckShell({super.key, required this.deck});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: deck,
      builder: (context, _) {
        final current = deck.current;
        if (current == null) {
          return _WelcomeScreen(deck: deck);
        }

        final tabs = deck.availableTabs;
        final tabIndex = tabs.indexWhere((t) => t.$1 == deck.tab);
        final safeIndex = tabIndex < 0 ? 0 : tabIndex;

        return Scaffold(
          backgroundColor: C.bg,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                _HostStrip(deck: deck),
                _HostHeader(deck: deck, host: current),
                if (deck.loaded && !deck.online)
                  _Banner(
                    text: 'Lost the connection. Showing the last values. ${deck.error}',
                    error: true,
                  )
                else if (deck.tab != 'control' && deck.viewErr.isNotEmpty)
                  _Banner(text: deck.viewErr, error: true),
                Expanded(
                  child: RefreshIndicator(
                    color: C.lime,
                    backgroundColor: C.panel2,
                    onRefresh: () async {
                      await deck.poll();
                      if (deck.tab != 'control') {
                        await deck.loadView(force: true);
                      }
                    },
                    child: !deck.loaded
                        ? _ConnectingOrError(deck: deck, host: current)
                        : (deck.tab == 'control'
                            ? ControlTab(deck: deck)
                            : MonitoringViewTab(deck: deck)),
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: deck.loaded && tabs.length > 1
              ? NavigationBarTheme(
                  data: NavigationBarThemeData(
                    backgroundColor: C.bg2,
                    indicatorColor: C.lime.withValues(alpha: 0.16),
                    surfaceTintColor: Colors.transparent,
                    height: 64,
                    labelTextStyle: WidgetStateProperty.resolveWith(
                      (s) => TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: s.contains(WidgetState.selected) ? C.text : C.muted,
                      ),
                    ),
                    iconTheme: WidgetStateProperty.resolveWith(
                      (s) => IconThemeData(
                        size: 22,
                        color: s.contains(WidgetState.selected) ? C.lime : C.muted,
                      ),
                    ),
                  ),
                  child: NavigationBar(
                    selectedIndex: safeIndex,
                    onDestinationSelected: (i) => deck.selectTab(tabs[i].$1),
                    destinations: [
                      for (final (key, label) in tabs)
                        NavigationDestination(
                          icon: Icon(_tabIcon(key, false)),
                          selectedIcon: Icon(_tabIcon(key, true)),
                          label: label,
                        ),
                    ],
                  ),
                )
              : null,
        );
      },
    );
  }

  static IconData _tabIcon(String key, bool selected) => switch (key) {
        'health' => selected ? Icons.monitor_heart_rounded : Icons.monitor_heart_outlined,
        'network' => selected ? Icons.lan_rounded : Icons.lan_outlined,
        'usb' => selected ? Icons.usb_rounded : Icons.usb_outlined,
        _ => selected ? Icons.tune_rounded : Icons.tune_outlined,
      };
}

class _HostStrip extends StatelessWidget {
  final DeckController deck;

  const _HostStrip({required this.deck});

  @override
  Widget build(BuildContext context) {
    final currentId = deck.current?.id;
    return Container(
      height: 50,
      decoration: const BoxDecoration(
        color: C.bg2,
        border: Border(bottom: BorderSide(color: C.line)),
      ),
      child: Row(
        children: [
          const SizedBox(width: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: Image.asset('assets/icon.png', width: 26, height: 26),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              itemCount: deck.hosts.length + 1,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (ctx, i) {
                if (i == deck.hosts.length) {
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => openHostEditor(ctx, deck),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: C.line2),
                      ),
                      alignment: Alignment.center,
                      child: const Text(
                        '+ Host',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: C.muted),
                      ),
                    ),
                  );
                }
                final h = deck.hosts[i];
                final sel = h.id == currentId;
                final bool? dot = sel
                    ? (deck.online ? true : (deck.error.isNotEmpty ? false : null))
                    : deck.reach[h.id];
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => deck.selectHost(h.id),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: BoxDecoration(
                      color: sel ? const Color(0x1EFFFFFF) : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: sel ? C.lime.withValues(alpha: 0.55) : C.line),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StatusDot(up: dot, size: 7.5),
                        const SizedBox(width: 7),
                        Text(
                          h.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                            color: sel ? C.text : C.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'SSH key & trusted hosts',
            onPressed: () => openSshKeysSheet(context, deck),
            icon: const Icon(Icons.key_rounded, size: 20, color: C.cyan),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _HostHeader extends StatelessWidget {
  final DeckController deck;
  final HostConfig host;

  const _HostHeader({required this.deck, required this.host});

  @override
  Widget build(BuildContext context) {
    final s = deck.status;
    final sub = !deck.loaded
        ? (deck.error.isNotEmpty ? 'Offline' : 'Connecting to ${host.target}…')
        : !deck.online
            ? 'Offline'
            : [
                s?.host ?? '',
                if (s != null) 'up ${fmtDur(s.uptime)}',
                s?.ip ?? '',
                if (s?.wifiSsid != null) '${s!.wifiSsid} ${s.wifiSignal ?? ''} dBm',
              ].where((x) => x.isNotEmpty).join(' · ');

    final showLockBtn = deck.online &&
        s != null &&
        (s.seat != 'user' ? s.can('login') : (s.locked ? s.can('unlock') : s.can('lock')));

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 10, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: C.line)),
      ),
      child: Row(
        children: [
          StatusDot(
            up: deck.online ? true : (deck.error.isNotEmpty ? false : null),
            size: 10,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  host.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: C.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          if (deck.busy > 0 || deck.viewLoading) ...[
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: C.lime),
            ),
            const SizedBox(width: 8),
          ],
          if (showLockBtn)
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                onPressed: () async {
                  final cmd = s.seat != 'user'
                      ? ['login']
                      : [s.locked ? 'unlock' : 'lock'];
                  final err = await deck.act(cmd);
                  if (!context.mounted) return;
                  if (err != null) {
                    showToast(context, err);
                  } else if (cmd.first == 'login') {
                    showToast(context, 'Logged in. The screen is locked.');
                  }
                },
                child: Text(
                  s.seat != 'user'
                      ? 'Log in'
                      : (s.locked ? 'Unlock' : 'Lock'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Edit host',
            onPressed: () => openHostEditor(context, deck, host),
            icon: const Icon(Icons.settings_outlined, size: 20, color: C.muted),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final String text;
  final bool error;

  const _Banner({required this.text, required this.error});

  @override
  Widget build(BuildContext context) {
    final c = error ? C.red : C.amber;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Text(text, style: const TextStyle(fontSize: 13)),
    );
  }
}

class _ConnectingOrError extends StatelessWidget {
  final DeckController deck;
  final HostConfig host;

  const _ConnectingOrError({required this.deck, required this.host});

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        if (deck.error.isEmpty)
          const DeckCard(
            child: Row(
              children: [
                SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(strokeWidth: 2, color: C.lime),
                ),
                SizedBox(width: 12),
                Text('Connecting over SSH…', style: TextStyle(color: C.muted)),
              ],
            ),
          )
        else
          DeckCard(
            title: 'Can\'t reach ${host.name}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(deck.error, style: const TextStyle(fontSize: 14, height: 1.4)),
                const SizedBox(height: 10),
                const Text(
                  'Make sure the host is awake, reachable on Wi-Fi or Tailscale, and has this app\'s SSH public key in ~/.ssh/authorized_keys.',
                  style: TextStyle(color: C.muted, fontSize: 12.5, height: 1.38),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: deck.poll,
                      child: const Text('Try again'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => openSshKeysSheet(context, deck),
                      icon: const Icon(Icons.key_rounded, size: 17, color: C.cyan),
                      label: const Text('SSH key'),
                    ),
                    OutlinedButton(
                      onPressed: () => openHostEditor(context, deck, host),
                      child: const Text('Edit host'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _WelcomeScreen extends StatelessWidget {
  final DeckController deck;

  const _WelcomeScreen({required this.deck});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(26),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(13),
                        child: Image.asset('assets/icon.png', width: 52, height: 52),
                      ),
                      const SizedBox(width: 14),
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hostdeck',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                            ),
                          ),
                          Text(
                            'Linux & Mac remote over SSH',
                            style: TextStyle(color: C.muted, fontSize: 13.5),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  const Text(
                    'Add your first host',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Control your Linux boxes and Macs straight from your phone over SSH or Tailscale. Nothing to install on the hosts, no cloud, no open ports, and keys only.',
                    style: TextStyle(color: C.muted, fontSize: 14.5, height: 1.45),
                  ),
                  const SizedBox(height: 20),
                  DeckCard(
                    title: '1 · Copy this phone\'s SSH key',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          deck.keys.publicKeyLine,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: C.cyan,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: deck.keys.publicKeyLine));
                                showToast(context, 'Copied SSH public key.');
                              },
                              icon: const Icon(Icons.copy_rounded, size: 16),
                              label: const Text('Copy public key'),
                            ),
                            OutlinedButton(
                              onPressed: () => openSshKeysSheet(context, deck),
                              child: const Text('Import existing key…'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.icon(
                        onPressed: () => openHostEditor(context, deck),
                        icon: const Icon(Icons.add_rounded, size: 19),
                        label: const Text('Add SSH host'),
                      ),
                      OutlinedButton(
                        onPressed: deck.addDemoHosts,
                        child: const Text('Try demo hosts'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
