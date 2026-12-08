# JSch resolves algorithms, keypair generators, ciphers, MACs, KEX, and BouncyCastle bridges via Class.forName().
-keep class com.jcraft.jsch.** { *; }
-dontwarn com.jcraft.jsch.**

# BouncyCastle crypto providers & primitives used by JSch
-keep class org.bouncycastle.** { *; }
-dontwarn org.bouncycastle.**
