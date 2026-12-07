import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pinenacl/ed25519.dart' as ed25519;
import 'package:shared_preferences/shared_preferences.dart';

import 'demo.dart';
import 'models.dart';

class KnownHostEntry {
  final String hostPort;
  final String type;
  final String fingerprintB64;

  const KnownHostEntry({
    required this.hostPort,
    required this.type,
    required this.fingerprintB64,
  });

  String get displayFingerprint {
    final bytes = base64.decode(fingerprintB64);
    if (bytes.length == 32) {
      return 'SHA256:${fingerprintB64.replaceAll('=', '')}';
    }
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(':');
  }

  Map<String, dynamic> toJson() => {
        'hostPort': hostPort,
        'type': type,
        'fingerprint': fingerprintB64,
      };

  static KnownHostEntry? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final hp = (raw['hostPort'] ?? '').toString();
    final t = (raw['type'] ?? '').toString();
    final fp = (raw['fingerprint'] ?? '').toString();
    if (hp.isEmpty || fp.isEmpty) return null;
    return KnownHostEntry(hostPort: hp, type: t, fingerprintB64: fp);
  }
}

/// Manages the phone's SSH key pair (stored in Keychain / Android Keystore) and TOFU known_hosts.
class SshKeyStore {
  static const _pemKey = 'hostdeck_ssh_private_key_v1';
  static const _knownHostsKey = 'hostdeck_known_hosts_v1';

  final FlutterSecureStorage? secure;
  SharedPreferences? _prefs;

  List<SSHKeyPair> _pairs = [];
  String _publicKeyLine = '';
  String _fingerprint = '';
  final Map<String, KnownHostEntry> _known = {};
  String? _lastMismatchHost;

  SshKeyStore({this.secure});

  List<SSHKeyPair> get keyPairs => _pairs;
  String get publicKeyLine => _publicKeyLine;
  String get fingerprint => _fingerprint;
  String get keyType => _pairs.isEmpty ? 'ssh-ed25519' : _pairs.first.name;
  List<KnownHostEntry> get knownHosts =>
      _known.values.toList()..sort((a, b) => a.hostPort.compareTo(b.hostPort));
  String? consumeMismatchHost() {
    final h = _lastMismatchHost;
    _lastMismatchHost = null;
    return h;
  }

  Future<void> init({SharedPreferences? prefs, bool inMemoryOnly = false}) async {
    _prefs = prefs ?? (inMemoryOnly ? null : await SharedPreferences.getInstance());
    final rawKnown = _prefs?.getString(_knownHostsKey);
    if (rawKnown != null && rawKnown.isNotEmpty) {
      try {
        final list = jsonDecode(rawKnown);
        if (list is List) {
          for (final item in list) {
            final e = KnownHostEntry.fromJson(item);
            if (e != null) _known[e.hostPort] = e;
          }
        }
      } catch (_) {}
    }

    String? pem;
    if (!inMemoryOnly && secure != null) {
      try {
        pem = await secure!.read(key: _pemKey);
      } catch (_) {}
    }
    if (pem != null && pem.isNotEmpty) {
      try {
        _setPairs(SSHKeyPair.fromPem(pem));
        return;
      } catch (_) {}
    }
    await regenerate(save: !inMemoryOnly);
  }

  /// Generates a fresh Ed25519 key pair in OpenSSH format.
  Future<void> regenerate({bool save = true}) async {
    final sk = ed25519.SigningKey.generate();
    final pair = OpenSSHEd25519KeyPair(
      Uint8List.fromList(sk.verifyKey),
      Uint8List.fromList(sk),
      'hostdeck',
    );
    _setPairs([pair]);
    if (save && secure != null) {
      await secure!.write(key: _pemKey, value: pair.toPem());
    }
  }

