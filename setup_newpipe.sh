#!/bin/bash
# Sur: connects the NewPipe Extractor on Android
# Run from the project folder:  bash setup_newpipe.sh
set -e
cd "$(dirname "$0")"

SRC=android_newpipe
if [ ! -f "$SRC/MainActivity.kt" ]; then
  echo "❌ $SRC/ folder pawa jayni. Zip er android_newpipe folder ta project e rakho."
  exit 1
fi

# ---------- Kotlin files ----------
MA=$(find android/app/src/main -name "MainActivity.kt" | head -1)
if [ -z "$MA" ]; then
  echo "❌ MainActivity.kt pawa jayni."
  exit 1
fi
DIR=$(dirname "$MA")
PKG=$(grep -m1 '^package ' "$MA" | sed 's/^package //; s/[[:space:]]*$//')
cp "$MA" "$MA.bak"
sed "s/__PKG__/$PKG/" "$SRC/MainActivity.kt" > "$MA"
sed "s/__PKG__/$PKG/" "$SRC/NewPipeBridge.kt" > "$DIR/NewPipeBridge.kt"
echo "✅ $MA"
echo "✅ $DIR/NewPipeBridge.kt"
sed "s/__PKG__/$PKG/" "$SRC/MashifyFileProvider.kt" > "$DIR/MashifyFileProvider.kt"
echo "✅ $DIR/MashifyFileProvider.kt"

# ---------- In-app update: FileProvider + permission ----------
RES=android/app/src/main/res/xml
mkdir -p "$RES"
cp "$SRC/res/mashify_file_paths.xml" "$RES/mashify_file_paths.xml"
M=android/app/src/main/AndroidManifest.xml
if ! grep -q MashifyFileProvider "$M"; then
  cp "$M" "$M.bak"
  perl -0pi -e 's#</application>#    <provider android:name=".MashifyFileProvider" android:authorities="\$\{applicationId\}.fileprovider" android:exported="false" android:grantUriPermissions="true">\n            <meta-data android:name="android.support.FILE_PROVIDER_PATHS" android:resource="\@xml/mashify_file_paths"/>\n        </provider>\n    </application>#' "$M"
fi
if ! grep -q REQUEST_INSTALL_PACKAGES "$M"; then
  perl -0pi -e 's#(<application)#<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>\n    $1#' "$M"
fi
if ! grep -q REQUEST_IGNORE_BATTERY_OPTIMIZATIONS "$M"; then
  perl -0pi -e 's#(<application)#<uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>\n    $1#' "$M"
fi
if ! grep -q ACCESS_NETWORK_STATE "$M"; then
  perl -0pi -e 's#(<application)#<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>\n    $1#' "$M"
fi
echo "✅ AndroidManifest (update installer + battery + network state)"

# ---------- Gradle ----------
MARK="// ---- Sur: NewPipe Extractor ----"
if [ -f android/app/build.gradle.kts ]; then
  G=android/app/build.gradle.kts
  if ! grep -q "Sur: NewPipe" "$G"; then
    cp "$G" "$G.bak"
    cat >> "$G" <<'EOF'

// ---- Sur: NewPipe Extractor ----
repositories {
    maven { url = uri("https://jitpack.io") }
}

android {
    compileOptions {
        isCoreLibraryDesugaringEnabled = true
    }
    buildTypes {
        getByName("release") {
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

dependencies {
    implementation("com.github.teamnewpipe:NewPipeExtractor:v0.26.5")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
}
EOF
  fi
elif [ -f android/app/build.gradle ]; then
  G=android/app/build.gradle
  if ! grep -q "Sur: NewPipe" "$G"; then
    cp "$G" "$G.bak"
    cat >> "$G" <<'EOF'

// ---- Sur: NewPipe Extractor ----
repositories {
    maven { url 'https://jitpack.io' }
}

android {
    compileOptions {
        coreLibraryDesugaringEnabled true
    }
    buildTypes {
        release {
            minifyEnabled false
            shrinkResources false
        }
    }
}

dependencies {
    implementation 'com.github.teamnewpipe:NewPipeExtractor:v0.26.5'
    implementation 'com.squareup.okhttp3:okhttp:4.12.0'
    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs_nio:2.1.5'
}
EOF
  fi
else
  echo "❌ android/app/build.gradle(.kts) pawa jayni."
  exit 1
fi
echo "✅ $G"

# ---------- ProGuard (so it doesn't break even when shrinking is on) ----------
PG=android/app/proguard-rules.pro
if ! grep -q "Sur: NewPipe" "$PG" 2>/dev/null; then
  cat >> "$PG" <<'EOF'
## Sur: NewPipe Extractor
-keep class org.schabi.newpipe.extractor.** { *; }
-keep class org.mozilla.javascript.** { *; }
-keep class org.mozilla.classfile.ClassFileWriter
-dontwarn org.mozilla.javascript.tools.**
-dontwarn org.mozilla.javascript.**
-dontwarn org.jsoup.**
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn javax.annotation.**
-dontwarn java.beans.**
-dontwarn javax.script.**
-dontwarn jdk.dynalink.**
EOF
fi
echo "✅ $PG"

echo ""
echo "🎉 NewPipe setup shesh. Ekhon chalao:"
echo "   flutter clean && flutter pub get && flutter run --release"

# Liquid Glass (Flutter GPU) flag
M=android/app/src/main/AndroidManifest.xml
if ! grep -q EnableFlutterGPU "$M"; then
  perl -0pi -e 's#(<application[^>]*>)#$1\n        <meta-data android:name="io.flutter.embedding.android.EnableFlutterGPU" android:value="true"/>#' "$M"
fi
