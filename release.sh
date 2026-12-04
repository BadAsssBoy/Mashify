#!/bin/bash
# APK baniye GitHub Release e upload kore dey.
# Chalao:  bash release.sh            (ba)  bash release.sh "Ei version e ki bodleche"
set -e
cd "$(dirname "$0")"

command -v gh >/dev/null || { echo "❌ gh nei. Age chalao: brew install gh"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "❌ gh login nei. Age chalao: gh auth login"; exit 1; }

VER=$(grep -m1 '^version:' pubspec.yaml | sed 's/version:[[:space:]]*//; s/+.*//')
TAG="v$VER"
NOTES="${1:-Mashify $TAG. For educational use only.}"

# Code GitHub e push kora ache kina
if [ -n "$(git status --porcelain)" ]; then
  echo "ℹ️  Uncommitted change ache — commit + push kore nichchi"
  git add .
  git commit -m "Release $TAG"
fi
git push

# APK build
bash build_apk.sh
APK="Mashify-$VER.apk"

# Release (thakle APK replace)
if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" "$APK" --clobber
  echo "✅ $TAG e APK replace hoyeche"
else
  gh release create "$TAG" "$APK" --title "Mashify $TAG" --notes "$NOTES"
fi
gh release view "$TAG" --web >/dev/null 2>&1 || true
echo "✅ Release ready: $TAG"
