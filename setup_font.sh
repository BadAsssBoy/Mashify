#!/bin/bash
# Figtree font (Spotify er moto look) download kore pubspec e boshay.
# Chalao: cd ~/Desktop/Mashify && bash setup_font.sh
set -e
cd "$(dirname "$0")"
mkdir -p assets/fonts
BASE="https://cdn.jsdelivr.net/npm/@expo-google-fonts/figtree"
declare -a W=("400Regular:400" "500Medium:500" "600SemiBold:600" "700Bold:700" "800ExtraBold:800" "900Black:900")
for e in "${W[@]}"; do
  n="${e%%:*}"
  if [ ! -s "assets/fonts/Figtree_$n.ttf" ]; then
    curl -fsSL "$BASE/$n/Figtree_$n.ttf" -o "assets/fonts/Figtree_$n.ttf" || { echo "❌ $n download hoy nai"; rm -f "assets/fonts/Figtree_$n.ttf"; exit 1; }
  fi
  echo "✅ $n ($(wc -c < assets/fonts/Figtree_$n.ttf) bytes)"
done
if ! grep -q "family: Figtree" pubspec.yaml; then
python3 - <<'PY'
import re
s=open('pubspec.yaml').read()
block="""  fonts:
    - family: Figtree
      fonts:
        - asset: assets/fonts/Figtree_400Regular.ttf
          weight: 400
        - asset: assets/fonts/Figtree_500Medium.ttf
          weight: 500
        - asset: assets/fonts/Figtree_600SemiBold.ttf
          weight: 600
        - asset: assets/fonts/Figtree_700Bold.ttf
          weight: 700
        - asset: assets/fonts/Figtree_800ExtraBold.ttf
          weight: 800
        - asset: assets/fonts/Figtree_900Black.ttf
          weight: 900
"""
s=s.replace("  uses-material-design: true\n","  uses-material-design: true\n"+block,1)
open('pubspec.yaml','w').write(s)
PY
fi
flutter pub get
echo "🎉 Font ready. Ekhon: flutter run --release"
