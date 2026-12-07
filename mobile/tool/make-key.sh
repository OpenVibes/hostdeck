#!/usr/bin/env bash
# Makes the Android release key: android/keystore/hostdeck-release.jks and android/key.properties
# (random password). Neither goes in git: back both up, every update must be signed with this key.
set -euo pipefail
cd "$(dirname "$0")/../android"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
KEYTOOL="keytool"
[[ -x "$JAVA_HOME/bin/keytool" ]] && KEYTOOL="$JAVA_HOME/bin/keytool"

if [[ -f key.properties ]]; then
  echo "android/key.properties already exists; not replacing the key." >&2
  exit 1
fi
mkdir -p keystore
chmod 700 keystore
pass="$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 28)"
"$KEYTOOL" -genkeypair -v -keystore keystore/hostdeck-release.jks -storetype PKCS12 -alias hostdeck \
  -keyalg RSA -keysize 4096 -validity 10000 -storepass "$pass" -keypass "$pass" \
  -dname "CN=Hostdeck, O=OpenVibes" >/dev/null 2>&1
umask 077
cat > key.properties <<PROPS
storeFile=keystore/hostdeck-release.jks
storePassword=$pass
keyAlias=hostdeck
keyPassword=$pass
PROPS
chmod 600 key.properties keystore/hostdeck-release.jks
echo "Made android/keystore/hostdeck-release.jks"
