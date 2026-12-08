package com.openvibes.hostdeck.ssh

import com.jcraft.jsch.JSch
import java.util.concurrent.atomic.AtomicBoolean

object JschBootstrap {
    private val initialized = AtomicBoolean(false)

    private val BC_OVERRIDES: Map<String, String> = mapOf(
        "xdh" to "com.jcraft.jsch.bc.XDH",
        "keypairgen.eddsa" to "com.jcraft.jsch.bc.KeyPairGenEdDSA",
        "keypairgen_fromprivate.eddsa" to "com.jcraft.jsch.bc.KeyPairGenEdDSA",
        "ssh-ed25519" to "com.jcraft.jsch.bc.SignatureEd25519",
        "ssh-ed448" to "com.jcraft.jsch.bc.SignatureEd448",
        "mlkem768" to "com.jcraft.jsch.bc.MLKEM768",
        "mlkem1024" to "com.jcraft.jsch.bc.MLKEM1024",
        "sntrup761" to "com.jcraft.jsch.bc.SNTRUP761",
        "chacha20-poly1305@openssh.com" to "com.jcraft.jsch.bc.ChaCha20Poly1305",
        "Argon2d" to "com.jcraft.jsch.bc.Argon2",
        "Argon2i" to "com.jcraft.jsch.bc.Argon2",
        "Argon2id" to "com.jcraft.jsch.bc.Argon2",
        "scrypt" to "com.jcraft.jsch.bc.SCrypt",
        "cipher.s2c" to "chacha20-poly1305@openssh.com,aes128-gcm@openssh.com,aes256-gcm@openssh.com,aes128-ctr,aes192-ctr,aes256-ctr",
        "cipher.c2s" to "chacha20-poly1305@openssh.com,aes128-gcm@openssh.com,aes256-gcm@openssh.com,aes128-ctr,aes192-ctr,aes256-ctr",
        "FingerprintHash" to "sha256",
        "PreferredAuthentications" to "publickey",
    )

    fun ensureConfigured() {
        if (initialized.compareAndSet(false, true)) {
            for ((k, v) in BC_OVERRIDES) {
                JSch.setConfig(k, v)
            }
        }
    }

    fun newJsch(): JSch {
        ensureConfigured()
        return JSch()
    }
}
