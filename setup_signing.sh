#!/bin/bash
# Mashify er jonno nijer release key banay ar APK sign kora set kore.
# Chalao:  cd ~/Desktop/Mashify && bash setup_signing.sh
set -e
cd "$(dirname "$0")"

G=android/app/build.gradle.kts
[ -f "$G" ] || { echo "❌ $G pawa jayni (ei script shudhu .kts er jonno)"; exit 1; }

KEYTOOL=$(command -v keytool || true)
[ -z "$KEYTOOL" ] && [ -x "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool" ] && KEYTOOL="/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool"
[ -z "$KEYTOOL" ] && { echo "❌ keytool pawa jayni. Android Studio install ache kina dekho."; exit 1; }

DIR="$HOME/.mashify"
KS="$DIR/mashify-release.jks"
mkdir -p "$DIR"

if [ ! -f "$KS" ]; then
  PASS=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 20)
  "$KEYTOOL" -genkeypair -v -keystore "$KS" -alias mashify -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass "$PASS" -keypass "$PASS" -dname "CN=Mashify, O=Mashify, C=BD" >/dev/null 2>&1
  cat > "$DIR/key.properties.txt" <<EOP
storePassword=$PASS
keyPassword=$PASS
keyAlias=mashify
storeFile=$KS
EOP
  chmod 600 "$DIR/key.properties.txt" "$KS"
  echo "🔑 Notun key bananu hoyeche: $KS"
else
  echo "🔑 Age er key e use korchi: $KS"
fi
[ -f "$DIR/key.properties.txt" ] || { echo "❌ $DIR/key.properties.txt nei (password hariyeche?)"; exit 1; }
cp "$DIR/key.properties.txt" android/key.properties

# build.gradle.kts e signing boshano
if ! grep -q "Mashify release signing" "$G"; then
  cp "$G" "$G.bak3"
  python3 - "$G" <<'PY'
import sys,re
p=sys.argv[1]
s=open(p).read()
imports='''import java.io.FileInputStream
import java.util.Properties

'''
props='''
// ---- Mashify release signing ----
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) load(FileInputStream(f))
}
'''
# plugins {} block er pore boshate hobe (Gradle er niyom)
m=re.search(r"plugins\s*\{.*?\n\}\n", s, re.S)
if m:
    s=imports+s[:m.end()]+props+s[m.end():]
else:
    s=imports+props+s
sc='''    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it as String) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

'''
i=s.index("    buildTypes {")
s=s[:i]+sc+s[i:]
s=s.replace('signingConfig = signingConfigs.getByName("debug")','signingConfig = signingConfigs.getByName("release")')
open(p,'w').write(s)
PY
  echo "✅ build.gradle.kts update hoyeche (backup: $G.bak3)"
else
  echo "ℹ️  build.gradle.kts e age thekei signing ache"
fi

# git e key jeno na jay
touch .gitignore
for l in "android/key.properties" "*.jks" "*.keystore" "*.bak2" "*.bak3"; do
  grep -qxF "$l" .gitignore || echo "$l" >> .gitignore
done

grep -n 'signingConfig' "$G"
echo ""
echo "🎉 Ready. Ekhon: flutter clean && flutter build apk --release"
echo "⚠️  Key backup rakho: $DIR (hariye gele update dewa jabe na)"
