package com.openvibes.hostdeck

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.openvibes.hostdeck.protocol.AgentLoader
import com.openvibes.hostdeck.protocol.AndroidAssetAgentLoader
import com.openvibes.hostdeck.protocol.DemoHosts
import com.openvibes.hostdeck.protocol.HealthData
import com.openvibes.hostdeck.protocol.HostConfig
import com.openvibes.hostdeck.protocol.HostRuntimeState
import com.openvibes.hostdeck.protocol.HostStatus
import com.openvibes.hostdeck.protocol.HostdeckProtocol
import com.openvibes.hostdeck.protocol.NetworkData
import com.openvibes.hostdeck.protocol.TargetParser
import com.openvibes.hostdeck.protocol.UsbData
import com.openvibes.hostdeck.ssh.AndroidKeystoreProtector
import com.openvibes.hostdeck.ssh.PassphraseRequiredException
import com.openvibes.hostdeck.ssh.PlainSecretProtector
import com.openvibes.hostdeck.ssh.SecretProtector
import com.openvibes.hostdeck.ssh.SshConnectionPool
import com.openvibes.hostdeck.ssh.SshIdentityInfo
import com.openvibes.hostdeck.ssh.SshKeyManager
import com.openvibes.hostdeck.ssh.TofuHostKeyStore
import com.openvibes.hostdeck.ssh.TrustedHostKey
import com.openvibes.hostdeck.storage.HostdeckStore
import com.openvibes.hostdeck.storage.StoredPrefs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap

enum class DeckTab(val id: String, val label: String) {
    Control("control", "Control"),
    Health("health", "Health"),
    Network("network", "Network"),
    Usb("usb", "USB"),
}

class HostdeckViewModel(app: Application) : AndroidViewModel(app) {
    private val store = HostdeckStore(app.noBackupFilesDir)
    private val agentLoader: AgentLoader = AndroidAssetAgentLoader(app)
    private val secretProtector: SecretProtector = try {
        AndroidKeystoreProtector()
    } catch (_: Exception) {
        PlainSecretProtector
    }
    private val keyManager = SshKeyManager(store.sshDir, secretProtector)
    private val tofuStore = TofuHostKeyStore(store.sshDir)
    private val sshPool = SshConnectionPool(keyManager, tofuStore)

    private val runtimeStates = ConcurrentHashMap<String, HostRuntimeState>()
    private val hostPollLocks = ConcurrentHashMap<String, Mutex>()

    val hosts = mutableStateListOf<HostConfig>()
    var selectedId by mutableStateOf<String?>(null)
        private set

    val hostOs = mutableStateMapOf<String, String>()
    val reachability = mutableStateMapOf<String, Boolean>()

    var status by mutableStateOf<HostStatus?>(null)
        private set
    var online by mutableStateOf(false)
        private set
    var loaded by mutableStateOf(false)
        private set
    var error by mutableStateOf("")
        private set

    var tab by mutableStateOf(DeckTab.Control)
        private set

    var healthView by mutableStateOf<HealthData?>(null)
        private set
    var networkView by mutableStateOf<NetworkData?>(null)
        private set
    var usbView by mutableStateOf<UsbData?>(null)
        private set
    var viewError by mutableStateOf("")
        private set
    var viewLoading by mutableStateOf(false)
        private set

    var actionBusyCount by mutableIntStateOf(0)
        private set
    var pullRefreshing by mutableStateOf(false)
        private set

    var holdSliderUntilMs by mutableLongStateOf(0L)

    var selectedBrowser by mutableStateOf("default")
        private set
    var unlockFirst by mutableStateOf(true)
        private set

    // Sheets & dialogs
    var showHostEditor by mutableStateOf(false)
    var editingHost by mutableStateOf<HostConfig?>(null)
    var testInProgress by mutableStateOf(false)
        private set
    var testResultText by mutableStateOf<String?>(null)
    var testResultOk by mutableStateOf<Boolean?>(null)

    var showSshKeySheet by mutableStateOf(false)
    var sshIdentity by mutableStateOf<SshIdentityInfo?>(null)
        private set
    val trustedHosts = mutableStateListOf<TrustedHostKey>()

