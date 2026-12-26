# Nae's Profession Guide

Addon pour **WoW Forever** (client 1.60.1, `## Interface: 16001`) : un guide interactif qui monte un métier
du niveau actuel du joueur jusqu'à la cible (300 par défaut) en dépensant **le moins d'or possible, reventes déduites**.

- **Affichage seulement** : l'addon n'achète, ne fabrique, n'apprend et ne déplace rien. Ses boutons changent ce qui
  est affiché ou écrivent où aller dans la discussion. Le code est en clair, sans obscurcissement.
- **Données lues en jeu uniquement** : aucune donnée de site web n'est livrée avec l'addon. Recettes, entraîneurs,
  vendeurs, butins et récompenses de quête sont lus par l'addon pendant que vous jouez (voir « Ce que l'addon apprend »).
- **7 langues** : anglais, français, allemand, espagnol, italien, portugais (Brésil) et russe, selon la langue du client.

## Installation

Copiez les deux dossiers dans `Interface/AddOns/` :

| Dossier | Rôle |
|---|---|
| `NaesProfessionGuide` | le guide : modèle de montée, prix, optimisation, fenêtre, info-bulles |
| `NaesProfessionGuide_Data` | les gros jeux de données (recettes, vendeurs, butins), **chargé à la demande** (`LoadOnDemand`) |

Sources de prix facultatives (lues dans cet ordre) : TradeSkillMaster, Forever Profiteer, Auctionator. Sans elles,
seuls les prix des marchands sont connus.

## Utilisation

1. Ouvrez la fenêtre de votre métier (le guide retient le dernier ouvert, ou `/npg prof couture`).
2. `/npg` affiche le guide : l'étape en cours en haut, puis toutes les étapes « crafte N × X de A à B »
   avec coût brut, revente estimée et coût net, et les formations (Compagnon, Expert, Artisan) à leur place.
3. Onglet **Liste de courses** : quantités à acheter compte tenu des sacs et de la banque, où acheter
   (hôtel des ventes, vendeur, à fabriquer, à récolter) et **prix maximum à payer** (au-delà, une autre recette
   devient moins chère sur les mêmes points).
4. Le plan est recalculé à chaque point gagné (`SKILL_LINES_CHANGED`) et à chaque craft.

Trois plans sont calculés et comparés en haut de la fenêtre : **Économique** (avec revente), **Sans revente**,
**Le plus rapide** (le moins de crafts).

### Commandes

| Commande | Effet |
|---|---|
| `/npg` | afficher / masquer le guide |
| `/npg prof <nom>` | choisir le métier |
| `/npg target <n>` | compétence visée (300 par défaut) |
| `/npg mode cheap\|noresale\|fast` | plan affiché |
| `/npg bags on\|off` | compter ce qui est dans les sacs et la banque comme gratuit |
| `/npg resale on\|off` | déduire la revente attendue |
| `/npg gather on\|off`, `/npg gold <po/h>`, `/npg rate <objet> <unités/h>` | récolter soi-même, valorisé en or par heure |
| `/npg hard allow\|penalize\|exclude [po]` | recettes de butin, quête ou réputation : autorisées, pénalisées ou exclues |
| `/npg missing` | recettes manquantes du plan et où les obtenir (PNJ et zone) |
| `/npg perf [run\|reset]` | temps du calcul en tâche de fond |
| `/npg data`, `/npg reset`, `/npg recalc`, `/npg help` | données lues, remise à zéro du suivi des dépenses, recalcul, aide |

## Comment le coût est calculé

**Modèle de montée.** Une recette est orange (1 point sûr), jaune, verte ou grise (0). Entre le jaune et le gris,
la chance d'un point est `(gris − compétence) / (gris − jaune)` ; le nombre de crafts attendu pour un point est son
inverse. Les seuils sont appris de ce que la fenêtre du métier affiche à chaque compétence (chaque couleur vue
resserre un encadrement) ; tant qu'un seuil n'est pas encadré, il est estimé (apprentissage + 25 / 37 / 50) et l'étape
est marquée d'un `*`.

**Obtenir une recette.** Connue (API du métier) : 0. Sinon le moins cher entre entraîneur (prix), vendeur (prix,
faction, stock limité signalé) et hôtel des ventes (prix, disponibilité). Butin, quête ou réputation : « difficile »,
pénalisée, exclue ou autorisée selon `/npg hard`. Le prix d'une recette n'est compté qu'une fois dans un plan.

