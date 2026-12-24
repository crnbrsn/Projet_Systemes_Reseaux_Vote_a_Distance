# Projet_Systemes_Reseaux_Vote_a_Distance
# Système de vote en ligne de commande

Projet de Systèmes & Réseaux, Licence 3 Informatique, Université Bourgogne Europe (2026).
Auteurs : BIRSEN Ceren, SALVA Cristian-Tudor.

Système de vote multi-utilisateur écrit en bash et awk, sans base de données :
création de votes, réponses (éventuellement anonymes), résultats, statistiques en PDF,
et gestion des accès concurrents avec flock. Le rapport complet est dans `docs/`.

## Prérequis

Linux, avec `bash`, `awk`, `sed`, `grep`, `flock` (util-linux), `date` et `sha256sum` (GNU coreutils).
Pour `statvote` et `sysvote` : `pdflatex` et les paquets `pgfplots`, `pgf-pie`, `babel-french`.

```sh
sudo apt install texlive-latex-base texlive-latex-extra texlive-pictures texlive-lang-french
```

## Lancement

```sh
chmod +x runvote.sh
./runvote.sh
```

L'invite `vote>` s'affiche. Taper `help` pour la liste des commandes, `quit` pour quitter.

## Commandes

| Commande | Rôle |
|---|---|
| `newvote` | créer un vote |
| `catvote <id\|nom>` | afficher la question et les propositions |
| `lsvote <user\|motif>` | lister les votes d'un auteur ou contenant un motif |
| `repvote [-m] [-a] <id\|nom> <rép>...` | répondre (`-m` : modifier, `-a` : anonyme) |
| `resultvote <id\|nom>` | résultats sous forme d'histogramme |
| `closevote <id\|nom>` | clore un vote (auteur) |
| `editvote <id\|nom>` | modifier un vote sans réponse (auteur) |
| `rmvote <id\|nom>` | supprimer un vote (auteur) |
| `statvote <id\|nom> [<début>/<fin>]` | PDF des statistiques d'un vote |
| `sysvote [<début> <fin>]` | PDF des statistiques du système |

Les données sont créées automatiquement dans `data/` au premier lancement,
et les PDF dans `rapports/`.

## Tests

```sh
./tests.sh
```

55 tests automatiques, exécutés dans un dossier temporaire sans toucher aux vraies données.
EOF
