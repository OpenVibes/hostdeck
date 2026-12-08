package com.openvibes.hostdeck.ssh

import com.jcraft.jsch.ChannelExec
import com.jcraft.jsch.JSchException
import com.jcraft.jsch.Session
import com.openvibes.hostdeck.protocol.DemoHosts
import com.openvibes.hostdeck.protocol.ParsedTarget
import com.openvibes.hostdeck.protocol.ScriptExecResult
import com.openvibes.hostdeck.protocol.TargetParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Pure Kotlin/Java SSH2 connection pool backed by mwiede JSch + BouncyCastle.
 * Reuses one live SSH2 Session per `user@host:port` (idle timeout 120s, keepalive 15s,
 * connect timeout 7s), runs `bash -s` over `ChannelExec`, retries once if a pooled
 * session silently dropped, and closes all sessions on background (`ON_STOP`).
 */
class SshConnectionPool(
    private val keyManager: SshKeyManager,
    private val tofuStore: TofuHostKeyStore,
    private val connectTimeoutMs: Int = 7_000,
    private val keepAliveIntervalMs: Int = 15_000,
    private val idleTimeoutMs: Long = 120_000L,
) {
    private class PooledSession(
        val session: Session,
        @Volatile var lastUsedMs: Long = System.currentTimeMillis(),
    )

    private val sessions = ConcurrentHashMap<String, PooledSession>()
    private val hostLocks = ConcurrentHashMap<String, Mutex>()
    private val ioPool = Executors.newCachedThreadPool { r ->
        Thread(r, "hostdeck-ssh-io").apply { isDaemon = true }
    }

    private fun lockFor(poolKey: String): Mutex =
        hostLocks.computeIfAbsent(poolKey) { Mutex() }

    suspend fun runScript(
        rawTarget: String,
        script: String,
        timeoutSec: Int = 15,
    ): ScriptExecResult = withContext(Dispatchers.IO) {
        val target = TargetParser.parse(rawTarget)
            ?: return@withContext ScriptExecResult(false, "", "\"$rawTarget\" is not a valid SSH host (use user@address or user@address:port).")

        if (target.isDemo) {
            return@withContext DemoHosts.answer(target.raw, script)
        }

        evictIdleSessions()

        try {
            executeWithRetry(target, script, timeoutSec)
        } catch (e: HostKeyMismatchException) {
            ScriptExecResult(false, "", e.message ?: "Host key mismatch.")
        } catch (e: TimeoutException) {
            ScriptExecResult(false, "", "Timed out after $timeoutSec seconds.")
        } catch (e: Exception) {
            ScriptExecResult(false, "", friendlySshError(target, e))
        }
    }

    private suspend fun executeWithRetry(
        target: ParsedTarget,
        script: String,
        timeoutSec: Int,
    ): ScriptExecResult {
        val (firstSession, wasReused) = acquireSession(target, forceFresh = false)
        try {
            return execOnSession(firstSession, target.poolKey, script, timeoutSec)
        } catch (e: JSchException) {
            evictSession(target.poolKey, firstSession)
            if (!wasReused) throw e
            // Pooled session dropped between polls; reconnect once cleanly.
            val (freshSession, _) = acquireSession(target, forceFresh = true)
            return execOnSession(freshSession, target.poolKey, script, timeoutSec)
        }
    }

    private suspend fun acquireSession(
        target: ParsedTarget,
        forceFresh: Boolean,
    ): Pair<Session, Boolean> = lockFor(target.poolKey).withLock {
        val now = System.currentTimeMillis()
        if (!forceFresh) {
            val existing = sessions[target.poolKey]
            if (existing != null) {
                if (existing.session.isConnected && (now - existing.lastUsedMs) <= idleTimeoutMs) {
                    existing.lastUsedMs = now
                    return@withLock existing.session to true
                } else {
                    sessions.remove(target.poolKey, existing)
                    runCatching { existing.session.disconnect() }
                }
            }
        }

        val jsch = JschBootstrap.newJsch()
        keyManager.configureJschIdentity(jsch)
        val repo = tofuStore.repositoryForSession(target.hostPortKey)
        jsch.hostKeyRepository = repo

        val session = jsch.getSession(target.user, target.host, target.port)
        session.setConfig("StrictHostKeyChecking", "yes")
        session.setConfig("PreferredAuthentications", "publickey")
        session.setServerAliveInterval(keepAliveIntervalMs)
        session.serverAliveCountMax = 2
        session.timeout = connectTimeoutMs

        try {
            session.connect(connectTimeoutMs)
        } catch (e: JSchException) {
            runCatching { session.disconnect() }
            repo.lastMismatch?.let { throw HostKeyMismatchException(it) }
            throw e
        }

        val pooled = PooledSession(session, System.currentTimeMillis())
        sessions[target.poolKey] = pooled
        session to false
    }

    private fun execOnSession(
        session: Session,
        poolKey: String,
        script: String,
        timeoutSec: Int,
    ): ScriptExecResult {
        val channel = session.openChannel("exec") as ChannelExec
        channel.setCommand("bash -s")
        val stdoutIn = channel.inputStream
        val stderrIn = channel.errStream
        val stdinOut = channel.outputStream

        val deadlineMs = System.currentTimeMillis() + timeoutSec * 1000L
        try {
            channel.connect(connectTimeoutMs)

            val outFuture = ioPool.submit<ByteArray> { drainStream(stdoutIn) }
            val errFuture = ioPool.submit<ByteArray> { drainStream(stderrIn) }

            ioPool.submit {
                try {
                    stdinOut.write(script.toByteArray(Charsets.UTF_8))
                    stdinOut.flush()
                } catch (_: Exception) {
                } finally {
                    runCatching { stdinOut.close() }
                }
            }

            while (!channel.isClosed) {
                if (System.currentTimeMillis() >= deadlineMs) {
                    throw TimeoutException("Channel timed out")
                }
                Thread.sleep(25L)
            }

            val remainOut = (deadlineMs - System.currentTimeMillis()).coerceAtLeast(250L)
            val stdoutBytes = outFuture.get(remainOut, TimeUnit.MILLISECONDS)
            val remainErr = (deadlineMs - System.currentTimeMillis()).coerceAtLeast(250L)
            val stderrBytes = errFuture.get(remainErr, TimeUnit.MILLISECONDS)

            sessions[poolKey]?.lastUsedMs = System.currentTimeMillis()

            val exitCode = channel.exitStatus
            val stdout = String(stdoutBytes, Charsets.UTF_8)
            val stderr = String(stderrBytes, Charsets.UTF_8).trim()
            return ScriptExecResult(ok = exitCode == 0, stdout = stdout, stderr = stderr)
        } finally {
            runCatching { stdinOut.close() }
            runCatching { channel.disconnect() }
        }
    }

    private fun drainStream(input: InputStream): ByteArray {
        val buf = ByteArray(8192)
        val out = ByteArrayOutputStream()
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            if (n > 0) out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    private fun evictSession(poolKey: String, session: Session) {
        sessions.computeIfPresent(poolKey) { _, pooled ->
            if (pooled.session === session) {
                runCatching { pooled.session.disconnect() }
                null
            } else {
                pooled
            }
        }
    }

    fun evictHost(rawTarget: String) {
        val target = TargetParser.parse(rawTarget) ?: return
        sessions.remove(target.poolKey)?.let { pooled ->
            runCatching { pooled.session.disconnect() }
        }
    }

    fun evictIdleSessions(nowMs: Long = System.currentTimeMillis()) {
        for ((key, pooled) in sessions.entries) {
            if (!pooled.session.isConnected || (nowMs - pooled.lastUsedMs) > idleTimeoutMs) {
                if (sessions.remove(key, pooled)) {
                    runCatching { pooled.session.disconnect() }
                }
            }
        }
    }

    fun closeAll() {
        val keys = sessions.keys.toList()
        for (k in keys) {
            sessions.remove(k)?.let { pooled ->
                runCatching { pooled.session.disconnect() }
            }
        }
    }

    private fun friendlySshError(target: ParsedTarget, e: Exception): String {
        val msg = e.message ?: e.javaClass.simpleName
        return when {
            msg.contains("Auth fail", ignoreCase = true) || msg.contains("Auth cancel", ignoreCase = true) ->
                "SSH public-key authentication was rejected by ${target.user}@${target.hostPortKey}. Tap the Key icon to copy Hostdeck's SSH public key into ~/.ssh/authorized_keys on that host."
            msg.contains("UnknownHostException", ignoreCase = true) ->
                "Could not resolve hostname \"${target.host}\". Check the address or VPN/Tailscale connection."
            msg.contains("Connection refused", ignoreCase = true) ->
                "Connection refused on ${target.hostPortKey}. Make sure sshd is running on port ${target.port}."
            msg.contains("timeout", ignoreCase = true) || msg.contains("timed out", ignoreCase = true) ->
                "Timed out connecting to ${target.hostPortKey}. Check that the machine is awake and reachable."
            else -> msg
        }
    }
}
