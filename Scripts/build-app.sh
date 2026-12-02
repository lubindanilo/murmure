#!/usr/bin/env bash
# Construit build/Ramage.app à partir du package Swift.
# Usage : Scripts/build-app.sh [debug|release]   (release par défaut)
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Ramage.app"
VERSION="$(cat "$ROOT/VERSION" 2>/dev/null || echo 0.1.0)"
# Identité de signature : "-" (ad hoc) par défaut, ou "Developer ID Application: …" pour distribuer.
SIGN_ID="${MURMURE_SIGN_IDENTITY:--}"
KC_ARGS=()
[ -n "${MURMURE_KEYCHAIN:-}" ] && KC_ARGS=(--keychain "$MURMURE_KEYCHAIN")

cd "$ROOT"
# Command Line Tools 27.2 : le SDK 27 fait de @State une macro dont le plugin (SwiftUIMacros) n'est livré
# qu'avec Xcode. Sans Xcode, on compile avec le SDK 26 s'il est là. La CI (Xcode) n'est pas concernée.
CLT=/Library/Developer/CommandLineTools
if [ -z "${SDKROOT:-}" ] && [ "$(xcode-select -p 2>/dev/null)" = "$CLT" ] \
   && ! ls "$CLT/usr/lib/swift/host/plugins" 2>/dev/null | grep -q SwiftUIMacros \
   && [ -d "$CLT/SDKs/MacOSX26.sdk" ]; then
  export SDKROOT="$CLT/SDKs/MacOSX26.sdk"
  echo "SDK : $SDKROOT (plugin SwiftUIMacros absent des Command Line Tools)"
fi
swift build -c "$CONFIG" --arch arm64
BIN="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
# Le produit Swift s'appelle toujours Murmure (nom interne) ; l'exécutable livré s'appelle Ramage.
cp "$BIN/Murmure" "$APP/Contents/MacOS/Ramage"

# Framework llama.cpp (dynamique) et bundles de ressources des dépendances.
cp -R "$BIN/llama.framework" "$APP/Contents/Frameworks/"
for bundle in "$BIN"/*.bundle; do
  [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Ramage" 2>/dev/null || true
# Illustrations de l'interface : le ruban fixe et ses images en mouvement.
cp "$ROOT/Resources/Ribbon.png" "$APP/Contents/Resources/Ribbon.png"
cp "$ROOT/Resources/RibbonMotion.webp" "$APP/Contents/Resources/RibbonMotion.webp"
cp -R "$ROOT/Resources/Sounds" "$APP/Contents/Resources/"
# Textes des autorisations macOS en français et en anglais.
cp -R "$ROOT/Resources/fr.lproj" "$ROOT/Resources/en.lproj" "$APP/Contents/Resources/"

if [ -f "$ROOT/Resources/AppIcon.png" ] && command -v iconutil >/dev/null; then
  ICONSET="$ROOT/build/AppIcon.iconset"; rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$ROOT/Resources/AppIcon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$ROOT/Resources/AppIcon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Ramage</string>
  <key>CFBundleDisplayName</key><string>Ramage</string>
  <key>CFBundleIdentifier</key><string>com.ramage-ai.Ramage</string>
  <key>CFBundleExecutable</key><string>Ramage</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>fr</string>
  <key>CFBundleLocalizations</key><array><string>fr</string><string>en</string></array>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Ramage écoute votre voix pendant que vous maintenez la touche de dictée.</string>
  <key>NSAppleEventsUsageDescription</key><string>Ramage lit l'adresse de l'onglet actif pour activer le mode associé à un site.</string>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>com.ramage-ai.Ramage</string>
    <key>CFBundleURLSchemes</key><array><string>murmure</string></array>
  </dict></array>
  <key>NSSpeechRecognitionUsageDescription</key><string>Ramage utilise la reconnaissance vocale d'Apple si vous choisissez ce modèle.</string>
</dict>
</plist>
PLIST

# Signature : runtime durci + entitlements (micro, réseau) pour la notarisation.
# La notarisation exige l'horodatage sécurisé d'Apple ; la signature ad hoc s'en passe.
TS=--timestamp; [ "$SIGN_ID" = "-" ] && TS=--timestamp=none
codesign --force --sign "$SIGN_ID" ${KC_ARGS[@]+"${KC_ARGS[@]}"} "$TS" "$APP/Contents/Frameworks/llama.framework"
codesign --force --sign "$SIGN_ID" ${KC_ARGS[@]+"${KC_ARGS[@]}"} --options runtime "$TS" \
  --entitlements "$ROOT/Resources/Murmure.entitlements" "$APP"

echo "OK : $APP"
