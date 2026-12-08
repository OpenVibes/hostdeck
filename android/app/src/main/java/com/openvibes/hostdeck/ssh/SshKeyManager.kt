package com.openvibes.hostdeck.ssh

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.jcraft.jsch.KeyPair
import com.openvibes.hostdeck.protocol.HostdeckProtocol
import com.openvibes.hostdeck.storage.HostdeckStore
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.security.KeyStore
import java.security.MessageDigest
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class PassphraseRequiredException(message: String) : Exception(message)
class SshKeyImportException(message: String) : Exception(message)

data class SshIdentityInfo(
    val publicKeyLine: String,
    val fingerprintSha256: String,
    val keyType: String,
    val comment: String,
) {
    val authorizedKeysCommand: String
        get() = "mkdir -p ~/.ssh && chmod 700 ~/.ssh && printf '%s\\n' ${HostdeckProtocol.shq(publicKeyLine)} >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
}

interface SecretProtector {
    fun seal(plain: ByteArray): ByteArray
    fun open(sealed: ByteArray): ByteArray
}

object PlainSecretProtector : SecretProtector {
    override fun seal(plain: ByteArray): ByteArray = plain.copyOf()
    override fun open(sealed: ByteArray): ByteArray = sealed.copyOf()
}

/**
 * Hardware-backed Android Keystore AES-256-GCM envelope for encrypting the SSH private key at rest
 * inside `context.noBackupFilesDir/ssh/`.
 */
class AndroidKeystoreProtector(
    private val alias: String = "hostdeck_ssh_master_v1",
) : SecretProtector {

    private fun getOrCreateSecretKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = ks.getEntry(alias, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey

        val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        val spec = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        kg.init(spec)
        return kg.generateKey()
    }

    override fun seal(plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
        val iv = cipher.iv
        val ct = cipher.doFinal(plain)
        return ByteBuffer.allocate(4 + iv.size + ct.size)
            .putInt(iv.size)
            .put(iv)
            .put(ct)
            .array()
    }

    override fun open(sealed: ByteArray): ByteArray {
        val buf = ByteBuffer.wrap(sealed)
        val ivLen = buf.int
        require(ivLen in 12..32 && sealed.size > 4 + ivLen) { "Corrupted encrypted key envelope" }
        val iv = ByteArray(ivLen)
        buf.get(iv)
        val ct = ByteArray(buf.remaining())
        buf.get(ct)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateSecretKey(), GCMParameterSpec(128, iv))
        return cipher.doFinal(ct)
    }
}