    private val toastChannel = Channel<String>(Channel.BUFFERED)
    val toasts = toastChannel.receiveAsFlow()

    private var pollSeq = 0
    private var pollTick = 0
    private var viewJob: Job? = null

    val currentHost: HostConfig?
        get() = hosts.firstOrNull { it.id == selectedId }

    val currentOs: String?
        get() = selectedId?.let { hostOs[it] }

    val isBusy: Boolean
        get() = actionBusyCount > 0 || viewLoading

    init {
        val saved = store.loadHosts()
        hosts.addAll(saved.hosts)
        selectedId = saved.selectedId
        val prefs = store.loadPrefs()
        selectedBrowser = prefs.browser
        unlockFirst = prefs.unlockFirst

        viewModelScope.launch(Dispatchers.IO) {
            val info = keyManager.ensureIdentity()
            val known = tofuStore.listTrustedHosts()
            withContext(Dispatchers.Main) {
                sshIdentity = info
                trustedHosts.clear()
                trustedHosts.addAll(known)
            }
        }
    }

    fun toast(msg: String) {
        toastChannel.trySend(msg)
    }

    fun tabsForCurrentHost(): List<DeckTab> {
        val os = currentOs
        return buildList {
            add(DeckTab.Control)
            if (os == "linux" || os == "macos") add(DeckTab.Health)
            if (os == "linux") add(DeckTab.Network)
            if (os == "linux" || os == "macos") add(DeckTab.Usb)
        }
    }

    private fun runtimeState(hostId: String): HostRuntimeState =
        runtimeStates.computeIfAbsent(hostId) { HostRuntimeState() }

    private fun pollMutex(hostId: String): Mutex =
        hostPollLocks.computeIfAbsent(hostId) { Mutex() }

    suspend fun runForegroundLoop() {
        kotlinx.coroutines.coroutineScope {
            launch {
                while (isActive) {
                    if (hosts.isNotEmpty()) {
                        pollSelectedOnce()
                    }
                    delay(3_000L)
                }
            }
            launch {
                while (isActive) {
                    if (hosts.size > 1) {
                        pingOtherHosts()
                    }
                    delay(30_000L)
                }
            }
        }
    }

    fun onAppBackgrounded() {
        viewModelScope.launch(Dispatchers.IO) {
            sshPool.closeAll()
        }
    }

    override fun onCleared() {
        sshPool.closeAll()
        super.onCleared()
    }

    fun selectHost(id: String) {
        if (selectedId == id) return
        selectedId = id
        pollSeq++
        pollTick = 0
        status = null
        online = false
        loaded = false
        error = ""
        tab = DeckTab.Control
        clearViewCaches()
        persistHosts()
        viewModelScope.launch { pollSelectedOnce() }
    }

    fun selectTab(newTab: DeckTab) {
        if (tab == newTab) return
        tab = newTab
        viewError = ""
        if (newTab != DeckTab.Control) {
            triggerLoadView(force = false)
        }
    }

    fun manualRefresh() {
        viewModelScope.launch {
            pullRefreshing = true
            try {
                pollSelectedOnce()
                if (tab != DeckTab.Control) {
                    loadViewSuspend(tab, force = true)
                }
            } finally {
                pullRefreshing = false
            }
        }
    }

    fun setBrowserPreference(browser: String) {
        selectedBrowser = browser
        store.savePrefs(StoredPrefs(browser = browser, unlockFirst = unlockFirst))
    }

    fun setUnlockFirstPreference(enabled: Boolean) {
        unlockFirst = enabled
        store.savePrefs(StoredPrefs(browser = selectedBrowser, unlockFirst = enabled))
    }

    fun addDemoHosts() {
        val existingTargets = hosts.map { it.target }.toSet()
        val toAdd = DemoHosts.defaultDemoConfigs().filter { it.target !in existingTargets }
        if (toAdd.isEmpty()) {
            hosts.firstOrNull { it.target.startsWith("demo-") }?.let { selectHost(it.id) }
            return
        }
        hosts.addAll(toAdd)
        if (selectedId == null) {
            selectedId = hosts.firstOrNull()?.id
        }
        persistHosts()
        toast("Added demo Linux and Mac hosts.")
        viewModelScope.launch {
            pollSelectedOnce()
            pingOtherHosts()
        }
    }

