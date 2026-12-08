package com.openvibes.hostdeck.ssh

import com.jcraft.jsch.HostKey
import com.jcraft.jsch.HostKeyRepository
import com.jcraft.jsch.UserInfo
import com.openvibes.hostdeck.storage.HostdeckStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.util.Base64

data class TrustedHostKey(
    val hostPort: String,
    val keyType: String,
    val fingerprintSha256: String,
    val publicKeyBase64: String,
    val addedAtEpochSec: Long,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("hostPort", hostPort)
        .put("keyType", keyType)
        .put("fingerprintSha256", fingerprintSha256)
        .put("publicKeyBase64", publicKeyBase64)
        .put("addedAtEpochSec", addedAtEpochSec)

    companion object {
        fun fromJson(o: JSONObject): TrustedHostKey? {
            val hp = o.optString("hostPort", "").trim()
            val kt = o.optString("keyType", "").trim()
            val fp = o.optString("fingerprintSha256", "").trim()
            val pk = o.optString("publicKeyBase64", "").trim()
            if (hp.isEmpty() || fp.isEmpty() || pk.isEmpty()) return null
            return TrustedHostKey(
                hostPort = hp,
                keyType = kt.ifEmpty { "unknown" },
                fingerprintSha256 = fp,
                publicKeyBase64 = pk,
                addedAtEpochSec = o.optLong("addedAtEpochSec", 0L),
            )
        }
    }
}

sealed interface TofuResult {
    data class Trusted(val entry: TrustedHostKey, val firstUse: Boolean) : TofuResult
    data class Mismatch(
        val hostPort: String,
        val expected: TrustedHostKey,
        val actualKeyType: String,
        val actualFingerprint: String,
    ) : TofuResult {
        val message: String
            get() = "Host key changed for $hostPort! Expected ${expected.keyType} (${expected.fingerprintSha256}), " +
                "but server presented $actualKeyType ($actualFingerprint). " +
                "Connection refused to protect against MITM. If you reinstalled this host, tap the Key icon and forget $hostPort."
    }
}

class HostKeyMismatchException(val mismatch: TofuResult.Mismatch) : Exception(mismatch.message)

class TofuHostKeyStore(sshDir: File) {
    private val storeFile = File(sshDir, "known_hosts.json")
    private val entries = linkedMapOf<String, TrustedHostKey>()

    init {
        HostdeckStore.ensureDir0700(sshDir)
        loadFromDisk()
    }

    @Synchronized
    private fun loadFromDisk() {
        entries.clear()
        if (!storeFile.isFile) return
        try {
            val arr = JSONArray(storeFile.readText(Charsets.UTF_8))
            for (i in 0 until arr.length()) {
                val e = arr.optJSONObject(i)?.let { TrustedHostKey.fromJson(it) } ?: continue
                entries[e.hostPort] = e
            }
        } catch (_: Exception) {
            entries.clear()
        }
    }

    @Synchronized
    private fun saveToDisk() {
        val arr = JSONArray(entries.values.sortedBy { it.hostPort }.map { it.toJson() })
        HostdeckStore.atomicWrite0600(storeFile, arr.toString(2))
    }

    @Synchronized
    fun listTrustedHosts(): List<TrustedHostKey> =
        entries.values.sortedBy { it.hostPort }

    @Synchronized
    fun get(hostPort: String): TrustedHostKey? = entries[hostPort]

    @Synchronized
    fun forget(hostPort: String): Boolean {
        val removed = entries.remove(hostPort) != null
        if (removed) saveToDisk()
        return removed
    }

    @Synchronized
    fun clearAll() {
        entries.clear()
        saveToDisk()
    }

    @Synchronized
    fun verifyOrTrust(
        hostPort: String,
        keyBytes: ByteArray,
        explicitKeyType: String? = null,
        nowEpochSec: Long = System.currentTimeMillis() / 1000L,
    ): TofuResult {
        val keyType = explicitKeyType?.takeIf { it.isNotBlank() } ?: extractSshKeyType(keyBytes)
        val fp = SshKeyManager.sha256Fingerprint(keyBytes)
        val b64 = Base64.getEncoder().encodeToString(keyBytes)
        val existing = entries[hostPort]
        if (existing == null) {
            val created = TrustedHostKey(
                hostPort = hostPort,
                keyType = keyType,
                fingerprintSha256 = fp,
                publicKeyBase64 = b64,
                addedAtEpochSec = nowEpochSec,
            )
            entries[hostPort] = created
            saveToDisk()
            return TofuResult.Trusted(created, firstUse = true)
        }
        return if (existing.publicKeyBase64 == b64 && existing.fingerprintSha256 == fp) {
            TofuResult.Trusted(existing, firstUse = false)
        } else {
            TofuResult.Mismatch(
                hostPort = hostPort,
                expected = existing,
                actualKeyType = keyType,
                actualFingerprint = fp,
            )
        }
    }

    fun repositoryForSession(canonicalHostPort: String): BoundHostKeyRepository =
        BoundHostKeyRepository(this, canonicalHostPort)

    class BoundHostKeyRepository(
        private val store: TofuHostKeyStore,
        private val canonicalHostPort: String,
    ) : HostKeyRepository {
        @Volatile
        var lastMismatch: TofuResult.Mismatch? = null
            private set

        override fun check(host: String?, key: ByteArray): Int {
            return when (val res = store.verifyOrTrust(canonicalHostPort, key)) {
                is TofuResult.Trusted -> HostKeyRepository.OK
                is TofuResult.Mismatch -> {
                    lastMismatch = res
                    HostKeyRepository.CHANGED
                }
            }
        }

        override fun add(hostkey: HostKey, ui: UserInfo?) {
            val raw = Base64.getDecoder().decode(hostkey.key)
            store.verifyOrTrust(canonicalHostPort, raw, hostkey.type)
        }

        override fun remove(host: String?, type: String?) {
            store.forget(canonicalHostPort)
        }

        override fun remove(host: String?, type: String?, key: ByteArray?) {
            store.forget(canonicalHostPort)
        }

        override fun getKnownHostsRepositoryID(): String = canonicalHostPort

        override fun getHostKey(): Array<HostKey> = getHostKey(canonicalHostPort, null)

        override fun getHostKey(host: String?, type: String?): Array<HostKey> {
            val entry = store.get(canonicalHostPort) ?: return emptyArray()
            if (type != null && type != entry.keyType) return emptyArray()
            return try {
                val bytes = Base64.getDecoder().decode(entry.publicKeyBase64)
                arrayOf(HostKey(host ?: canonicalHostPort, HostKey.GUESS, bytes))
            } catch (_: Exception) {
                emptyArray()
            }
        }
    }

    companion object {
        /** Reads the length-prefixed algorithm identifier at the start of an OpenSSH public key blob. */
        fun extractSshKeyType(blob: ByteArray): String {
            return try {
                if (blob.size < 5) return "unknown"
                val len = ByteBuffer.wrap(blob, 0, 4).int
                if (len <= 0 || len > 64 || 4 + len > blob.size) return "unknown"
                String(blob, 4, len, Charsets.US_ASCII)
            } catch (_: Exception) {
                "unknown"
            }
        }
    }
}
