package com.openvibes.hostdeck

import com.jcraft.jsch.HostKeyRepository
import com.jcraft.jsch.KeyPair
import com.openvibes.hostdeck.protocol.DemoHosts
import com.openvibes.hostdeck.protocol.FileAgentLoader
import com.openvibes.hostdeck.protocol.HostCheck
import com.openvibes.hostdeck.protocol.HostConfig
import com.openvibes.hostdeck.protocol.HostRuntimeState
import com.openvibes.hostdeck.protocol.HostdeckProtocol
import com.openvibes.hostdeck.protocol.TargetParser
import com.openvibes.hostdeck.ssh.JschBootstrap
import com.openvibes.hostdeck.ssh.PassphraseRequiredException
import com.openvibes.hostdeck.ssh.SshKeyImportException
import com.openvibes.hostdeck.ssh.SshKeyManager
import com.openvibes.hostdeck.ssh.TofuHostKeyStore
import com.openvibes.hostdeck.ssh.TofuResult
import com.openvibes.hostdeck.storage.HostdeckStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.File

class HostdeckUnitTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private fun locateAgentDir(): File {
        val candidates = listOf(
            File("../../agent"),
            File("../agent"),
            File("agent"),
        )
        return candidates.firstOrNull { File(it, "linux/control.sh").isFile }
            ?: error("Could not locate ../agent directory from ${File(".").absolutePath}")
    }

    @Test
    fun testTargetParsing() {
        val std = TargetParser.parse("alex@192.168.1.40")
        assertNotNull(std)
        assertEquals("alex", std!!.user)
        assertEquals("192.168.1.40", std.host)
        assertEquals(22, std.port)
        assertFalse(std.isDemo)
        assertEquals("alex@192.168.1.40:22", std.poolKey)

        val customPort = TargetParser.parse("ubuntu@box.example.com:2222")
        assertNotNull(customPort)
        assertEquals("ubuntu", customPort!!.user)
        assertEquals("box.example.com", customPort.host)
        assertEquals(2222, customPort.port)
        assertEquals("ubuntu@box.example.com:2222", customPort.poolKey)

        val ipv6 = TargetParser.parse("admin@[fd00::1234]:2200")
        assertNotNull(ipv6)
        assertEquals("admin", ipv6!!.user)
        assertEquals("fd00::1234", ipv6.host)
        assertEquals(2200, ipv6.port)
        assertEquals("[fd00::1234]:2200", ipv6.hostPortKey)

        val demoLinux = TargetParser.parse("demo-linux")
        assertNotNull(demoLinux)
        assertTrue(demoLinux!!.isDemo)

        val demoMac = TargetParser.parse("demo-mac")
        assertNotNull(demoMac)
        assertTrue(demoMac!!.isDemo)

        // Reject invalid inputs and option-injection attempts
        assertNull(TargetParser.parse(""))
        assertNull(TargetParser.parse("   "))
        assertNull(TargetParser.parse("-oProxyCommand=evil"))
        assertNull(TargetParser.parse("user@host:0"))
        assertNull(TargetParser.parse("user@host:70000"))
        assertNull(TargetParser.parse("user@host:abc"))
        assertNull(TargetParser.parse("two@at@host"))
        assertNull(TargetParser.parse("@host"))
        assertNull(TargetParser.parse("user@"))
        assertNull(TargetParser.parse("user@host with spaces"))
    }

    @Test
    fun testShqEscapingAndResolveLink() {
        assertEquals("''", HostdeckProtocol.shq(""))
        assertEquals("'hello world'", HostdeckProtocol.shq("hello world"))
        assertEquals("'it'\\''s fine'", HostdeckProtocol.shq("it's fine"))
        assertEquals("'\$HOME `uname`'", HostdeckProtocol.shq("\$HOME `uname`"))

        assertEquals("https://example.com/a", HostdeckProtocol.resolveLink("https://example.com/a"))
        assertEquals("http://192.168.1.10:8096", HostdeckProtocol.resolveLink("http://192.168.1.10:8096"))
        assertEquals("https://news.ycombinator.com", HostdeckProtocol.resolveLink("news.ycombinator.com"))
        assertEquals(
            "https://www.youtube.com/results?search_query=lofi+hip+hop",
            HostdeckProtocol.resolveLink("lofi hip hop"),
        )
        assertNull(HostdeckProtocol.resolveLink("   "))
    }

    @Test
    fun testAgentScriptGenerationFromRealAssets() {
        val loader = FileAgentLoader(locateAgentDir())
        val host = HostConfig(
            id = "h1",
            name = "Media Box",
            target = "sam@192.168.1.40",
            services = listOf("user:syncthing", "system:docker"),
            checks = listOf(HostCheck("Jellyfin", "http://127.0.0.1:8096")),
        )

        val linuxStatus = HostdeckProtocol.buildControlScript(host, "linux", listOf("status"), loader)
        assertTrue(linuxStatus.startsWith("export HOSTDECK_SERVICES='user:syncthing system:docker'\n"))
        assertTrue(linuxStatus.contains("export HOSTDECK_CHECKS='[{\"name\":\"Jellyfin\",\"url\":\"http://127.0.0.1:8096\"")
            || linuxStatus.contains("http:\\/\\/127.0.0.1:8096"))
        assertTrue(linuxStatus.endsWith("\nhd 'status'\n"))

        val macNotify = HostdeckProtocol.buildControlScript(
            host,
            "macos",
            listOf("notify", "Build's done!", "Message from Hostdeck"),
            loader,
        )
        assertTrue(macNotify.endsWith("\nhd 'notify' 'Build'\\''s done!' 'Message from Hostdeck'\n"))

        val linuxHealth = HostdeckProtocol.buildViewScript(host, "linux", "health", loader)
        assertNotNull(linuxHealth)
        assertTrue(linuxHealth!!.contains("python3 - <<'HOSTDECK_EOF'\n"))
        assertTrue(linuxHealth.contains("Hostdeck health check"))
        assertTrue(linuxHealth.endsWith("\nHOSTDECK_EOF\n"))

        val linuxNet = HostdeckProtocol.buildViewScript(host, "linux", "network", loader)
        assertNotNull(linuxNet)
        assertTrue(linuxNet!!.contains("/proc/net/snmp"))

        val macHealth = HostdeckProtocol.buildViewScript(host, "macos", "health", loader)
        assertNotNull(macHealth)
        assertTrue(macHealth!!.contains("osascript -l JavaScript - <<'HOSTDECK_EOF'\n"))

        val macUsb = HostdeckProtocol.buildViewScript(host, "macos", "usb", loader)
        assertNotNull(macUsb)
        assertTrue(macUsb!!.contains("Hostdeck USB view"))

        // Network view is Linux-only
        assertNull(HostdeckProtocol.buildViewScript(host, "macos", "network", loader))
        assertNull(HostdeckProtocol.buildViewScript(host, "linux", "nonexistent", loader))
    }

    @Test
    fun testParseStatusMetricsDeltasContainersAndCaps() {
        val st = HostRuntimeState()

        val sample1 = """
            os=linux
            host=workstation
            distro=Ubuntu 24.04 LTS
            kernel=6.8.0-generic
            arch=x86_64
            desktop=GNOME (wayland)
            uptime=90061
            ncpu=16
            cpu=1000 800
            load=1.25 0.90 0.75
            mem=32768000 16384000
            swap=8388608 8000000
            disk=1000000000000 400000000000 600000000000
            gpu=NVIDIA GeForce RTX 4080, 65, 6144, 16384, 68, 210
            cputemp=61500
            nvmetemp=39000
            nvmetemp=43500
            fan=1450
            fan=1620
            bat=88 Charging
            ip=192.168.1.77
            vpn=100.101.102.105
            wifi=-51|Office5G
            net=1000000 500000
            seat=user
            locked=yes
            volume=0.65
            muted=false
            bright=128 256
            awake=true
            night=true
            dnd=false
            profile=performance
            player=spotify
            pstatus=Playing
            title=Solar Sailer
            artist=Daft Punk
            browser=default
            browser=firefox
            docker=zeta|running|Up 2 hours
            docker=alpha|exited|Exited (0)
            svc=user:syncthing|active
            svc=system:docker|active
            proc=42.5|8.2|blender
            caps=lock unlock volume brightness media open docker services sleep shutdown
            end=1
        """.trimIndent()

        val first = HostdeckProtocol.parseStatus(sample1, st, nowSeconds = 1000.0)
        // First sample has no prior CPU or network baseline yet
        assertNull(first.cpu)
        assertNull(first.rx)
        assertNull(first.tx)
        assertEquals("workstation", first.host)
        assertEquals(16, first.ncpu)
        assertEquals(32768000.0 * 1024.0, first.memTotal!!, 1.0)
        assertEquals("RTX 4080", first.gpu!!.name)
        assertEquals(0.65, first.gpu!!.util, 1e-6)
        assertEquals(61.5, first.cpuTemp!!, 1e-6)
        assertEquals(43.5, first.nvmeTemp!!, 1e-6) // max of two nvmetemp lines
        assertEquals(listOf(1450, 1620), first.fans)
        assertEquals(88, first.battery)
        assertEquals("Charging", first.batteryStatus)
        assertEquals("Office5G", first.wifi!!.ssid)
        assertEquals("-51", first.wifi!!.signal)
        assertTrue(first.locked)
        assertEquals(0.5, first.brightness!!, 1e-6)
        // Containers sorted alphabetically
        assertEquals(listOf("alpha", "zeta"), first.containers.map { it.name })
        assertEquals(2, first.services.size)
        assertEquals("syncthing", first.services[0].displayName)
        assertEquals("user", first.services[0].scopeLabel)
        assertEquals("docker", first.services[1].displayName)
        assertEquals("system", first.services[1].scopeLabel)
        assertTrue(first.can("docker"))
        assertTrue(first.can("unlock"))
        assertFalse(first.can("unknown-cap"))

        // Second sample 2.0 seconds later: total delta = 200, idle delta = 50 => 75% busy
        // net rx delta = 4,000,000 over 2s => 2,000,000 B/s; tx delta = 1,000,000 over 2s => 500,000 B/s
        val sample2 = """
            cpu=1200 850
            net=5000000 1500000
            caps=lock volume
            end=1
        """.trimIndent()

        val second = HostdeckProtocol.parseStatus(sample2, st, nowSeconds = 1002.0)
        assertEquals(0.75, second.cpu!!, 1e-6)
        assertEquals(2_000_000.0, second.rx!!, 1e-3)
        assertEquals(500_000.0, second.tx!!, 1e-3)
    }

    @Test
    fun testEd25519KeyGenerationAndEncryptedPemImportRoundTrip() {
        val sshDir = tempFolder.newFolder("ssh")
        val mgr = SshKeyManager(sshDir)

        // 1. First launch auto-generates an Ed25519 key
        val initial = mgr.ensureIdentity("hostdeck")
        assertTrue(initial.publicKeyLine.startsWith("ssh-ed25519 "))
        assertTrue(initial.publicKeyLine.endsWith(" hostdeck"))
        assertTrue(initial.fingerprintSha256.startsWith("SHA256:"))
        assertTrue(initial.authorizedKeysCommand.contains("authorized_keys"))

        // Subsequent ensureIdentity returns the exact same persisted key
        val reloaded = mgr.ensureIdentity("hostdeck")
        assertEquals(initial.publicKeyLine, reloaded.publicKeyLine)
        assertEquals(initial.fingerprintSha256, reloaded.fingerprintSha256)

        // 2. Generate an encrypted Ed25519 private key in memory with passphrase and import it
        val jsch = JschBootstrap.newJsch()
        val externalKp = KeyPair.genKeyPair(jsch, KeyPair.ED25519, 256)
        externalKp.publicKeyComment = "imported-key"
        val expectedInfo = SshKeyManager.buildIdentityInfo(externalKp, "imported-key")

        val encOut = ByteArrayOutputStream()
        externalKp.writeOpenSSHv1PrivateKey(encOut, "correct-horse-battery".toByteArray(Charsets.UTF_8))
        val encryptedPem = encOut.toString(Charsets.UTF_8)
        externalKp.dispose()

        // Importing without passphrase must throw PassphraseRequiredException
        try {
            mgr.importPrivateKey(encryptedPem, passphrase = null)
            fail("Expected PassphraseRequiredException for encrypted private key")
        } catch (_: PassphraseRequiredException) {
            // expected
        }

        // Importing with wrong passphrase must throw SshKeyImportException
        try {
            mgr.importPrivateKey(encryptedPem, passphrase = "wrong-password")
            fail("Expected SshKeyImportException for wrong passphrase")
        } catch (_: SshKeyImportException) {
            // expected
        }

        // Importing with correct passphrase succeeds and matches exact fingerprint & public key
        val imported = mgr.importPrivateKey(encryptedPem, passphrase = "correct-horse-battery")
        assertEquals(expectedInfo.fingerprintSha256, imported.fingerprintSha256)
        assertEquals(expectedInfo.publicKeyLine, imported.publicKeyLine)

        // Also verifies JSch identity loading succeeds cleanly
        val testJsch = JschBootstrap.newJsch()
        mgr.configureJschIdentity(testJsch)
        assertEquals(1, testJsch.identityNames.size)

        // 3. Import legacy RSA PKCS#1 private key PEM
        val rsaKp = KeyPair.genKeyPair(jsch, KeyPair.RSA, 2048)
        val rsaExpected = SshKeyManager.buildIdentityInfo(rsaKp, "hostdeck")
        val rsaOut = ByteArrayOutputStream()
        rsaKp.writePrivateKey(rsaOut)
        rsaKp.dispose()
        val rsaImported = mgr.importPrivateKey(rsaOut.toString(Charsets.UTF_8))
        assertEquals("ssh-rsa", rsaImported.keyType)
        assertEquals(rsaExpected.fingerprintSha256, rsaImported.fingerprintSha256)
    }

    @Test
    fun testTofuHostKeyVerificationAndPersistence() {
        val sshDir = tempFolder.newFolder("tofu")
        val store = TofuHostKeyStore(sshDir)

        val jsch = JschBootstrap.newJsch()
        val serverKey1 = KeyPair.genKeyPair(jsch, KeyPair.ED25519, 256)
        val blob1 = serverKey1.publicKeyBlob
        serverKey1.dispose()

        val serverKey2 = KeyPair.genKeyPair(jsch, KeyPair.ED25519, 256)
        val blob2 = serverKey2.publicKeyBlob
        serverKey2.dispose()

        // First connection trusts and pins
        val r1 = store.verifyOrTrust("192.168.1.40:22", blob1)
        assertTrue(r1 is TofuResult.Trusted && r1.firstUse)
        assertEquals("ssh-ed25519", (r1 as TofuResult.Trusted).entry.keyType)

        // Second connection with same key succeeds with firstUse = false
        val r2 = store.verifyOrTrust("192.168.1.40:22", blob1)
        assertTrue(r2 is TofuResult.Trusted && !r2.firstUse)

        // Reloading store from disk keeps the pinned host key and rejects MITM key change
        val reloadedStore = TofuHostKeyStore(sshDir)
        assertEquals(1, reloadedStore.listTrustedHosts().size)

        val mismatch = reloadedStore.verifyOrTrust("192.168.1.40:22", blob2)
        assertTrue(mismatch is TofuResult.Mismatch)

        val repo = reloadedStore.repositoryForSession("192.168.1.40:22")
        assertEquals(HostKeyRepository.OK, repo.check("192.168.1.40", blob1))
        assertEquals(HostKeyRepository.CHANGED, repo.check("192.168.1.40", blob2))
        assertNotNull(repo.lastMismatch)

        // Forgetting the host allows trusting the rotated key
        assertTrue(reloadedStore.forget("192.168.1.40:22"))
        assertTrue(reloadedStore.listTrustedHosts().isEmpty())
        val afterForget = reloadedStore.verifyOrTrust("192.168.1.40:22", blob2)
        assertTrue(afterForget is TofuResult.Trusted && afterForget.firstUse)
    }

    @Test
    fun testDemoHostsAndStorePersistence() {
        val loader = FileAgentLoader(locateAgentDir())
        val demos = DemoHosts.defaultDemoConfigs()
        assertEquals(2, demos.size)

        val storeDir = tempFolder.newFolder("store")
        val store = HostdeckStore(storeDir)
        store.saveHosts(demos, demos[0].id)
        val loaded = store.loadHosts()
        assertEquals(2, loaded.hosts.size)
        assertEquals("demo-linux", loaded.hosts[0].target)

        // Exercise demo-linux status, health, network, usb
        val linuxHost = demos[0]
        assertEquals("Linux\n", DemoHosts.answer(linuxHost.target, "uname -s\n").stdout)

        val statusOut = DemoHosts.answer(
            linuxHost.target,
            HostdeckProtocol.buildControlScript(linuxHost, "linux", listOf("status"), loader),
        )
        assertTrue(statusOut.ok && statusOut.stdout.contains("end=1"))
        val parsedStatus = HostdeckProtocol.parseStatus(statusOut.stdout, HostRuntimeState())
        assertEquals("linux", parsedStatus.os)
        assertEquals(4, parsedStatus.containers.size)
        assertTrue(parsedStatus.can("profile"))

        val healthOut = DemoHosts.answer(
            linuxHost.target,
            HostdeckProtocol.buildViewScript(linuxHost, "linux", "health", loader)!!,
        )
        assertTrue(healthOut.ok)
        val health = HostdeckProtocol.parseHealthData(healthOut.stdout)
        assertTrue(health.monitor.daemonRunning)
        assertEquals(288, health.monitor.history.size)
        assertNotNull(health.monitor.battery)
        assertEquals(1, health.failedLogins24h)

        val netOut = DemoHosts.answer(
            linuxHost.target,
            HostdeckProtocol.buildViewScript(linuxHost, "linux", "network", loader)!!,
        )
        assertTrue(netOut.ok)
        val net = HostdeckProtocol.parseNetworkData(netOut.stdout)
        assertNotNull(net.monitor.wifi)
        assertEquals(1, net.monitor.wifi!!.outageCount24h)
        assertTrue(net.interfaces.isNotEmpty())
        assertTrue(net.connections.isNotEmpty())

        val usbOut = DemoHosts.answer(
            linuxHost.target,
            HostdeckProtocol.buildViewScript(linuxHost, "linux", "usb", loader)!!,
        )
        assertTrue(usbOut.ok)
        val usb = HostdeckProtocol.parseUsbData(usbOut.stdout)
        assertEquals(2, usb.connected.size)

        // Exercise demo-mac
        val macHost = demos[1]
        assertEquals("Darwin\n", DemoHosts.answer(macHost.target, "uname -s\n").stdout)
        val macStatusOut = DemoHosts.answer(
            macHost.target,
            HostdeckProtocol.buildControlScript(macHost, "macos", listOf("status"), loader),
        )
        val macStatus = HostdeckProtocol.parseStatus(macStatusOut.stdout, HostRuntimeState())
        assertEquals("macos", macStatus.os)
        assertEquals("MacBook Air", macStatus.host)
    }
}