    fun openAddHost() {
        editingHost = null
        testResultText = null
        testResultOk = null
        showHostEditor = true
    }

    fun openEditCurrentHost() {
        val h = currentHost ?: return
        editingHost = h
        testResultText = null
        testResultOk = null
        showHostEditor = true
    }

    fun testHostTarget(rawTarget: String) {
        val target = rawTarget.trim()
        if (TargetParser.parse(target) == null) {
            testResultOk = false
            testResultText = "Enter user@address or user@address:port (or demo-linux / demo-mac)."
            return
        }
        testInProgress = true
        testResultOk = null
        testResultText = "Testing connection…"
        viewModelScope.launch {
            val res = sshPool.runScript(target, "uname -sr; hostname\n", timeoutSec = 12)
            refreshTrustedHosts()
            testInProgress = false
            if (res.ok) {
                val summary = res.stdout.lines().map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" · ")
                testResultOk = true
                testResultText = "Connected: $summary"
            } else {
                testResultOk = false
                testResultText = res.stderr.ifEmpty { "Connection failed." }
            }
        }
    }

    fun saveEditedHost(
        existingId: String?,
        nameInput: String,
        targetInput: String,
        servicesInput: String,
        checksInput: String,
    ): Boolean {
        val target = targetInput.trim()
        if (TargetParser.parse(target) == null) {
            toast("\"$target\" is not a valid SSH host. Use user@address or user@address:port.")
            return false
        }
        val name = nameInput.trim().ifEmpty { target }
        val services = servicesInput.split(Regex("[\\s,]+")).map { it.trim() }.filter { it.isNotEmpty() }
        val checks = HostdeckProtocol.parseChecksInput(checksInput)

        val updated = if (existingId != null) {
            HostConfig(id = existingId, name = name, target = target, services = services, checks = checks)
        } else {
            HostConfig(name = name, target = target, services = services, checks = checks)
        }

        val idx = hosts.indexOfFirst { it.id == updated.id }
        if (idx >= 0) {
            val oldTarget = hosts[idx].target
            if (oldTarget != updated.target) {
                viewModelScope.launch(Dispatchers.IO) { sshPool.evictHost(oldTarget) }
            }
            hosts[idx] = updated
        } else {
            hosts.add(updated)
        }

        runtimeStates.remove(updated.id)
        hostOs.remove(updated.id)

        val shouldSwitch = existingId == null || selectedId == updated.id
        if (shouldSwitch) {
            selectedId = null
            showHostEditor = false
            selectHost(updated.id)
        } else {
            persistHosts()
            showHostEditor = false
        }
        return true
    }

    fun removeHost(hostId: String) {
        val removed = hosts.firstOrNull { it.id == hostId } ?: return
        hosts.removeAll { it.id == hostId }
        runtimeStates.remove(hostId)
        hostOs.remove(hostId)
        reachability.remove(hostId)
        viewModelScope.launch(Dispatchers.IO) { sshPool.evictHost(removed.target) }

        if (selectedId == hostId) {
            selectedId = hosts.firstOrNull()?.id
            pollSeq++
            status = null
            online = false
            loaded = false
            error = ""
            tab = DeckTab.Control
            clearViewCaches()
        }
        persistHosts()
        showHostEditor = false
        if (selectedId != null) {
            viewModelScope.launch { pollSelectedOnce() }
        }
    }

    private fun persistHosts() {
        store.saveHosts(hosts.toList(), selectedId)
    }

    private fun clearViewCaches() {
        viewJob?.cancel()
        healthView = null
        networkView = null
        usbView = null
        viewError = ""
        viewLoading = false
    }

    private suspend fun detectHostOs(host: HostConfig, st: HostRuntimeState): Pair<String?, String> {
        st.os?.let { return it to "" }
        val res = sshPool.runScript(host.target, "uname -s\n", timeoutSec = 10)
        refreshTrustedHosts()
        if (!res.ok) {
            if (res.stderr.contains("bash", ignoreCase = true) || res.stderr.contains("not recognized", ignoreCase = true)) {
                return null to "${host.name} has no bash. Hostdeck supports Linux and macOS hosts."
            }
            return null to res.stderr.ifEmpty { "No answer from ${host.target}." }
        }
        val mapped = HostdeckProtocol.mapKernelToOs(res.stdout)
        if (mapped == null) {
            val k = res.stdout.trim().ifEmpty { "an unknown system" }
            return null to "${host.name} runs $k. Hostdeck supports Linux and macOS hosts."
        }
        st.os = mapped
        return mapped to ""
    }

    suspend fun pollSelectedOnce() {
        val h = currentHost ?: return
        val seq = ++pollSeq
        val st = runtimeState(h.id)

        val pollOutcome = pollMutex(h.id).withLock {
            val (osName, detectErr) = detectHostOs(h, st)
            if (osName == null) {
                Triple<String?, HostStatus?, String>(null, null, detectErr)
            } else {
                val script = HostdeckProtocol.buildControlScript(h, osName, listOf("status"), agentLoader)
                val res = sshPool.runScript(h.target, script, timeoutSec = 12)
                refreshTrustedHosts()
                if (!res.ok || !res.stdout.contains("end=1")) {
                    st.prevCpu = null
                    Triple(osName, null, res.stderr.ifEmpty { "No answer from ${h.target}." })
                } else {
                    val parsed = HostdeckProtocol.parseStatus(res.stdout, st)
                    Triple(osName, parsed, "")
                }
            }
        }

        if (seq != pollSeq || currentHost?.id != h.id) return

        val (osName, parsedStatus, errMsg) = pollOutcome
        if (osName != null && parsedStatus != null) {
            hostOs[h.id] = osName
            reachability[h.id] = true
            status = parsedStatus
            online = true
            loaded = true
            error = ""
            if (parsedStatus.browsers.isNotEmpty() && selectedBrowser !in parsedStatus.browsers) {
                selectedBrowser = parsedStatus.browsers.first()
            }
            if (osName != "linux" && tab == DeckTab.Network) {
                tab = DeckTab.Control
            }
        } else {
            reachability[h.id] = false
            online = false
            error = errMsg.ifEmpty { "No answer." }
        }

        if (tab != DeckTab.Control && ++pollTick % 3 == 0) {
            triggerLoadView(force = true)
        }
    }

    private suspend fun pingOtherHosts() {
        val snapshot = hosts.toList()
        val activeId = selectedId
        for (h in snapshot) {
            if (h.id == activeId) continue
            val res = sshPool.runScript(h.target, "true\n", timeoutSec = 8)
            reachability[h.id] = res.ok
        }
    }

    private fun triggerLoadView(force: Boolean) {
        val targetTab = tab
        if (targetTab == DeckTab.Control) return
        val hasCached = when (targetTab) {
            DeckTab.Health -> healthView != null
            DeckTab.Network -> networkView != null
            DeckTab.Usb -> usbView != null
            DeckTab.Control -> true
        }
        if (!force && hasCached) return
        if (viewLoading) return
        viewJob?.cancel()
        viewJob = viewModelScope.launch {
            loadViewSuspend(targetTab, force)
        }
    }

    private suspend fun loadViewSuspend(targetTab: DeckTab, force: Boolean) {
        val h = currentHost ?: return
        if (targetTab == DeckTab.Control) return
        if (!force) {
            val cached = when (targetTab) {
                DeckTab.Health -> healthView != null
                DeckTab.Network -> networkView != null
                DeckTab.Usb -> usbView != null
                else -> true
            }
            if (cached) return
        }
        viewLoading = true
        viewError = ""
        try {
            val st = runtimeState(h.id)
            val (osName, detectErr) = detectHostOs(h, st)
            if (osName == null) {
                if (currentHost?.id == h.id) viewError = detectErr
                return
            }
            hostOs[h.id] = osName
            val script = HostdeckProtocol.buildViewScript(h, osName, targetTab.id, agentLoader)
            if (script == null) {
                if (currentHost?.id == h.id) viewError = "That view isn't available on this host."
                return
            }
            val res = sshPool.runScript(h.target, script, timeoutSec = 25)
            refreshTrustedHosts()
            if (currentHost?.id != h.id) return
            if (!res.ok) {
                val msg = if (res.stderr.contains("python3") && res.stderr.contains("not found")) {
                    "This view needs python3 on ${h.name}."
                } else {
                    res.stderr.ifEmpty { "The view failed." }
                }
                viewError = msg
                return
            }
            try {
                when (targetTab) {
                    DeckTab.Health -> healthView = HostdeckProtocol.parseHealthData(res.stdout)
                    DeckTab.Network -> networkView = HostdeckProtocol.parseNetworkData(res.stdout)
                    DeckTab.Usb -> usbView = HostdeckProtocol.parseUsbData(res.stdout)
                    DeckTab.Control -> {}
                }
                viewError = ""
            } catch (_: Exception) {
                viewError = "The host sent data that isn't valid JSON."
            }
        } catch (e: CancellationException) {
            throw e
        } finally {
            viewLoading = false
        }
    }

    fun performAction(
        label: String,
        command: List<String>,
        successToast: String? = null,
        onSuccess: (() -> Unit)? = null,
    ) {
        val h = currentHost ?: return
        if (!HostdeckProtocol.isAllowedCommand(command)) {
            toast("That action isn't allowed.")
            return
        }
        viewModelScope.launch {
            actionBusyCount++
            try {
                val st = runtimeState(h.id)
                val (osName, detectErr) = detectHostOs(h, st)
                if (osName == null) {
                    toast("$label failed: $detectErr")
                    return@launch
                }
                val script = HostdeckProtocol.buildControlScript(h, osName, command, agentLoader)
                val timeout = HostdeckProtocol.actionTimeoutSeconds(command)
                val res = sshPool.runScript(h.target, script, timeoutSec = timeout)
                if (res.ok) {
                    if (successToast != null) toast(successToast)
                    onSuccess?.invoke()
                } else {
                    toast("$label failed: ${res.stderr.ifEmpty { "unknown error" }}")
                }
                pollSelectedOnce()
            } finally {
                actionBusyCount = (actionBusyCount - 1).coerceAtLeast(0)
            }
        }
    }

    // ---------- SSH Key & TOFU Management ----------

    fun refreshTrustedHosts() {
        val list = tofuStore.listTrustedHosts()
        viewModelScope.launch(Dispatchers.Main) {
            trustedHosts.clear()
            trustedHosts.addAll(list)
        }
    }

    fun forgetTrustedHost(hostPort: String) {
        viewModelScope.launch(Dispatchers.IO) {
            tofuStore.forget(hostPort)
            sshPool.closeAll()
            val list = tofuStore.listTrustedHosts()
            withContext(Dispatchers.Main) {
                trustedHosts.clear()
                trustedHosts.addAll(list)
                toast("Forgot host key for $hostPort.")
            }
        }
    }

    fun regenerateEd25519Key() {
        viewModelScope.launch(Dispatchers.IO) {
            val info = keyManager.generateNewEd25519("hostdeck")
            sshPool.closeAll()
            withContext(Dispatchers.Main) {
                sshIdentity = info
                toast("Generated new Ed25519 SSH key.")
            }
        }
    }

    fun importPrivateKey(
        pemText: String,
        passphrase: String?,
        onNeedPassphrase: () -> Unit,
        onResult: (Boolean, String) -> Unit,
    ) {
        viewModelScope.launch(Dispatchers.IO) {
            try {
                val info = keyManager.importPrivateKey(pemText, passphrase, "hostdeck")
                sshPool.closeAll()
                withContext(Dispatchers.Main) {
                    sshIdentity = info
                    onResult(true, "Imported ${info.keyType} SSH key.")
                }
            } catch (_: PassphraseRequiredException) {
                withContext(Dispatchers.Main) {
                    onNeedPassphrase()
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    onResult(false, e.message ?: "Failed to import private key.")
                }
            }
        }
    }
}
