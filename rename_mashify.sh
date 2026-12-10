#!/bin/bash
# Renames the app to "Mashify" (Android + iOS). Run from the project folder:  bash rename_mashify.sh
set -e
cd "$(dirname "$0")"
MF=android/app/src/main/AndroidManifest.xml
perl -0pi -e 's/(<application\s[^>]*?android:label=")[^"]*(")/${1}Mashify${2}/s' "$MF"
grep -n 'android:label' "$MF"
PL=ios/Runner/Info.plist
PB=/usr/libexec/PlistBuddy
for k in CFBundleDisplayName CFBundleName; do
  $PB -c "Set :$k Mashify" "$PL" 2>/dev/null || $PB -c "Add :$k string Mashify" "$PL"
done
echo "✅ Nam Mashify hoye geche"
