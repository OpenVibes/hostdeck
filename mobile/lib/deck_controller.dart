import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'ssh.dart';

class DeckController extends ChangeNotifier {
  static const _cfgKey = 'hostdeck_hosts_v1';
  static const _browserKey = 'hostdeck_browser';
  static const _unlockKey = 'hostdeck_unlock_first';

  final SshKeyStore keys;
  late final SshPool ssh;
  SharedPreferences? _prefs;

  List<HostConfig> hosts = [];
  String? selectedId;
  final Map<String, HostState> _states = {};
  final Map<String, bool> reach = {};

  HostStatus? status;
  bool online = false;
  bool loaded = false;
  String error = '';

  String tab = 'control';
  final Map<String, Map<String, dynamic>> views = {};
  String viewErr = '';
  bool viewLoading = false;

  int busy = 0;
  DateTime holdSliderUntil = DateTime.fromMillisecondsSinceEpoch(0);
  String browser = 'default';
  bool unlockFirst = true;

  Timer? _pollTimer;
  Timer? _pingTimer;
  int _pollSeq = 0;
  int _tick = 0;
  bool _paused = false;

  DeckController({SshKeyStore? keyStore})
      : keys = keyStore ?? SshKeyStore(secure: const FlutterSecureStorage()) {
    ssh = SshPool(keys);
  }

  HostConfig? get current {
    if (hosts.isEmpty) return null;
    for (final h in hosts) {
      if (h.id == selectedId) return h;
    }
    return hosts.first;
  }

  String? get currentOs {
    final h = current;
    return h == null ? null : _states[h.id]?.os;
  }

  List<(String, String)> get availableTabs {
    final os = currentOs;
    return [
      ('control', 'Control'),
      if (os == 'linux' || os == 'macos') ('health', 'Health'),
      if (os == 'linux') ('network', 'Network'),
      if (os == 'linux' || os == 'macos') ('usb', 'USB'),
    ];
  }

