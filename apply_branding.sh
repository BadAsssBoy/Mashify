#!/bin/bash
# Mashify branding: package nam, logo, notification icon, home screen shortcut.
# Project folder theke chalao:  bash apply_branding.sh
set -e
cd "$(dirname "$0")"
NEW="com.mashify.app"

G=$(ls android/app/build.gradle.kts android/app/build.gradle 2>/dev/null | head -1)
[ -z "$G" ] && { echo "❌ android/app/build.gradle pawa jayni"; exit 1; }
OLD=$(grep -m1 -E 'applicationId|namespace' "$G" | sed -E 's/.*["'"'"']([^"'"'"']+)["'"'"'].*/\1/')
echo "Package: $OLD -> $NEW"

# ---------- Android package ----------
if [ "$OLD" != "$NEW" ]; then
  grep -rl --include=*.gradle --include=*.kts --include=*.xml --include=*.kt --include=*.java "$OLD" android/app/src android/app/build.gradle* 2>/dev/null \
    | while read -r f; do sed -i.bak "s/$OLD/$NEW/g" "$f"; rm -f "$f.bak"; done
  OLDDIR="android/app/src/main/kotlin/$(echo $OLD | tr . /)"
  NEWDIR="android/app/src/main/kotlin/$(echo $NEW | tr . /)"
  if [ -d "$OLDDIR" ]; then
    mkdir -p "$NEWDIR"
    mv "$OLDDIR"/*.kt "$NEWDIR"/ 2>/dev/null || true
    # khali purono folder gulo muche felo
    rmdir "$OLDDIR" 2>/dev/null || true
    rmdir "$(dirname "$OLDDIR")" 2>/dev/null || true
  fi
fi

# ---------- iOS bundle id ----------
PB=ios/Runner.xcodeproj/project.pbxproj
if [ -f "$PB" ]; then
  perl -pi -e 's/com\.example\.ytAudioPlayer/com.mashify.app/g; s/com\.example\.yt_audio_player/com.mashify.app/g' "$PB"
fi

# ---------- Notification icon ----------
mkdir -p android/app/src/main/res/drawable
cp android_newpipe/res/ic_notification.png android/app/src/main/res/drawable/ic_notification.png
echo "✅ notification icon"

# ---------- Kotlin (MainActivity + NewPipe + home shortcut) ----------
bash setup_newpipe.sh

# ---------- App icon ----------
flutter pub get
dart run flutter_launcher_icons
flutter clean >/dev/null
echo ""
echo "✅ Sesh. Phone theke purono Mashify uninstall koro (package nam bodleche), tarpor: flutter run --release"
