import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostdeck/deck_controller.dart';
import 'package:hostdeck/demo.dart';
import 'package:hostdeck/main.dart';
import 'package:hostdeck/models.dart';
import 'package:hostdeck/ssh.dart';

void main() {
  test('ParsedTarget validates user@host and optional port', () {
    final t1 = ParsedTarget.parse('sam@192.168.1.40');
    expect(t1?.user, 'sam');
    expect(t1?.host, '192.168.1.40');
    expect(t1?.port, 22);

    final t2 = ParsedTarget.parse('deploy@box.example.com:2222');
    expect(t2?.user, 'deploy');
    expect(t2?.host, 'box.example.com');
    expect(t2?.port, 2222);

    final t3 = ParsedTarget.parse('root@[fd7a:115c:a1e0::1]:2200');
    expect(t3?.host, 'fd7a:115c:a1e0::1');
    expect(t3?.port, 2200);

    expect(ParsedTarget.isDemo('demo-linux'), isTrue);
    expect(ParsedTarget.problem('demo-mac'), isNull);
    expect(ParsedTarget.problem('local'), contains('user@address'));
    expect(ParsedTarget.problem('192.168.1.40'), contains('user@192.168.1.40'));
  });

  test('AgentScripts quotes arguments and embeds Linux and macOS agents', () {
    expect(shq("a'b"), r"'a'\''b'");
    const h = HostConfig(
      id: '1',
      name: 'Studio',
      target: 'sam@192.168.1.40',
      services: ['user:syncthing'],
      checks: [HealthCheck(name: 'Web', url: 'http://127.0.0.1:8080')],
    );
    final ctl = AgentScripts.control(h, 'linux', ['open', "https://example.com/a'b", 'firefox', '1']);
    expect(ctl, contains("export HOSTDECK_SERVICES='user:syncthing'"));
    expect(ctl, contains("hd 'open' 'https://example.com/a'\\''b' 'firefox' '1'"));
    expect(AgentScripts.view(h, 'linux', 'health'), contains("python3 - <<'HOSTDECK_EOF'"));
    expect(AgentScripts.view(h, 'macos', 'health'), contains('osascript -l JavaScript'));
    expect(AgentScripts.view(h, 'macos', 'network'), isNull);
  });

  test('parseStatus parses metrics, deltas, containers, and capabilities', () {
    final st = HostState();
    parseStatus('cpu=1000 800\nnet=10000 5000\nend=1\n', st, nowSec: 100);
    final s = parseStatus(
      'os=linux\nhost=studio\ncpu=1200 850\nmem=32768000 16384000\n'
      'gpu=NVIDIA GeForce RTX 4070, 50, 4096, 12288, 62, 115\n'
      'cputemp=58000\nfan=1800\nbat=85 Discharging\nvolume=0.5\nlocked=yes\n'
      'net=14000 7000\nwifi=-51|Home\n'
      'docker=postgres|running|Up 2 days\ndocker=app|exited|Exited\n'
      'svc=user:syncthing|active\nproc=12.5|3.2|ffmpeg\n'
      'caps=lock unlock volume docker\nend=1\n',
      st,
      nowSec: 102,
    );
    expect(s.cpu, closeTo(0.75, 0.001));
    expect(s.rx, closeTo(2000, 0.01));
    expect(s.tx, closeTo(1000, 0.01));
    expect(s.gpu?.name, 'RTX 4070');
    expect(s.gpu?.util, closeTo(0.5, 0.001));
    expect(s.cpuTemp, 58.0);
    expect(s.battery, 85);
    expect(s.locked, isTrue);
    expect(s.wifiSsid, 'Home');
    expect(s.containers.map((c) => c.name).toList(), ['app', 'postgres']);
    expect(s.services.single.displayName, 'syncthing');
    expect(s.can('docker'), isTrue);
  });

  test('SshKeyStore generates Ed25519 keys, round-trips PEM, and enforces TOFU', () async {
    final store = SshKeyStore();
    await store.init(inMemoryOnly: true);
    expect(store.publicKeyLine, startsWith('ssh-ed25519 '));
    expect(store.publicKeyLine, endsWith(' hostdeck'));
    expect(store.fingerprint, startsWith('SHA256:'));

    final exportedPem = store.keyPairs.first.toPem();
    final originalPub = store.publicKeyLine;

    await store.regenerate(save: false);
    expect(store.publicKeyLine, isNot(equals(originalPub)));

    await store.importPem(exportedPem, save: false);
    expect(store.publicKeyLine, equals(originalPub));

    final fp1 = Uint8List.fromList(List.generate(32, (i) => i));
    final fp2 = Uint8List.fromList(List.generate(32, (i) => 255 - i));
    expect(store.verifyOrTrust('192.168.1.40:22', 'ssh-ed25519', fp1), isTrue);
    expect(store.verifyOrTrust('192.168.1.40:22', 'ssh-ed25519', fp1), isTrue);
    expect(store.verifyOrTrust('192.168.1.40:22', 'ssh-ed25519', fp2), isFalse);
    await store.forgetHost('192.168.1.40:22');
    expect(store.verifyOrTrust('192.168.1.40:22', 'ssh-ed25519', fp2), isTrue);
  });

  test('resolveLink handles URLs, bare domains, and search queries', () {
    expect(resolveLink('https://openvibes.github.io'), 'https://openvibes.github.io');
    expect(resolveLink('github.com/OpenVibes'), 'https://github.com/OpenVibes');
    expect(resolveLink('lofi beats'), 'https://www.youtube.com/results?search_query=lofi%20beats');
  });

  testWidgets('Welcome screen renders and demo hosts load Control and Health tabs', (tester) async {
    final deck = DeckController(keyStore: SshKeyStore());
    await deck.init(inMemoryOnly: true);
    addTearDown(deck.dispose);

    await tester.pumpWidget(HostdeckApp(deck: deck));
    expect(find.text('Add your first host'), findsOneWidget);
    expect(find.text('Try demo hosts'), findsOneWidget);

    // Populate demo status directly without starting the 3s periodic timer in widget test.
    deck.hosts = const [
      HostConfig(id: 'demo-linux', name: 'Studio (Demo)', target: 'demo-linux'),
    ];
    deck.selectedId = 'demo-linux';
    deck.status = parseStatus(DemoHosts.status(false), HostState());
    deck.online = true;
    deck.loaded = true;
    await deck.poll();
    deck.setPaused(true);
    await tester.pumpAndSettle();

    expect(find.text('Studio (Demo)'), findsWidgets);
    expect(find.text('CPU'), findsOneWidget);
    expect(find.text('Health'), findsOneWidget);

    await tester.tap(find.text('Health'));
    await tester.pumpAndSettle();
    expect(find.text('TEMPERATURES'), findsOneWidget);
    expect(find.text('BATTERY'), findsOneWidget);
  });
}
