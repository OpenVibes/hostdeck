import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../deck_controller.dart';
import '../models.dart';
import '../ssh.dart';
import '../ui.dart';

Future<void> openHostEditor(BuildContext context, DeckController deck, [HostConfig? existing]) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _HostEditorSheet(deck: deck, existing: existing),
  );
}

Future<void> openSshKeysSheet(BuildContext context, DeckController deck) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _SshKeysSheet(deck: deck),
  );
}

class _HostEditorSheet extends StatefulWidget {
  final DeckController deck;
  final HostConfig? existing;

  const _HostEditorSheet({required this.deck, this.existing});

  @override
  State<_HostEditorSheet> createState() => _HostEditorSheetState();
}

class _HostEditorSheetState extends State<_HostEditorSheet> {
  late final TextEditingController _name;
  late final TextEditingController _target;
  late final TextEditingController _services;
  late final TextEditingController _checks;
  bool _testing = false;
  bool? _testOk;
  String _testMsg = 'Connects directly over SSH with this app\'s key (no passwords).';

  @override
  void initState() {
    super.initState();
    final h = widget.existing;
    _name = TextEditingController(text: h?.name ?? '');
    _target = TextEditingController(text: h?.target ?? '');
    _services = TextEditingController(text: (h?.services ?? const []).join(' '));
    _checks = TextEditingController(
      text: (h?.checks ?? const []).map((c) => '${c.name} = ${c.url}').join('\n'),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _services.dispose();
    _checks.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testOk = null;
      _testMsg = 'Testing SSH connection…';
    });
    final (ok, msg) = await widget.deck.testTarget(_target.text);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = ok;
      _testMsg = msg;
    });
  }

  Future<void> _save() async {
    final target = _target.text.trim();
    final name = _name.text.trim().isEmpty ? target : _name.text.trim();
    final services = _services.text
        .split(RegExp(r'[\s,]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final checks = _checks.text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .map((l) {
          final eq = l.indexOf('=');
          if (eq > 0) {
            return HealthCheck(
              name: l.substring(0, eq).trim(),
              url: l.substring(eq + 1).trim(),
            );
          }
          return HealthCheck(name: l, url: l);
        })
        .where((c) => c.url.isNotEmpty)
        .toList();

    final host = HostConfig(
      id: widget.existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      target: target,
      services: services,
      checks: checks,
    );
    final err = await widget.deck.saveHost(host, isNew: widget.existing == null);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _testOk = false;
        _testMsg = err;
      });
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final existing = widget.existing;
    final pubKey = widget.deck.keys.publicKeyLine;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    existing != null ? 'Edit ${existing.name}' : 'Add a host',
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: pubKey));
                    showToast(context, 'Copied SSH public key.');
                  },
                  icon: const Icon(Icons.key_rounded, size: 16, color: C.cyan),
                  label: const Text('Copy SSH key', style: TextStyle(color: C.cyan, fontSize: 13)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text('Name', style: TextStyle(color: C.muted, fontSize: 12.5)),
            const SizedBox(height: 5),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(hintText: 'Office PC'),
            ),
            const SizedBox(height: 12),
            const Text('SSH host', style: TextStyle(color: C.muted, fontSize: 12.5)),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _target,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      hintText: 'user@100.64.0.10 or user@host:22',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _testing ? null : _test,
                  child: Text(_testing ? 'Testing…' : 'Test'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _testMsg,
              style: TextStyle(
                fontSize: 12,
                color: _testOk == true
                    ? C.lime
                    : _testOk == false
                        ? C.red
                        : C.muted,
              ),
            ),
            const SizedBox(height: 12),
            const Text('Services to show', style: TextStyle(color: C.muted, fontSize: 12.5)),
            const SizedBox(height: 5),
            TextField(
              controller: _services,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(hintText: 'user:syncthing system:docker'),
            ),
            const SizedBox(height: 4),
            const Text(
              'Linux: systemd units (user: for user units). macOS: launchd labels. Space-separated.',
              style: TextStyle(color: C.muted, fontSize: 11.5),
            ),
            const SizedBox(height: 12),
            const Text('Health checks', style: TextStyle(color: C.muted, fontSize: 12.5)),
            const SizedBox(height: 5),
            TextField(
              controller: _checks,
              maxLines: 3,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
              decoration: const InputDecoration(
                hintText: 'Photos = http://127.0.0.1:2283/api/server/ping',
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'One per line (Name = URL), checked from the host: http(s)://, tcp://host:port, systemd://, systemd-user://, launchd://.',
              style: TextStyle(color: C.muted, fontSize: 11.5),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                if (existing != null)
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: C.red),
                    onPressed: () async {
                      if (await confirmAction(
                        context,
                        title: 'Remove ${existing.name}?',
                        message:
                            'It is only removed from Hostdeck. Nothing changes on the remote machine.',
                        confirmLabel: 'Remove',
                      )) {
                        await widget.deck.removeHost(existing.id);
                        if (context.mounted) Navigator.pop(context);
                      }
                    },
                    child: const Text('Remove'),
                  ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel', style: TextStyle(color: C.muted)),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _save, child: const Text('Save')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SshKeysSheet extends StatefulWidget {
  final DeckController deck;

  const _SshKeysSheet({required this.deck});

  @override
  State<_SshKeysSheet> createState() => _SshKeysSheetState();
}

