#!/bin/bash
# Sur — Android e NewPipe Extractor jure dey
# Project folder theke chalao:  bash setup_newpipe.sh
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

# ---------- ProGuard (shrink chalu thakleo jeno bhange na) ----------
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
