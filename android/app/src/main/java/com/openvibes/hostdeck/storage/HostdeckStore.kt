package com.openvibes.hostdeck.storage

import com.openvibes.hostdeck.protocol.HostConfig
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermission

data class StoredHostsState(
    val hosts: List<HostConfig>,
    val selectedId: String?,
)

data class StoredPrefs(
    val browser: String = "default",
    val unlockFirst: Boolean = true,
)

class HostdeckStore(private val baseDir: File) {
    private val hostsFile = File(baseDir, "hosts.json")
    private val prefsFile = File(baseDir, "prefs.json")
    val sshDir: File = File(baseDir, "ssh")

    init {
        ensureDir0700(baseDir)
        ensureDir0700(sshDir)
    }

    @Synchronized
    fun loadHosts(): StoredHostsState {
        if (!hostsFile.isFile) return StoredHostsState(emptyList(), null)
        return try {
            val root = JSONObject(hostsFile.readText(Charsets.UTF_8))
            val arr = root.optJSONArray("hosts") ?: JSONArray()
            val hosts = buildList(arr.length()) {
                for (i in 0 until arr.length()) {
                    arr.optJSONObject(i)?.let { HostConfig.fromJson(it) }?.let { add(it) }
                }
            }
            val selRaw = root.optString("selected", "").ifEmpty { null }
            val selected = selRaw?.takeIf { id -> hosts.any { it.id == id } } ?: hosts.firstOrNull()?.id
            StoredHostsState(hosts = hosts, selectedId = selected)
        } catch (_: Exception) {
            StoredHostsState(emptyList(), null)
        }
    }

    @Synchronized
    fun saveHosts(hosts: List<HostConfig>, selectedId: String?) {
        val validSel = selectedId?.takeIf { id -> hosts.any { it.id == id } } ?: hosts.firstOrNull()?.id
        val obj = JSONObject()
            .put("hosts", JSONArray(hosts.map { it.toJson() }))
            .put("selected", validSel ?: JSONObject.NULL)
        atomicWrite0600(hostsFile, obj.toString(2))
    }

    @Synchronized
    fun loadPrefs(): StoredPrefs {
        if (!prefsFile.isFile) return StoredPrefs()
        return try {
            val o = JSONObject(prefsFile.readText(Charsets.UTF_8))
            StoredPrefs(
                browser = o.optString("browser", "default").ifEmpty { "default" },
                unlockFirst = o.optBoolean("unlockFirst", true),
            )
        } catch (_: Exception) {
            StoredPrefs()
        }
    }

    @Synchronized
    fun savePrefs(prefs: StoredPrefs) {
        val o = JSONObject()
            .put("browser", prefs.browser)
            .put("unlockFirst", prefs.unlockFirst)
        atomicWrite0600(prefsFile, o.toString(2))
    }

    companion object {
        fun ensureDir0700(dir: File) {
            if (!dir.exists()) dir.mkdirs()
            try {
                Files.setPosixFilePermissions(
                    dir.toPath(),
                    setOf(
                        PosixFilePermission.OWNER_READ,
                        PosixFilePermission.OWNER_WRITE,
                        PosixFilePermission.OWNER_EXECUTE,
                    ),
                )
            } catch (_: Exception) {
                dir.setReadable(false, false)
                dir.setWritable(false, false)
                dir.setExecutable(false, false)
                dir.setReadable(true, true)
                dir.setWritable(true, true)
                dir.setExecutable(true, true)
            }
        }

        fun setMode0600(file: File) {
            try {
                Files.setPosixFilePermissions(
                    file.toPath(),
                    setOf(
                        PosixFilePermission.OWNER_READ,
                        PosixFilePermission.OWNER_WRITE,
                    ),
                )
            } catch (_: Exception) {
                file.setReadable(false, false)
                file.setWritable(false, false)
                file.setExecutable(false, false)
                file.setReadable(true, true)
                file.setWritable(true, true)
            }
        }

        fun atomicWrite0600(target: File, content: String) {
            target.parentFile?.let { ensureDir0700(it) }
            val tmp = File(target.parentFile, "${target.name}.tmp")
            tmp.writeText(content, Charsets.UTF_8)
            setMode0600(tmp)
            if (!tmp.renameTo(target)) {
                target.writeText(content, Charsets.UTF_8)
                tmp.delete()
            }
            setMode0600(target)
        }

        fun atomicWriteBytes0600(target: File, bytes: ByteArray) {
            target.parentFile?.let { ensureDir0700(it) }
            val tmp = File(target.parentFile, "${target.name}.tmp")
            tmp.writeBytes(bytes)
            setMode0600(tmp)
            if (!tmp.renameTo(target)) {
                target.writeBytes(bytes)
                tmp.delete()
            }
            setMode0600(target)
        }
    }
}
