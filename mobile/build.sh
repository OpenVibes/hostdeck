#!/usr/bin/env bash
# Builds Hostdeck for iOS and Android.
#   ./build.sh test      embed agents + analyze + unit tests (here)
#   ./build.sh apk       signed release APK, built on a Linux build host over SSH (default host "pc",
#                        set HOSTDECK_BUILD_HOST, or HOSTDECK_BUILD_HOST=local to build here); copied to dist/
#   ./build.sh ios       iOS release build here (needs Xcode); dist/Hostdeck-<ver>.ipa when signing works
#   ./build.sh ios-sim   iOS simulator build here, for a quick look without signing
set -euo pipefail
cd "$(dirname "$0")"

python3 tool/gen-agent.py

VERSION="$(sed -nE 's/^version: ([0-9.]+)\+.*/\1/p' pubspec.yaml)"
HOST="${HOSTDECK_BUILD_HOST:-pc}"
RDIR="${HOSTDECK_BUILD_DIR:-Desktop/hostdeck-mobile}"
mkdir -p dist

case "${1:-help}" in
  test)
    flutter pub get --offline >/dev/null 2>&1 || flutter pub get
    flutter analyze --no-pub
    flutter test --no-pub
    ;;
  apk)
    if [[ "$HOST" == local ]]; then
      flutter build apk --release
      cp build/app/outputs/flutter-apk/app-release.apk "dist/Hostdeck-$VERSION.apk"
    else
      rsync -az --delete --exclude build --exclude .dart_tool --exclude ios/Pods --exclude dist \
        --exclude android/.gradle --exclude android/local.properties \
        --exclude android/key.properties --exclude android/keystore ./ "$HOST:$RDIR/"
      ssh "$HOST" "cd ~/$RDIR && export PATH=\$HOME/.local/opt/flutter/bin:\$PATH \
        JAVA_HOME=\$HOME/.local/opt/jdk-21 ANDROID_HOME=\$HOME/Android/Sdk && \
        [ ! -d \"\$JAVA_HOME\" ] && unset JAVA_HOME || true; \
        [ -f android/key.properties ] || echo 'warning: no android/key.properties on the build host, signing with the debug key' >&2; \
        flutter build apk --release"
      scp "$HOST:$RDIR/build/app/outputs/flutter-apk/app-release.apk" "dist/Hostdeck-$VERSION.apk"
    fi
    ls -lh "dist/Hostdeck-$VERSION.apk"
    ;;
  ios)
    if flutter build ipa --release --no-pub; then
      cp build/ios/ipa/*.ipa "dist/Hostdeck-$VERSION.ipa" && ls -lh "dist/Hostdeck-$VERSION.ipa"
    else
      echo "Signed build failed; building unsigned (open ios/Runner.xcworkspace in Xcode and set your Team to install on a device)." >&2
      flutter build ios --release --no-codesign --no-pub
    fi
    ;;
  ios-sim)
    flutter build ios --simulator --debug --no-pub
    ;;
  *)
    sed -n '2,8p' "$0"
    ;;
esac