class SshKeyManager(
    private val sshDir: File,
    private val protector: SecretProtector = PlainSecretProtector,
) {
    private val privateFile = File(sshDir, "id_hostdeck.key")
    private val publicFile = File(sshDir, "id_hostdeck.pub")
    private val commentFile = File(sshDir, "id_hostdeck.comment")

    init {
        HostdeckStore.ensureDir0700(sshDir)
    }

    @Synchronized
    fun ensureIdentity(defaultComment: String = "hostdeck"): SshIdentityInfo {
        if (privateFile.isFile) {
            try {
                return loadCurrentInfo()
            } catch (_: Exception) {
                // Regenerate cleanly if corrupted or keystore alias was invalidated
            }
        }
        return generateNewEd25519(defaultComment)
    }

    @Synchronized
    fun generateNewEd25519(comment: String = "hostdeck"): SshIdentityInfo {
        val jsch = JschBootstrap.newJsch()
        val kp = KeyPair.genKeyPair(jsch, KeyPair.ED25519, 256)
        try {
            val cleanComment = comment.trim().ifEmpty { "hostdeck" }
            kp.publicKeyComment = cleanComment
            return persistKeyPair(kp, cleanComment)
        } finally {
            kp.dispose()
        }
    }

    @Synchronized
    fun importPrivateKey(
        pemText: String,
        passphrase: String? = null,
        comment: String = "hostdeck",
    ): SshIdentityInfo {
        val trimmed = pemText.trim()
        if (trimmed.isEmpty()) {
            throw SshKeyImportException("Paste an OpenSSH, RSA, or ECDSA private key first.")
        }
        val jsch = JschBootstrap.newJsch()
        val rawBytes = (trimmed + "\n").toByteArray(Charsets.UTF_8)
        val kp = try {
            KeyPair.load(jsch, rawBytes, null)
        } catch (e: Exception) {
            throw SshKeyImportException("Invalid SSH private key: ${e.message ?: "unrecognized format"}")
        } finally {
            rawBytes.fill(0)
        }

        try {
            if (kp.isEncrypted) {
                if (passphrase.isNullOrEmpty()) {
                    throw PassphraseRequiredException("This private key is passphrase-protected. Enter its passphrase.")
                }
                val passBytes = passphrase.toByteArray(Charsets.UTF_8)
                val ok = try {
                    kp.decrypt(passBytes)
                } finally {
                    passBytes.fill(0)
                }
                if (!ok) {
                    throw SshKeyImportException("Incorrect passphrase for private key.")
                }
            }
            val pubBlob = kp.publicKeyBlob
                ?: throw SshKeyImportException("Could not derive public key from imported private key.")
            if (pubBlob.isEmpty()) {
                throw SshKeyImportException("Imported key has an empty public key.")
            }
            val effectiveComment = kp.publicKeyComment?.trim()?.takeIf { it.isNotEmpty() }
                ?: comment.trim().ifEmpty { "hostdeck" }
            return persistKeyPair(kp, effectiveComment)
        } finally {
            kp.dispose()
        }
    }

    @Synchronized
    fun loadCurrentInfo(): SshIdentityInfo {
        val jsch = JschBootstrap.newJsch()
        val prvPlain = protector.open(privateFile.readBytes())
        val kp = try {
            KeyPair.load(jsch, prvPlain, null)
        } finally {
            prvPlain.fill(0)
        }
        try {
            val comment = if (commentFile.isFile) {
                commentFile.readText(Charsets.UTF_8).trim().ifEmpty { "hostdeck" }
            } else {
                kp.publicKeyComment?.trim()?.ifEmpty { "hostdeck" } ?: "hostdeck"
            }
            return buildIdentityInfo(kp, comment)
        } finally {
            kp.dispose()
        }
    }

    @Synchronized
    fun configureJschIdentity(jsch: com.jcraft.jsch.JSch) {
        ensureIdentity()
        val prvPlain = protector.open(privateFile.readBytes())
        val pubBytes = if (publicFile.isFile) publicFile.readBytes() else null
        try {
            jsch.removeAllIdentity()
            jsch.addIdentity("hostdeck", prvPlain, pubBytes, null)
        } finally {
            prvPlain.fill(0)
        }
    }

    private fun persistKeyPair(kp: KeyPair, comment: String): SshIdentityInfo {
        val prvOut = ByteArrayOutputStream()
        try {
            kp.writeOpenSSHv1PrivateKey(prvOut, null)
        } catch (_: Exception) {
            prvOut.reset()
            kp.writePrivateKey(prvOut)
        }
        val prvBytes = prvOut.toByteArray()
        val sealed = try {
            protector.seal(prvBytes)
        } finally {
            prvBytes.fill(0)
        }

        val info = buildIdentityInfo(kp, comment)
        HostdeckStore.atomicWriteBytes0600(privateFile, sealed)
        HostdeckStore.atomicWrite0600(publicFile, info.publicKeyLine + "\n")
        HostdeckStore.atomicWrite0600(commentFile, comment)
        return info
    }

    companion object {
        fun sha256Fingerprint(blob: ByteArray): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(blob)
            val b64 = Base64.getEncoder().withoutPadding().encodeToString(digest)
            return "SHA256:$b64"
        }

        fun buildIdentityInfo(kp: KeyPair, comment: String): SshIdentityInfo {
            val blob = kp.publicKeyBlob ?: error("Missing public key blob")
            val typeStr = kp.keyTypeString ?: "ssh-ed25519"
            val b64 = Base64.getEncoder().encodeToString(blob)
            val cleanComment = comment.replace("\n", " ").replace("\r", " ").trim().ifEmpty { "hostdeck" }
            val line = "$typeStr $b64 $cleanComment"
            return SshIdentityInfo(
                publicKeyLine = line,
                fingerprintSha256 = sha256Fingerprint(blob),
                keyType = typeStr,
                comment = cleanComment,
            )
        }
    }
}
