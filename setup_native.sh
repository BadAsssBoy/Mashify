#!/bin/bash
# Mashify: Android + iOS native setup (background audio, notification, lock screen)
# Run from the project folder:  bash setup_native.sh
set -e
cd "$(dirname "$0")"

if [ ! -d android ] || [ ! -d ios ]; then
  echo "❌ android/ ba ios/ folder nei. Project er root folder e ei script ta rakho."
  exit 1
fi

# ---------- Android: MainActivity ----------
MA=$(find android/app/src/main -name "MainActivity.kt" | head -1)
if [ -z "$MA" ]; then
  echo "❌ MainActivity.kt pawa jayni."
  exit 1
fi
PKG=$(grep -m1 '^package ' "$MA")
cp "$MA" "$MA.bak"
cat > "$MA" <<EOF
$PKG

import com.ryanheise.audioservice.AudioServiceActivity

class MainActivity : AudioServiceActivity()
EOF
echo "✅ $MA"

# ---------- Android: AndroidManifest.xml ----------
MF=android/app/src/main/AndroidManifest.xml
cp "$MF" "$MF.bak"
cat > "$MF" <<'EOF'
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>

    <application
        android:label="Mashify"
        android:name="${applicationName}"
        android:icon="@mipmap/ic_launcher">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTop"
            android:taskAffinity=""
            android:theme="@style/LaunchTheme"
            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode"
            android:hardwareAccelerated="true"
            android:windowSoftInputMode="adjustResize">
            <meta-data
                android:name="io.flutter.embedding.android.NormalTheme"
                android:resource="@style/NormalTheme"/>
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity>

        <!-- Background audio + notification controls -->
        <service
            android:name="com.ryanheise.audioservice.AudioService"
            android:foregroundServiceType="mediaPlayback"
            android:exported="true">
            <intent-filter>
                <action android:name="android.media.browse.MediaBrowserService"/>
            </intent-filter>
        </service>

        <receiver
            android:name="com.ryanheise.audioservice.MediaButtonReceiver"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MEDIA_BUTTON"/>
            </intent-filter>
        </receiver>

        <meta-data
            android:name="flutterEmbedding"
            android:value="2"/>
    </application>

    <queries>
        <intent>
            <action android:name="android.intent.action.PROCESS_TEXT"/>
            <data android:mimeType="text/plain"/>
        </intent>
    </queries>
</manifest>
EOF
echo "✅ $MF"

# ---------- iOS: Info.plist ----------
PL=ios/Runner/Info.plist
PB=/usr/libexec/PlistBuddy
cp "$PL" "$PL.bak"
$PB -c "Delete :UIBackgroundModes" "$PL" 2>/dev/null || true
$PB -c "Add :UIBackgroundModes array" "$PL"
$PB -c "Add :UIBackgroundModes:0 string audio" "$PL"
$PB -c "Set :CFBundleDisplayName Mashify" "$PL" 2>/dev/null || $PB -c "Add :CFBundleDisplayName string Mashify" "$PL"
echo "✅ $PL"

echo ""
echo "🎉 Setup shesh. Purono file gulo .bak name e rakha ache."
echo "Ekhon chalao:  flutter run --release"
