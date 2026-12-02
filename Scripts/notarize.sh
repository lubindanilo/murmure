#!/usr/bin/env bash
# Notarise build/Ramage.app auprès d'Apple, agrafe le ticket et vérifie Gatekeeper.
# Usage : Scripts/notarize.sh [chemin/vers/Ramage.app]
# Prérequis (une fois par Mac) : un profil notarytool dans le trousseau, créé avec
#   xcrun notarytool store-credentials ramage-notary --apple-id <compte> --team-id 4GQ88H95N3
# L'app doit être signée Developer ID, avec runtime durci et horodatage (Scripts/build-app.sh le fait).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/build/Ramage.app}"
PROFILE="${RAMAGE_NOTARY_PROFILE:-ramage-notary}"
ZIP="$(mktemp -d)/Ramage-notarize.zip"

codesign --verify --deep --strict "$APP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "Envoi à Apple (quelques minutes)…"
OUT="$(xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait --output-format json)"
echo "$OUT"
ID="$(printf '%s' "$OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))')"
STATUS="$(printf '%s' "$OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",""))')"
if [ "$STATUS" != "Accepted" ]; then
  echo "Notarisation refusée ($STATUS). Journal :" >&2
  [ -n "$ID" ] && xcrun notarytool log "$ID" --keychain-profile "$PROFILE" >&2
  exit 1
fi

xcrun stapler staple "$APP"
spctl -a -vv -t exec "$APP"
echo "Notarisé : $APP"
