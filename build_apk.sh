#!/bin/bash
# Mashify APK baniye "Mashify-<version>.apk" nam e Desktop/ba project folder e rakhe.
# Chalao:  bash build_apk.sh
set -e
cd "$(dirname "$0")"
VER=$(grep -m1 '^version:' pubspec.yaml | sed 's/version:[[:space:]]*//; s/+.*//')
flutter build apk --release
OUT="Mashify-$VER.apk"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT"
echo "✅ $(pwd)/$OUT"
