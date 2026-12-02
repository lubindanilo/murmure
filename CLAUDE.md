# Ramage : consignes

Produit, ton et décisions : voir `PRODUCT.md`.

## Publier une version : toujours notariser avant

Aucune version ne sort sans être notarisée par Apple. Jamais d'app signée ad hoc ou non notarisée en téléchargement.

1. Construire signé Developer ID :
   `MURMURE_SIGN_IDENTITY="Developer ID Application: HYPERSTACK (4GQ88H95N3)" Scripts/build-app.sh`
2. Notariser et agrafer le ticket : `Scripts/notarize.sh` (profil notarytool `ramage-notary` du trousseau).
3. Seulement ensuite, faire le zip et le DMG à partir de cette app notarisée.
4. Publier avec `Scripts/publish-release.sh`, qui refuse tout zip ou DMG dont l'app n'est pas notarisée.
   Ne jamais contourner ce contrôle.

Identifiant de l'app : `com.ramage-ai.Ramage`. Les identifiants et noms visibles de l'app ne citent pas Hyperstack.
La clé privée du certificat reste hors du dépôt (dans `~/Documents/Ramage-signature/` sur le Mac de Lubin).
