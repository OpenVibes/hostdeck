# Hostdeck Mobile (iOS & Android)

Native iOS and Android client for [Hostdeck](../README.md), built with Flutter and a pure-Dart SSH2 client (`dartssh2`). Connects directly from your phone or tablet to your Linux boxes and Macs over SSH (local Wi-Fi, Tailscale, or WireGuard) using the same `agent/` scripts as the Mac and web clients — nothing installed on your hosts.

## Setup

1. **Android:** download `Hostdeck-<version>.apk` from [Releases](https://github.com/OpenVibes/hostdeck/releases/latest) and install it.
2. **iOS:** build with `./build.sh ios` (or open `ios/Runner.xcworkspace` in Xcode, pick your Team under *Signing & Capabilities*, and run on your iPhone or iPad).
3. On first launch, Hostdeck generates an **Ed25519 SSH key** in your device's secure storage (iOS Keychain / Android Keystore) — or tap **Import existing key** to paste your own OpenSSH private key.
4. Copy the public key into `~/.ssh/authorized_keys` on your hosts, tap **Add SSH host**, enter `user@address` (for example your Tailscale IP `you@100.x.y.z`), tap **Test**, and save.

## Building

```bash
./build.sh test                     # embed ../agent + flutter analyze + flutter test
HOSTDECK_BUILD_HOST=local ./build.sh apk   # release APK -> dist/Hostdeck-<ver>.apk
./build.sh ios                      # iOS release build (needs Xcode on macOS)
./build.sh ios-sim                  # iOS Simulator debug build
```

To sign Android releases with your own key, run `tool/make-key.sh` once (writes `android/keystore/hostdeck-release.jks` and `android/key.properties`, both git-ignored).
