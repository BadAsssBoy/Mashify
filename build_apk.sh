#!/bin/bash
# Builds the APK as "Mashify-<version>.apk" and puts it on the Desktop or in the project folder.
# Run:  bash build_apk.sh
set -e
cd "$(dirname "$0")"
VER=$(grep -m1 '^version:' pubspec.yaml | sed 's/version:[[:space:]]*//; s/+.*//')
flutter build apk --release
OUT="Mashify-$VER.apk"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT"
echo "✅ $(pwd)/$OUT"
