# Publicités Meta : ne toucher que des utilisateurs de Mac

Note du 3 décembre 2026, à relire avant de lancer les premières publicités de Ramage.
Les menus de Meta changent souvent : vérifier dans Ads Manager avant d'appliquer.

## Le constat

Meta ne permet pas de cibler macOS ni un modèle d'ordinateur (MacBook, iMac).

- Sur mobile seulement : section Placements puis « Appareils mobiles et systèmes
  d'exploitation spécifiques » (iOS ou Android, modèles précis, versions, Wi-Fi seul).
- Sur ordinateur : on peut seulement choisir les emplacements ordinateur, sans
  filtre Mac ou Windows.

Une partie du budget touchera donc toujours des personnes sur Windows ou sur téléphone.
Le but : que ces personnes ne cliquent pas, et que Meta apprenne seul à trouver des
utilisateurs de Mac.

## Le plan

1. Une publicité qui ne parle qu'aux utilisateurs de Mac
   - « Pour Mac » dans la première seconde et dans le titre : « La dictée vocale pour Mac ».
   - Un vrai écran de Mac (barre de menus, Dock) : un utilisateur Windows ne clique pas.

2. Optimiser sur l'achat ou l'essai, jamais sur le clic
   - Pixel + API Conversions, objectif de campagne = achat (ou début d'essai).
   - Meta apprend alors à montrer la publicité aux profils qui convertissent, donc aux
     utilisateurs de Mac. Optimiser sur le clic, c'est payer des clics venus de Windows.

3. Resserrer avec ce qui existe
   - Appareils mobiles : exclure Android, garder iOS (possesseur d'iPhone = souvent un Mac).
   - Sur le site, envoyer un événement Pixel MacVisitor quand le visiteur est sur macOS.
     Créer une audience similaire (lookalike) à partir des acheteurs ou de ces visiteurs.
   - Créer une audience des visiteurs Windows et l'exclure.

4. Ne pas perdre les autres visiteurs (page d'arrivée qui détecte le système)
   - Sur iPhone : « Recevoir le lien sur mon Mac » avec une adresse e-mail. Beaucoup
     verront la publicité sur leur téléphone.
   - Sur Windows : liste d'attente.

5. Le canal le plus précis : les recherches Google
   - Publicités sur « dictée vocale mac », « dicter texte mac », « alternative dictée
     macOS » : la personne a dit elle-même qu'elle est sur Mac. Souvent plus rentable
     que Meta pour ce type d'outil.

## Si un ciblage strict par macOS devient nécessaire

Les plateformes programmatiques (The Trade Desk, StackAdapt, DV360) ciblent par
système d'exploitation, mais visent en général des budgets plus importants.
Ne pas supposer que Google Ads ou Microsoft Ads le font sur ordinateur : à vérifier.
