#!/bin/bash
# Creates the release signing key in keystore/ (once). Keep a backup: every future update
# of the app must be signed with this same key, or Android will refuse to install it over the old one.
set -euo pipefail
cd "$(dirname "$0")"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"

mkdir -p keystore
chmod 700 keystore
if [ -f keystore/hostdeck-release.jks ] || [ -f keystore/key.properties ] || [ -f keystore/release.jks ]; then
  echo "Signing key already exists in keystore/; refusing to overwrite it." >&2
  exit 1
fi

KS_PASS=$(openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 32)
export KS_PASS
"$JAVA_HOME/bin/keytool" -genkeypair -v \
  -keystore keystore/hostdeck-release.jks -storetype PKCS12 \
  -alias hostdeck -keyalg RSA -keysize 4096 -validity 36500 \
  -dname "CN=Hostdeck, O=OpenVibes" \
  -storepass:env KS_PASS -keypass:env KS_PASS >/dev/null 2>&1

umask 077
cat > keystore/key.properties <<EOF
storeFile=keystore/hostdeck-release.jks
storePassword=$KS_PASS
keyAlias=hostdeck
keyPassword=$KS_PASS
EOF
chmod 600 keystore/hostdeck-release.jks keystore/key.properties
echo "Created keystore/hostdeck-release.jks and keystore/key.properties"
"$JAVA_HOME/bin/keytool" -list -keystore keystore/hostdeck-release.jks -storepass:env KS_PASS | grep -E "fingerprint|hostdeck"
