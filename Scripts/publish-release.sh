#!/usr/bin/env bash
# Publie la dernière compilation réussie de main : release sur lubindanilo/murmure-releases
# (binaires publics), puis landing/version.json mis à jour (le site redéploie tout seul).
# Usage : Scripts/publish-release.sh [run-id]
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=lubindanilo/murmure
PUB=lubindanilo/murmure-releases
VERSION=$(cat VERSION)

run=${1:-$(gh run list -R "$REPO" -w build.yml -b main -s success -L 1 --json databaseId -q '.[0].databaseId')}
[ -n "$run" ] || { echo "Aucune compilation réussie" >&2; exit 1; }
sha=$(gh run view "$run" -R "$REPO" --json headSha -q .headSha)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
gh run download "$run" -R "$REPO" -D "$work"
zip=$(find "$work" -name Ramage.zip | head -1)
dir=$(dirname "${zip:-$work/none}")
[ -f "$dir/Ramage.zip" ] && [ -f "$dir/Ramage.dmg" ] || { echo "Artefacts manquants" >&2; exit 1; }

# Consigne : on ne publie qu'une app notarisée par Apple, ticket agrafé (Scripts/notarize.sh), jamais
# une signature ad hoc. On vérifie l'app du zip et celle du DMG, telles que les utilisateurs les reçoivent.
notarized() { xcrun stapler validate -q "$1" >/dev/null 2>&1 && spctl -a -t exec "$1" >/dev/null 2>&1; }
refuse() { echo "Refusé : $1 n'est pas notarisé. Signer en Developer ID, lancer Scripts/notarize.sh, puis refaire le zip et le DMG." >&2; exit 1; }
mkdir -p "$work/zip" "$work/dmg"
ditto -x -k "$dir/Ramage.zip" "$work/zip"
notarized "$work/zip/Ramage.app" || refuse "Ramage.app du zip"
hdiutil attach -nobrowse -readonly -mountpoint "$work/dmg" "$dir/Ramage.dmg" >/dev/null
ok=1; notarized "$work/dmg/Ramage.app" || ok=0
hdiutil detach "$work/dmg" -quiet || true
[ "$ok" = 1 ] || refuse "Ramage.app du DMG"

tag="v$VERSION"
notes="Ramage $VERSION (${sha:0:7})"
# Copies sous l'ancien nom : les liens Murmure.dmg / Murmure.zip déjà diffusés restent valides.
cp "$dir/Ramage.zip" "$dir/Murmure.zip"; cp "$dir/Ramage.dmg" "$dir/Murmure.dmg"
assets=("$dir/Ramage.zip" "$dir/Ramage.dmg" "$dir/Murmure.zip" "$dir/Murmure.dmg")
if gh release view "$tag" -R "$PUB" >/dev/null 2>&1; then
  gh release upload "$tag" "${assets[@]}" -R "$PUB" --clobber
else
  gh release create "$tag" "${assets[@]}" -R "$PUB" --title "Ramage $VERSION" --notes "$notes" --latest
fi

printf '{\n  "version": "%s",\n  "published": "%s"\n}\n' "$VERSION" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > landing/version.json
if ! git diff --quiet landing/version.json 2>/dev/null || ! git ls-files --error-unmatch landing/version.json >/dev/null 2>&1; then
  git add landing/version.json
  git commit -qm "Publier Ramage $VERSION"
  git push -q
fi
echo "Publié : https://github.com/$PUB/releases/tag/$tag"