  /// Imports an existing OpenSSH, PKCS#1 RSA, or SEC1 EC private key (with optional passphrase).
  Future<void> importPem(String pemText, {String? passphrase, bool save = true}) async {
    final trimmed = pemText.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Paste an OpenSSH private key.');
    }
    final encrypted = SSHKeyPair.isEncryptedPem(trimmed);
    if (encrypted && (passphrase == null || passphrase.isEmpty)) {
      throw const PassphraseRequiredException();
    }
    final pairs = SSHKeyPair.fromPem(trimmed, (passphrase?.isEmpty ?? true) ? null : passphrase);
    if (pairs.isEmpty) {
      throw const FormatException('No SSH key found in that text.');
    }
    _setPairs(pairs);
    if (save && secure != null) {
      // Save the decrypted OpenSSH PEM in Keychain/Keystore so reconnects don't re-prompt.
      await secure!.write(key: _pemKey, value: pairs.first.toPem());
    }
  }

  void _setPairs(List<SSHKeyPair> pairs) {
    _pairs = pairs;
    final p = pairs.first;
    final pubBytes = p.toPublicKey().encode();
    final b64 = base64.encode(pubBytes);
    final c = p.comment;
    final comment = (c != null && c.isNotEmpty) ? c : 'hostdeck';
    _publicKeyLine = '${p.name} $b64 $comment';
    final digest = crypto.sha256.convert(pubBytes).bytes;
    _fingerprint = 'SHA256:${base64.encode(digest).replaceAll('=', '')}';
  }

  /// Trust-on-first-use host key check; rejects changed keys until explicitly forgotten.
  bool verifyOrTrust(String hostPort, String type, Uint8List fingerprintBytes) {
    final fpB64 = base64.encode(fingerprintBytes);
    final existing = _known[hostPort];
    if (existing == null) {
      _known[hostPort] = KnownHostEntry(hostPort: hostPort, type: type, fingerprintB64: fpB64);
      _persistKnown();
      return true;
    }
    if (existing.fingerprintB64 == fpB64 && existing.type == type) {
      return true;
    }
    _lastMismatchHost = hostPort;
    return false;
  }

  Future<void> forgetHost(String hostPort) async {
    _known.remove(hostPort);
    await _persistKnown();
  }

  Future<void> _persistKnown() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final encoded = jsonEncode(_known.values.map((e) => e.toJson()).toList());
    await prefs.setString(_knownHostsKey, encoded);
  }
}

class PassphraseRequiredException implements Exception {
  const PassphraseRequiredException();
}

class _PooledClient {
  final SSHClient client;
  Timer? idleTimer;
  Future<void> gate = Future.value();

  _PooledClient(this.client);
}

/// Connection-pooled SSH runner that pipes scripts to `bash -s`, just like `ssh <host> bash -s`.
class SshPool {
  final SshKeyStore keys;
  final Duration idleTimeout;
  final Map<String, _PooledClient> _pool = {};
  final Map<String, Future<SSHClient>> _connecting = {};

  SshPool(this.keys, {this.idleTimeout = const Duration(seconds: 120)});

  Future<SshExecResult> run(
    String target,
    String script, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (ParsedTarget.isDemo(target)) {
      return DemoHosts.answer(target, script);
    }
    final problem = ParsedTarget.problem(target);
    if (problem != null) {
      return SshExecResult(ok: false, out: '', err: problem, code: 255);
    }
    final parsed = ParsedTarget.parse(target)!;
    final poolKey = '${parsed.user}@${parsed.hostPort}';

    for (var attempt = 0; attempt < 2; attempt++) {
      SSHClient client;
      try {
        client = await _acquire(poolKey, parsed);
      } catch (e) {
        return SshExecResult(ok: false, out: '', err: _friendlyError(e, parsed), code: 255);
      }

      try {
        return await _execOn(poolKey, client, script, timeout);
      } on TimeoutException {
        _evict(poolKey);
        return SshExecResult(
          ok: false,
          out: '',
          err: 'Timed out after ${timeout.inSeconds} seconds.',
          code: 124,
        );
      } catch (e) {
        _evict(poolKey);
        if (attempt == 0 && _isRetryableTransportError(e)) {
          continue;
        }
        return SshExecResult(ok: false, out: '', err: _friendlyError(e, parsed), code: 255);
      }
    }
    return const SshExecResult(ok: false, out: '', err: 'Connection lost.', code: 255);
  }

  Future<SSHClient> _acquire(String poolKey, ParsedTarget parsed) async {
    final existing = _pool[poolKey];
    if (existing != null && !existing.client.isClosed) {
      _bumpIdle(poolKey, existing);
      return existing.client;
    }
    _pool.remove(poolKey)?.idleTimer?.cancel();

    final inflight = _connecting[poolKey];
    if (inflight != null) return inflight;

    final fut = _connect(poolKey, parsed);
    _connecting[poolKey] = fut;
    try {
      return await fut;
    } finally {
      _connecting.remove(poolKey);
    }
  }

