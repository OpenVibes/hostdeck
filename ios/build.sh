#!/bin/sh
# Builds and tests the native Swift + SwiftUI Hostdeck iOS / iPadOS app.
# Usage:
#   ./build.sh test      # embeds ../agent and runs `swift test` on HostdeckKit
#   ./build.sh ios       # builds iOS device app (unsigned Release, or signed archive if DEVELOPMENT_TEAM is set)
#   ./build.sh ios-sim   # builds for iOS Simulator (-sdk iphonesimulator)
set -e
cd "$(dirname "$0")"
VERSION=0.2.0
MODE="${1:-ios}"

python3 gen-agent.py

ensure_icons() {
  if [ ! -f "Assets.xcassets/AppIcon.appiconset/Icon-1024.png" ]; then
    python3 make-icons.py
  fi
}

case "$MODE" in
  test)
    swift test
    ;;

  ios)
    ensure_icons
    mkdir -p dist
    if [ -n "${DEVELOPMENT_TEAM:-}" ]; then
      xcodebuild \
        -project Hostdeck.xcodeproj \
        -scheme Hostdeck \
        -configuration Release \
        -sdk iphoneos \
        -derivedDataPath DerivedData \
        DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
        -archivePath "dist/Hostdeck.xcarchive" \
        archive
    else
      xcodebuild \
        -project Hostdeck.xcodeproj \
        -scheme Hostdeck \
        -configuration Release \
        -sdk iphoneos \
        -derivedDataPath DerivedData \
        CODE_SIGNING_ALLOWED=NO \
        build
      APP_PATH="DerivedData/Build/Products/Release-iphoneos/Hostdeck.app"
      if [ -d "$APP_PATH" ]; then
        rm -rf "dist/Hostdeck.app" "dist/Payload" "dist/Hostdeck-$VERSION-unsigned.ipa"
        cp -R "$APP_PATH" "dist/Hostdeck.app"
        mkdir -p "dist/Payload"
        cp -R "$APP_PATH" "dist/Payload/Hostdeck.app"
        (cd dist && zip -qr "Hostdeck-$VERSION-unsigned.ipa" Payload && rm -rf Payload)
        ls -lh dist
      fi
    fi
    ;;

  ios-sim)
    ensure_icons
    xcodebuild \
      -project Hostdeck.xcodeproj \
      -scheme Hostdeck \
      -configuration Release \
      -sdk iphonesimulator \
      -derivedDataPath DerivedData \
      CODE_SIGNING_ALLOWED=NO \
      build
    ;;

  *)
    echo "Usage: $0 [test|ios|ios-sim]" >&2
    exit 1
    ;;
esac