  Future<void> init({SharedPreferences? prefs, bool inMemoryOnly = false}) async {
    _prefs = prefs ?? (inMemoryOnly ? null : await SharedPreferences.getInstance());
    await keys.init(prefs: _prefs, inMemoryOnly: inMemoryOnly);

    browser = _prefs?.getString(_browserKey) ?? 'default';
    unlockFirst = (_prefs?.getString(_unlockKey) ?? '1') != '0';

    final raw = _prefs?.getString(_cfgKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final list = decoded['hosts'];
          if (list is List) {
            hosts = list.map(HostConfig.fromJson).whereType<HostConfig>().toList();
          }
          final sel = decoded['selected']?.toString();
          selectedId = hosts.any((h) => h.id == sel) ? sel : (hosts.isEmpty ? null : hosts.first.id);
        }
      } catch (_) {}
    }

    notifyListeners();
    if (current != null && !inMemoryOnly) {
      unawaited(poll());
      unawaited(pingOthers());
      _pingTimer = Timer.periodic(const Duration(seconds: 30), (_) => pingOthers());
    }
  }

  Future<void> _saveHosts() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setString(
      _cfgKey,
      jsonEncode({
        'hosts': hosts.map((h) => h.toJson()).toList(),
        'selected': selectedId,
      }),
    );
  }

  void setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    if (paused) {
      _pollTimer?.cancel();
      ssh.closeAll();
    } else if (current != null) {
      unawaited(poll());
    }
  }

  void selectHost(String id) {
    if (selectedId == id) return;
    selectedId = id;
    status = null;
    online = false;
    loaded = false;
    error = '';
    tab = 'control';
    views.clear();
    viewErr = '';
    unawaited(_saveHosts());
    notifyListeners();
    unawaited(poll());
  }

  void selectTab(String newTab) {
    if (tab == newTab) return;
    tab = newTab;
    viewErr = '';
    notifyListeners();
    if (newTab != 'control') {
      unawaited(loadView(force: false));
    }
  }

  void setBrowser(String b) {
    browser = b;
    _prefs?.setString(_browserKey, b);
    notifyListeners();
  }

  void setUnlockFirst(bool v) {
    unlockFirst = v;
    _prefs?.setString(_unlockKey, v ? '1' : '0');
    notifyListeners();
  }

  void holdSliders() {
    holdSliderUntil = DateTime.now().add(const Duration(seconds: 3));
  }

  bool get slidersHeld => DateTime.now().isBefore(holdSliderUntil);

  HostState _stateFor(String id) => _states.putIfAbsent(id, HostState.new);

  Future<(String?, String)> _detectOs(HostConfig h, HostState st) async {
    if (st.os != null) return (st.os, '');
    final r = await ssh.run(h.target, 'uname -s\n', timeout: const Duration(seconds: 10));
    if (!r.ok) {
      if (r.err.contains('bash') || r.err.contains('not recognized')) {
        return (null, '${h.name} has no bash. Hostdeck supports Linux and macOS hosts.');
      }
      return (null, r.err.isEmpty ? 'No answer from ${h.target}.' : r.err);
    }
    final kernel = r.out.trim();
    st.os = switch (kernel) {
      'Linux' => 'linux',
      'Darwin' => 'macos',
      _ => null,
    };
    if (st.os == null) {
      return (
        null,
        '${h.name} runs ${kernel.isEmpty ? "an unknown system" : kernel}. Hostdeck supports Linux and macOS hosts.',
      );
    }
    return (st.os, '');
  }

  Future<void> poll() async {
    _pollTimer?.cancel();
    if (_paused) return;
    final h = current;
    if (h == null) return;
    final seq = ++_pollSeq;
    final st = _stateFor(h.id);

    final (osName, detectErr) = await _detectOs(h, st);
    if (seq != _pollSeq || current?.id != h.id) return;

    if (osName == null) {
      online = false;
      error = detectErr;
    } else {
      final r = await ssh.run(
        h.target,
        AgentScripts.control(h, osName, const ['status']),
        timeout: const Duration(seconds: 12),
      );
      if (seq != _pollSeq || current?.id != h.id) return;
      if (!r.ok || !r.out.contains('end=1')) {
        st.prevCpu = null;
        online = false;
        error = r.err.isEmpty ? 'No answer from ${h.target}.' : r.err;
      } else {
        status = parseStatus(r.out, st);
        online = true;
        loaded = true;
        error = '';
        if (status!.browsers.isNotEmpty && !status!.browsers.contains(browser)) {
          browser = status!.browsers.first;
        }
      }
    }

    if (tab != 'control' && (++_tick % 3 == 0)) {
      unawaited(loadView(force: true));
    }
    notifyListeners();
    if (!_paused) {
      _pollTimer = Timer(const Duration(seconds: 3), poll);
    }
  }

  Future<void> pingOthers() async {
    if (_paused) return;
    final sel = current?.id;
    for (final h in List<HostConfig>.from(hosts)) {
      if (h.id == sel) continue;
      final r = await ssh.run(h.target, 'true\n', timeout: const Duration(seconds: 8));
      reach[h.id] = r.ok;
    }
    notifyListeners();
  }

  Future<void> loadView({bool force = false}) async {
    final h = current;
    final name = tab;
    if (h == null || name == 'control' || viewLoading || (!force && views.containsKey(name))) {
      return;
    }
    viewLoading = true;
    viewErr = '';
    notifyListeners();

    final st = _stateFor(h.id);
    final (osName, detectErr) = await _detectOs(h, st);
    if (current?.id != h.id) {
      viewLoading = false;
      return;
    }
    if (osName == null) {
      viewLoading = false;
      viewErr = detectErr;
      notifyListeners();
      return;
    }
    final script = AgentScripts.view(h, osName, name);
    if (script == null) {
      viewLoading = false;
      viewErr = "That view isn't available on this host.";
      notifyListeners();
      return;
    }
    final r = await ssh.run(h.target, script, timeout: const Duration(seconds: 25));
    viewLoading = false;
    if (current?.id != h.id) return;

    if (!r.ok) {
      var err = r.err;
      if (err.contains('python3') && err.contains('not found')) {
        err = 'This view needs python3 on ${h.name}.';
      }
      viewErr = err.isEmpty ? 'The view failed.' : err;
    } else {
      try {
        final decoded = jsonDecode(r.out);
        if (decoded is Map<String, dynamic>) {
          views[name] = decoded;
        } else {
          viewErr = "The host sent data that isn't a JSON object.";
        }
      } catch (_) {
        viewErr = "The host sent data that isn't JSON.";
      }
    }
    notifyListeners();
  }

  /// Runs a control action on the current host and returns null on success or an error string.
  Future<String?> act(List<String> command) async {
    final h = current;
    if (h == null || command.isEmpty) return 'No host selected.';
    final maxArgs = AgentScripts.commands[command.first];
    if (maxArgs == null || command.length - 1 > maxArgs) {
      return "That action isn't allowed.";
    }
    busy++;
    notifyListeners();

    final st = _stateFor(h.id);
    final (osName, detectErr) = await _detectOs(h, st);
    if (osName == null) {
      busy--;
      notifyListeners();
      return detectErr;
    }

    final secs = command.first == 'login'
        ? 120
        : (command.first == 'docker' || command.first == 'service' ? 60 : 20);
    final r = await ssh.run(
      h.target,
      AgentScripts.control(h, osName, command),
      timeout: Duration(seconds: secs),
    );
    busy--;
    unawaited(poll());
    notifyListeners();
    return r.ok ? null : (r.err.isEmpty ? 'Command failed.' : r.err);
  }

  Future<(bool, String)> testTarget(String rawTarget) async {
    final t = rawTarget.trim();
    final problem = ParsedTarget.problem(t);
    if (problem != null) return (false, problem);
    final r = await ssh.run(t, 'uname -sr; hostname\n', timeout: const Duration(seconds: 12));
    if (!r.ok) return (false, r.err.isEmpty ? 'Failed to connect.' : r.err);
    final summary = r.out
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join(' · ');
    return (true, 'Connected: $summary');
  }

  Future<String?> saveHost(HostConfig host, {required bool isNew}) async {
    final problem = ParsedTarget.problem(host.target);
    if (problem != null) return problem;
    if (isNew) {
      hosts = [...hosts, host];
    } else {
      hosts = hosts.map((x) => x.id == host.id ? host : x).toList();
    }
    _states.remove(host.id);
    await _saveHosts();
    if (isNew || selectedId == host.id) {
      selectedId = null;
      selectHost(host.id);
    } else {
      notifyListeners();
    }
    return null;
  }

  Future<void> removeHost(String id) async {
    hosts = hosts.where((x) => x.id != id).toList();
    _states.remove(id);
    reach.remove(id);
    if (selectedId == id) {
      selectedId = hosts.isEmpty ? null : hosts.first.id;
      status = null;
      online = false;
      loaded = false;
      error = '';
      tab = 'control';
      views.clear();
      viewErr = '';
    }
    await _saveHosts();
    notifyListeners();
    if (current != null) unawaited(poll());
  }

  Future<void> addDemoHosts() async {
    final existingTargets = hosts.map((h) => h.target).toSet();
    final additions = <HostConfig>[
      if (!existingTargets.contains('demo-linux'))
        const HostConfig(
          id: 'demo-linux',
          name: 'Studio (Demo)',
          target: 'demo-linux',
          services: ['user:syncthing', 'system:docker'],
        ),
      if (!existingTargets.contains('demo-mac'))
        const HostConfig(
          id: 'demo-mac',
          name: 'MacBook Air (Demo)',
          target: 'demo-mac',
          services: ['user:com.example.backup'],
        ),
    ];
    if (additions.isEmpty) return;
    hosts = [...hosts, ...additions];
    await _saveHosts();
    selectHost(additions.first.id);
  }

  void onKeysChanged() {
    ssh.closeAll();
    notifyListeners();
    if (current != null) unawaited(poll());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pingTimer?.cancel();
    ssh.closeAll();
    super.dispose();
  }
}

/// Resolves a typed link or search query the same way web/ui/app.js does.
String? resolveLink(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(t)) return t;
  if (!RegExp(r'\s').hasMatch(t) && t.contains('.')) return 'https://$t';
  return 'https://www.youtube.com/results?search_query=${Uri.encodeComponent(t)}';
}