**Composants.** Mélange le moins cher, unité par unité, entre : sacs et banque (0, en option), ce qu'une étape
précédente a fabriqué, vendeur (prix fixe), hôtel des ventes (prix **et quantité en vente** : au-delà de la quantité,
la source n'est plus disponible ; si la source de prix ne donne pas de quantité, 20 unités sont supposées puis +50 %),
fabrication récursive (barres, rouleaux… jusqu'à 3 niveaux), récolte valorisée en or par heure (en option).

**Revente.** Le meilleur entre hôtel des ventes `(prix − 5 % − dépôt) × taux de vente`, plafonné par les ventes par
jour sur 7 jours, marchand (prix de l'API du jeu), et utilisation dans une étape suivante.
Coût net d'un craft = composants − revente attendue.

**Optimisation.** Programmation dynamique sur les points de compétence : depuis chaque compétence atteinte, chaque
recette utilisable est essayée sur des tranches de points, au coût net attendu (obtention de la recette comprise).
Chaque état porte le registre de son chemin (achats, stocks utilisés, objets fabriqués, ventes) : les stocks limités
sont partagés le long du plan, et chaque tranche retenue est rejouée sur ce registre pour donner les coûts affichés.

**Sources de prix.** TSM (`TSM_API.GetCustomPriceValue`, `DBMinBuyout`, quantité via `GetAuctionQuantity`, taux de
vente régional), Forever Profiteer (pas d'API publique : `ForeverProfiteer.Market.Current` et
`ForeverProfiteer.Prices.Sell`, toujours sous `pcall`), Auctionator (`Auctionator.API.v1`), puis prix marchands.
Rien n'est copié : les prix sont demandés au moment du calcul et gardés en mémoire. La source et l'âge de chaque prix
sont affichés dans les info-bulles (TSM ne fournit pas la date de son relevé : « date inconnue »).

## Ce que l'addon apprend en jeu

| Fenêtre ou événement | Données enregistrées |
|---|---|
| Fenêtre du métier (`TRADE_SKILL_*`, `CRAFT_*` pour l'Enchantement) | recettes, composants, quantité produite, couleur à la compétence actuelle, recettes connues |
| Entraîneur | prix et niveau des recettes et des paliers, PNJ, zone |
| Marchand | prix des composants (stock limité ou non), objets de recette (compétence requise, réputation, composants lus dans l'info-bulle) |
| Fenêtre de butin, récompenses de quête | objets de recette : PNJ, zone, quête |

Les données sont partagées entre les personnages du compte. Un nouveau personnage profite de ce qu'un autre a vu.
Une recette jamais vue nulle part ne peut pas être proposée.

## Technique

- Calculs en tâche de fond par coroutines : 4 ms de travail par image au plus (avec 1 ms de marge), aucune tranche
  au-delà de 16 ms. `/npg perf` affiche la tranche la plus longue, l'image la plus chargée et les dépassements ;
  `/npg perf run` relance un calcul et affiche le rapport à la fin.
  Mesure hors jeu (Lua 5.1, 160 recettes, de 8 à 300, trois plans) : ≈ 1 s de travail réparti sur ≈ 325 images,
  tranche maximale ≈ 3,5 ms.
- Valeurs « secrètes » de l'API (en instance notamment) : détectées par `issecretvalue` et ignorées.
- Suivi des dépenses réelles par `hooksecurefunc` sur les fonctions d'achat du jeu (lecture seule) : achats chez un
  marchand et à l'hôtel des ventes d'objets de la liste de courses, et formations du métier. L'écart avec la dépense
  prévue jusqu'à la compétence actuelle est affiché en bas de la fenêtre.

## Tests hors jeu

Lua 5.1 et une API du jeu simulée (`tests/wowmock.lua`) :

```bash
lua5.1 tests/run.lua
```

Couverts : modèle de montée, apprentissage des seuils, choix de la recette, coût d'obtention, recettes difficiles,
faction, plan rapide, stocks limités (quantité à l'hôtel des ventes, partage entre étapes, sacs), composants
fabriqués, récolte, revente (formule, plafond de ventes, marchand, réutilisation), tâche de fond, langues, sources
de prix (priorité, erreurs, valeurs secrètes), scanners, planificateur, fenêtre, info-bulles, suivi, commandes.

## Limites connues

- Les seuils de couleur non encore observés sont estimés ; le plan se précise à mesure que vous montez.
- Les composants d'une recette jamais vue dans une fenêtre de métier ne sont connus que si l'info-bulle de l'objet de
  recette les liste et que ces composants ont déjà été vus (noms).
- Recettes de l'entraîneur : leur coût et leur compétence sont lus ; leurs composants ne le sont que si le client
  expose `GetTrainerServiceNumReagents`.
- Les ventes réelles (courrier de l'hôtel des ventes) ne sont pas suivies : l'écart porte sur les dépenses.
- Coûts et niveaux des paliers de formation : valeurs par défaut tant qu'un entraîneur n'a pas été visité.