  Future<SSHClient> _connect(String poolKey, ParsedTarget parsed) async {
    final socket = await SSHSocket.connect(
      parsed.host,
      parsed.port,
      timeout: const Duration(seconds: 7),
    );
    final client = SSHClient(
      socket,
      username: parsed.user,
      identities: keys.keyPairs,
      keepAliveInterval: const Duration(seconds: 15),
      onVerifyHostKey: (type, fp) => keys.verifyOrTrust(parsed.hostPort, type, fp),
    );
    try {
      await client.authenticated.timeout(const Duration(seconds: 10));
    } catch (_) {
      client.close();
      rethrow;
    }
    final entry = _PooledClient(client);
    _pool[poolKey] = entry;
    _bumpIdle(poolKey, entry);
    client.done.then((_) {
      if (_pool[poolKey]?.client == client) {
        _pool.remove(poolKey)?.idleTimer?.cancel();
      }
    }).ignore();
    return client;
  }

  Future<SshExecResult> _execOn(
    String poolKey,
    SSHClient client,
    String script,
    Duration timeout,
  ) async {
    final entry = _pool[poolKey];
    // Serialize channel execution per host gently or run directly; SSH2 supports multiplexed channels,
    // and _bumpIdle keeps the connection warm while requests are active.
    if (entry != null) _bumpIdle(poolKey, entry);

    final session = await client.execute('bash -s').timeout(timeout);
    final outChunks = BytesBuilder(copy: false);
    final errChunks = BytesBuilder(copy: false);
    final outDone = session.stdout.forEach(outChunks.add);
    final errDone = session.stderr.forEach(errChunks.add);

    session.stdin.add(Uint8List.fromList(utf8.encode(script)));
    await session.stdin.close();

    await Future.wait([session.done, outDone, errDone]).timeout(timeout);
    if (entry != null) _bumpIdle(poolKey, entry);

    final code = session.exitCode ?? 0;
    final out = utf8.decode(outChunks.takeBytes(), allowMalformed: true);
    final err = utf8.decode(errChunks.takeBytes(), allowMalformed: true).trim();
    return SshExecResult(ok: code == 0, out: out, err: err, code: code);
  }

  void _bumpIdle(String key, _PooledClient entry) {
    entry.idleTimer?.cancel();
    entry.idleTimer = Timer(idleTimeout, () => _evict(key));
  }

  void _evict(String key) {
    final e = _pool.remove(key);
    e?.idleTimer?.cancel();
    e?.client.close();
  }

  void closeAll() {
    for (final e in _pool.values) {
      e.idleTimer?.cancel();
      e.client.close();
    }
    _pool.clear();
  }

  bool _isRetryableTransportError(Object e) =>
      e is SSHChannelOpenError || e is SSHStateError || e.toString().contains('Transport is closed');

  String _friendlyError(Object e, ParsedTarget t) {
    final mismatch = keys.consumeMismatchHost();
    if (mismatch != null || e is SSHHostkeyError) {
      return 'Host key for ${t.hostPort} changed. If you reinstalled that machine, forget its old key in SSH Keys.';
    }
    if (e is SSHAuthFailError || e is SSHAuthAbortError) {
      return 'Permission denied for ${t.user}@${t.host}. Tap the key icon at the top to copy this app\'s SSH public key into ~/.ssh/authorized_keys on ${t.host}.';
    }
    if (e is TimeoutException) {
      return 'Timed out connecting to ${t.hostPort}. Check that the machine is awake and Tailscale or Wi-Fi is connected.';
    }
    final msg = e.toString();
    if (msg.contains('Connection refused')) {
      return 'Connection refused on ${t.hostPort}. Check that sshd is running and reachable (turn on Tailscale if needed).';
    }
    if (msg.contains('Network is unreachable') || msg.contains('No route to host') || msg.contains('Failed host lookup')) {
      return 'Cannot reach ${t.host}. Check Wi-Fi or turn on Tailscale.';
    }
    return msg.replaceFirst(RegExp(r'^[A-Za-z0-9_]+Exception:\s*'), '');
  }
}