class _SshKeysSheetState extends State<_SshKeysSheet> {
  bool _importing = false;
  final _pemCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  String? _importErr;

  @override
  void dispose() {
    _pemCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _doImport() async {
    try {
      await widget.deck.keys.importPem(
        _pemCtrl.text,
        passphrase: _passCtrl.text.isEmpty ? null : _passCtrl.text,
      );
      widget.deck.onKeysChanged();
      if (!mounted) return;
      setState(() {
        _importing = false;
        _importErr = null;
        _pemCtrl.clear();
        _passCtrl.clear();
      });
      showToast(context, 'Imported SSH private key.');
    } on PassphraseRequiredException {
      setState(() => _importErr = 'This key is encrypted — enter its passphrase below.');
    } catch (e) {
      setState(() => _importErr = e.toString().replaceFirst(RegExp(r'^[A-Za-z0-9_]+:\s*'), ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final keys = widget.deck.keys;
    final pub = keys.publicKeyLine;
    final installCmd =
        "mkdir -p ~/.ssh && chmod 700 ~/.ssh && echo ${shq(pub)} >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys";
    final known = keys.knownHosts;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'SSH Key & Trusted Hosts',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, color: C.muted),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Hostdeck keeps an SSH key in your device\'s secure storage (iOS Keychain / Android Keystore). Add its public key to ~/.ssh/authorized_keys on each Linux or Mac machine you want to control.',
              style: TextStyle(color: C.muted, fontSize: 13, height: 1.38),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: C.input,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: C.line2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PillBadge(keys.keyType, color: C.cyan),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          keys.fingerprint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: C.muted,
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    pub,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: C.text),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: pub));
                    showToast(context, 'Public key copied.');
                  },
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: const Text('Copy public key'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: installCmd));
                    showToast(context, 'Copied authorized_keys install command.');
                  },
                  icon: const Icon(Icons.terminal_rounded, size: 17),
                  label: const Text('Copy setup command'),
                ),
                OutlinedButton(
                  onPressed: () => setState(() {
                    _importing = !_importing;
                    _importErr = null;
                  }),
                  child: Text(_importing ? 'Cancel import' : 'Import private key'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    if (await confirmAction(
                      context,
                      title: 'Generate a new Ed25519 key?',
                      message:
                          'Replaces the current key in this app. You will need to add the new public key to your hosts\' authorized_keys.',
                      confirmLabel: 'Generate new key',
                    )) {
                      await keys.regenerate();
                      widget.deck.onKeysChanged();
                      if (!context.mounted) return;
                      setState(() {});
                      showToast(context, 'Generated new Ed25519 key.');
                    }
                  },
                  child: const Text('New key…'),
                ),
              ],
            ),

            if (_importing) ...[
              const SizedBox(height: 14),
              const Text(
                'Paste OpenSSH / RSA / ECDSA private key',
                style: TextStyle(color: C.muted, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _pemCtrl,
                maxLines: 5,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                decoration: const InputDecoration(
                  hintText: '-----BEGIN OPENSSH PRIVATE KEY-----\n…',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _passCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  hintText: 'Passphrase (leave blank if unencrypted)',
                ),
              ),
              if (_importErr != null) ...[
                const SizedBox(height: 6),
                Text(_importErr!, style: const TextStyle(color: C.red, fontSize: 12.5)),
              ],
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: _doImport, child: const Text('Use this key')),
              ),
            ],

            if (known.isNotEmpty) ...[
              const SizedBox(height: 18),
              const Text(
                'TRUSTED HOSTS (TOFU)',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                  color: C.muted,
                ),
              ),
              const SizedBox(height: 8),
              for (final k in known)
                Container(
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0x0DFFFFFF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${k.hostPort} · ${k.type}',
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                            Text(
                              k.displayFingerprint,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: C.muted,
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          await keys.forgetHost(k.hostPort);
                          if (mounted) setState(() {});
                        },
                        child: const Text('Forget', style: TextStyle(color: C.red, fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
