#!/usr/bin/env bash
# Notarise Ramage.app (ou Ramage.dmg) auprès d'Apple, agrafe le ticket et vérifie Gatekeeper.
# Usage : Scripts/notarize.sh [chemin/vers/Ramage.app | chemin/vers/Ramage.dmg]
# Identifiants, au choix :
#   - sur un Mac : un profil notarytool dans le trousseau, créé une fois avec
#       xcrun notarytool store-credentials ramage-notary --apple-id <compte> --team-id 4GQ88H95N3
#   - en CI : NOTARY_APPLE_ID et NOTARY_PASSWORD (mot de passe d'app) dans l'environnement.
# L'app doit être signée Developer ID, avec runtime durci et horodatage (Scripts/build-app.sh le fait).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="${1:-$ROOT/build/Ramage.app}"
if [ -n "${NOTARY_PASSWORD:-}" ]; then
  AUTH=(--apple-id "$NOTARY_APPLE_ID" --team-id "${NOTARY_TEAM_ID:-4GQ88H95N3}" --password "$NOTARY_PASSWORD")
else
  AUTH=(--keychain-profile "${RAMAGE_NOTARY_PROFILE:-ramage-notary}")
fi

codesign --verify --deep --strict "$TARGET"
case "$TARGET" in
  *.dmg) UPLOAD="$TARGET" ;;
  *) UPLOAD="$(mktemp -d)/Ramage-notarize.zip"; ditto -c -k --keepParent "$TARGET" "$UPLOAD" ;;
esac

echo "Envoi à Apple (quelques minutes)…"
OUT="$(xcrun notarytool submit "$UPLOAD" "${AUTH[@]}" --wait --output-format json)"
echo "$OUT"
field() { printf '%s' "$OUT" | python3 -c "import json,sys; print(json.load(sys.stdin).get('$1',''))"; }
if [ "$(field status)" != "Accepted" ]; then
  echo "Notarisation refusée ($(field status)). Journal :" >&2
  [ -n "$(field id)" ] && xcrun notarytool log "$(field id)" "${AUTH[@]}" >&2
  exit 1
fi

xcrun stapler staple "$TARGET"
case "$TARGET" in
  *.dmg) spctl -a -vv -t open --context context:primary-signature "$TARGET" ;;
  *) spctl -a -vv -t exec "$TARGET" ;;
esac
echo "Notarisé : $TARGET"
