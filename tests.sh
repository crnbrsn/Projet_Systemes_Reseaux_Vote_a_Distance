#!/bin/bash
# tests.sh : jeu de tests automatique du système de vote
# Usage : ./tests.sh   (à lancer dans le dossier qui contient runvote.sh)
# Les tests tournent dans un dossier temporaire : les vraies données ne sont pas touchées.

SCRIPT="$(pwd)/runvote.sh"                  # chemin absolu du script à tester (on va changer de dossier ensuite)
if [ ! -f "$SCRIPT" ]; then                 # si runvote.sh n'existe pas dans le dossier courant...
    echo "runvote.sh introuvable dans $(pwd)"   # ...on prévient l'utilisateur
    exit 1                                  # et on arrête avec un code d'erreur
fi                                          # fin du test d'existence

TMP=$(mktemp -d)                            # crée un dossier temporaire vide au nom unique
cd "$TMP" || exit 1                         # on s'y place ; si cd échoue, on arrête (pour ne jamais toucher aux vraies données)

DEMAIN=$(date -d "+1 day" +%F)              # date de demain au format AAAA-MM-JJ (date de fin valide)
HIER=$(date -d "-1 day" +%F)                # date d'hier (date de fin déjà passée, doit être refusée)
ok=0                                        # compteur des tests réussis
ko=0                                        # compteur des tests échoués

# lancer <utilisateur> <ligne1> <ligne2> ... : exécute runvote avec ces lignes au clavier
lancer() {
    user="$1"                               # 1er argument : nom de l'utilisateur à simuler
    shift                                   # on l'enlève : $@ ne contient plus que les lignes à taper
    printf '%s\n' "$@" quit | USER="$user" bash "$SCRIPT" 2>&1   # chaque ligne + "quit" envoyées par un pipe à runvote ; USER est remplacé pour cette exécution seulement ; 2>&1 récupère aussi les erreurs
}

# verifier <description> <texte attendu> <sortie obtenue>
verifier() {
    if grep -qF -- "$2" <<< "$3"; then      # cherche le texte attendu ($2) tel quel (-F : pas de regex) dans la sortie ($3) ; -- protège un texte qui commencerait par -
        echo "  [OK]    $1"                 # trouvé : test réussi
        ok=$((ok + 1))                      # on incrémente le compteur de réussites
    else                                    # pas trouvé :
        echo "  [ÉCHEC] $1"                 # test échoué
        echo "          attendu : $2"       # on affiche ce qu'on attendait
        echo "          obtenu  : $(head -3 <<< "$3" | tr '\n' ' ')"   # et les 3 premières lignes obtenues, mises sur une seule ligne
        ko=$((ko + 1))                      # on incrémente le compteur d'échecs
    fi                                      # fin du if
}

echo "1. Création de votes (newvote)"       # titre de la catégorie
s=$(lancer ceren newvote cours "Avez-vous compris ?" "Oui; Un peu ;Non" n "$DEMAIN")   # ceren crée un vote simple (n = pas multiple), avec des espaces autour des ;
verifier "création d'un vote simple" "Vote créé : id=1" "$s"                            # premier vote : il doit recevoir l'id 1
s=$(lancer ceren newvote langages "Quels langages ?" "Bash;Awk;Python" o "$DEMAIN")    # vote à choix multiple (o)
verifier "création d'un vote multiple" "Vote créé : id=2" "$s"                         # id suivant : 2
s=$(lancer cristian newvote cours "Autre question" "A;B" n "$DEMAIN")                  # cristian réutilise le nom "cours"
verifier "nom déjà utilisé refusé" "existe déjà" "$s"                                  # doit être refusé : le nom doit être unique
s=$(lancer ceren newvote vide "" "A;B" n "$DEMAIN")                                    # question vide ("")
verifier "champ vide refusé" "obligatoires" "$s"                                       # doit être refusé : tous les champs sont obligatoires
s=$(lancer ceren newvote mauvaisedate "Q ?" "A;B" n "01-01-2030")                      # date au format JJ-MM-AAAA
verifier "date au mauvais format refusée" "date invalide" "$s"                         # doit être refusée : format AAAA-MM-JJ attendu
s=$(lancer ceren newvote passe "Q ?" "A;B" n "$HIER")                                  # date de fin = hier
verifier "date passée refusée" "déjà passée" "$s"                                      # doit être refusée

echo "2. Affichage (catvote, lsvote)"       # titre de la catégorie
s=$(lancer cristian "catvote cours")        # affiche le vote "cours"
verifier "catvote affiche les propositions (espaces gardés)" "Un peu" "$s"   # "Un peu" doit apparaître entier (l'espace interne est conservé)
s=$(lancer cristian "lsvote ceren")         # liste les votes de l'auteur ceren
verifier "lsvote par auteur" "Quels langages ?" "$s"   # la question du vote "langages" doit apparaître
s=$(lancer cristian "lsvote introuvable")   # motif qui ne correspond à rien
verifier "lsvote sans résultat" "Aucun" "$s"   # message "Aucun mot ou motif..." attendu

echo "3. Réponses (repvote)"                # titre de la catégorie
s=$(lancer cristian "repvote cours 2")      # cristian vote 2 au vote "cours"
verifier "réponse enregistrée" "Réponse enregistrée" "$s"   # doit être accepté
s=$(lancer cristian "repvote cours 1")      # cristian revote sans -m
verifier "double vote refusé" "déjà voté" "$s"   # doit être refusé
s=$(lancer cristian "repvote -m cours 1")   # même chose avec -m
verifier "modification avec -m" "Réponse modifiée" "$s"   # doit être accepté
s=$(lancer ahmet "repvote -m cours 1")      # ahmet utilise -m alors qu'il n'a jamais voté
verifier "-m sans réponse précédente refusé" "aucune réponse précédente" "$s"   # doit être refusé
s=$(lancer ahmet "repvote cours 1 2")       # deux réponses pour un vote simple
verifier "plusieurs réponses à un vote simple refusées" "une seule réponse" "$s"   # doit être refusé
s=$(lancer ahmet "repvote cours 5")         # le vote n'a que 3 propositions
verifier "numéro de réponse hors limites refusé" "invalide" "$s"   # doit être refusé
s=$(lancer ahmet "repvote cours abc")       # réponse qui n'est pas un nombre
verifier "réponse non numérique refusée" "invalide" "$s"   # doit être refusé
s=$(lancer ahmet "repvote cours 3")         # réponse correcte
verifier "deuxième votant" "Réponse enregistrée" "$s"   # doit être accepté (le vote a maintenant 2 votants)
s=$(lancer ahmet "repvote inconnu 1")       # vote qui n'existe pas
verifier "vote inexistant" "introuvable" "$s"   # doit être refusé
s=$(lancer ceren "repvote langages 1 3")    # deux réponses pour un vote multiple
verifier "vote multiple : deux réponses acceptées" "Réponse enregistrée" "$s"   # doit être accepté

echo "3b. Anonymisation (repvote -a)"       # titre de la catégorie
lancer ceren newvote anon "Question sensible ?" "A;B" n "$DEMAIN" > /dev/null   # crée un vote dédié à ces tests (sortie ignorée)
s=$(lancer zoe "repvote -a anon 1")         # zoe vote de façon anonyme
verifier "réponse anonyme enregistrée" "(anonyme)" "$s"   # le message doit indiquer l'anonymat
if grep -q "zoe" data/reponses.txt; then    # on cherche le nom "zoe" dans le fichier des réponses
    verifier "le nom n'apparaît pas dans reponses.txt" "absent" "zoe trouvé"   # trouvé : on force un échec ("absent" n'est pas dans "zoe trouvé")
else                                        # pas trouvé :
    verifier "le nom n'apparaît pas dans reponses.txt" "x" "x"   # on force une réussite ("x" est dans "x")
fi                                          # fin du if
s=$(lancer zoe "repvote -a anon 2")         # zoe revote anonymement
verifier "double vote anonyme refusé" "déjà voté" "$s"   # doit être refusé : même empreinte
s=$(lancer zoe "repvote anon 2")            # zoe revote, cette fois sous son nom
verifier "vote anonyme puis vote nominatif refusé" "déjà voté" "$s"   # doit être refusé
lancer yann "repvote anon 1" > /dev/null    # yann vote sous son nom
s=$(lancer yann "repvote -a anon 2")        # puis essaie de revoter anonymement
verifier "vote nominatif puis vote anonyme refusé" "déjà voté" "$s"   # doit être refusé
s=$(lancer zoe "repvote -m -a anon 2")      # zoe modifie son vote anonyme
verifier "modification d'un vote anonyme (-m -a)" "Réponse modifiée (anonyme)" "$s"   # doit être accepté
s=$(lancer zoe "repvote -a -m anon 1")      # mêmes options dans l'autre ordre
verifier "options dans l'autre ordre (-a -m)" "Réponse modifiée (anonyme)" "$s"   # doit aussi fonctionner
s=$(lancer ceren "resultvote anon")         # résultats du vote "anon"
verifier "le votant anonyme est compté une seule fois" "(2 votant(s))" "$s"   # zoe + yann = 2 votants, malgré les modifications
lancer ceren "rmvote anon" o > /dev/null    # supprime le vote de test (o = confirmation)

echo "4. Résultats (resultvote)"            # titre de la catégorie
s=$(lancer ceren "resultvote cours")        # résultats du vote "cours"
verifier "nombre de votants" "(2 votant(s))" "$s"   # cristian et ahmet ont voté
verifier "pourcentage calculé" "50.0%" "$s"   # une voix sur deux votants = 50 %

echo " 5. Modification et suppression (editvote, rmvote)"   # titre de la catégorie
s=$(lancer cristian "editvote langages")    # cristian n'est pas l'auteur de "langages"
verifier "editvote par un non-auteur refusé" "seul l'auteur" "$s"   # doit être refusé
s=$(lancer ceren "editvote cours")          # "cours" a déjà des réponses
verifier "editvote refusé si des réponses existent" "modification impossible" "$s"   # doit être refusé
lancer ceren newvote amodifier "Ancienne question ?" "A;B" n "$DEMAIN" > /dev/null   # crée un vote sans réponse
s=$(lancer ceren "editvote amodifier" "Nouvelle question ?" "" "" "")   # nouvelle question ; les 3 autres champs vides = valeurs gardées
verifier "editvote sans réponse accepté" "modifié" "$s"   # doit être accepté
s=$(lancer ceren "catvote amodifier")       # on affiche le vote
verifier "la question a bien changé" "Nouvelle question ?" "$s"   # la nouvelle question doit apparaître
s=$(lancer cristian "rmvote amodifier")     # cristian n'est pas l'auteur
verifier "rmvote par un non-auteur refusé" "seul l'auteur" "$s"   # doit être refusé
s=$(lancer ceren "rmvote amodifier" n)      # l'auteur répond n à la confirmation
verifier "rmvote annulé si on répond n" "annulée" "$s"   # rien ne doit être supprimé
s=$(lancer ceren "rmvote langages" o)       # l'auteur confirme avec o
verifier "rmvote confirmé" "supprimé" "$s"  # le vote doit être supprimé
if grep -q "^2;" data/reponses.txt; then    # reste-t-il des réponses au vote 2 ("langages") ?
    verifier "réponses du vote supprimé effacées" "rien" "il en reste"   # oui : échec forcé
else                                        # non :
    verifier "réponses du vote supprimé effacées" "x" "x"   # réussite forcée
fi                                          # fin du if

echo "6. Fermeture (closevote, fermeture automatique)"   # titre de la catégorie
lancer cristian "closevote cours" > /dev/null   # cristian (non-auteur) essaie de clore "cours"
if grep -q "^1;.*;ouvert$" data/votes.txt; then   # le vote 1 est-il toujours "ouvert" ?
    verifier "closevote par un non-auteur sans effet" "x" "x"   # oui : réussite forcée
else                                        # non :
    verifier "closevote par un non-auteur sans effet" "ouvert" "le vote a été fermé"   # échec forcé
fi                                          # fin du if
lancer ceren "closevote cours" > /dev/null  # l'auteur clôt le vote
s=$(lancer ahmet "repvote -m cours 2")      # ahmet essaie de modifier sa réponse
verifier "réponse refusée sur un vote clos" "terminé" "$s"   # doit être refusé : le vote est fermé
echo "9;expire;ceren;Vieux vote ?;A|B;simple;2020-01-01;2020-01-31;ouvert" >> data/votes.txt   # ajoute à la main un vote "ouvert" dont la date de fin est passée
lancer ceren "help" > /dev/null             # n'importe quelle commande déclenche fermer_votes_expires
s=$(grep "^9;" data/votes.txt)              # on relit la ligne du vote 9
verifier "vote expiré fermé automatiquement" ";fermé" "$s"   # son état doit être passé à "fermé"

echo "7. Statistiques (sysvote)"            # titre de la catégorie
if command -v pdflatex > /dev/null; then    # ces tests n'ont de sens que si pdflatex est installé
    s=$(lancer ceren "sysvote")             # génère un premier PDF
    verifier "PDF généré" "PDF généré" "$s" # le message de succès doit apparaître
    s2=$(lancer ceren "sysvote")            # génère un second PDF juste après
    if [ "$(ls rapports | wc -l)" -ge 2 ]; then   # le dossier rapports doit contenir au moins 2 fichiers
        verifier "noms de PDF uniques" "x" "x"   # oui : le 2e PDF n'a pas écrasé le 1er
    else                                    # non :
        verifier "noms de PDF uniques" "2 fichiers" "$(ls rapports)"   # échec, on affiche le contenu du dossier
    fi                                      # fin du if
else                                        # pdflatex absent :
    echo "  [IGNORÉ] pdflatex non installé" # on signale que ces tests sont sautés
fi                                          # fin du if

echo "8. Concurrence (flock)"               # titre de la catégorie
flock data/.lock -c "sleep 2" &             # en arrière-plan : un autre processus garde le verrou pendant 2 secondes
sleep 0.5                                   # on attend un peu pour être sûr qu'il a bien pris le verrou
debut=$(date +%s)                           # heure de départ, en secondes
s=$(lancer zoe "repvote cours 1")           # zoe lance une commande qui a besoin du verrou
duree=$(( $(date +%s) - debut ))            # durée de la commande
wait                                        # attend la fin du processus en arrière-plan
verifier "message d'attente quand le verrou est pris" "patienter" "$s"   # zoe doit avoir vu le message d'attente
if [ "$duree" -ge 1 ]; then                 # la commande a-t-elle duré au moins 1 seconde ?
    verifier "la commande a attendu la libération du verrou" "x" "x"   # oui : elle a bien attendu
else                                        # non :
    verifier "la commande a attendu la libération du verrou" "attente" "aucune attente"   # échec forcé
fi                                          # fin du if
avant=$(wc -l < data/votes.txt)             # nombre de votes avant le test
for i in $(seq 1 20); do                    # pour i allant de 1 à 20...
    lancer "u$i" newvote "simultane$i" "Q ?" "A;B" n "$DEMAIN" > /dev/null &   # ...un utilisateur différent crée un vote, en arrière-plan (&) : les 20 tournent en même temps
done                                        # fin de la boucle
wait                                        # attend que les 20 processus soient terminés
apres=$(wc -l < data/votes.txt)             # nombre de votes après le test
distincts=$(cut -d';' -f1 data/votes.txt | sort -u | wc -l)   # nombre d'identifiants différents (colonne 1, doublons supprimés par sort -u)
verifier "20 newvote simultanés : 20 votes créés" "$((avant + 20))" "$apres"   # aucune création ne doit être perdue
verifier "20 newvote simultanés : identifiants tous différents" "$apres" "$distincts"   # autant d'id différents que de lignes : aucun doublon

echo "9. Divers"                            # titre de la catégorie
s=$(lancer ceren "help")                    # commande d'aide
verifier "help affiche les commandes" "Commandes disponibles" "$s"   # la liste des commandes doit s'afficher
s=$(lancer ceren "bonjour")                 # commande qui n'existe pas
verifier "commande inconnue" "Commande inconnue" "$s"   # un message d'erreur est attendu

echo "10. Saisies piégées (séparateurs, noms, jokers)"   # titre de la catégorie
s=$(lancer ceren newvote q1 "Oui; ou non ?" "A;B" n "$DEMAIN")   # ; dans la question
verifier "; dans la question refusé" "interdits" "$s"   # doit être refusé : ; est le séparateur des champs
s=$(lancer ceren newvote q2 "Q ?" "A|B;C" n "$DEMAIN")   # | dans une proposition
verifier "| dans une proposition refusé" "interdit" "$s"   # doit être refusé : | sépare les propositions
s=$(lancer ceren newvote q3 "Q ?" "A;;B" n "$DEMAIN")   # proposition vide entre deux ;
verifier "proposition vide refusée" "vide" "$s"   # doit être refusé
s=$(lancer ceren newvote "mon vote" "Q ?" "A;B" n "$DEMAIN")   # nom avec un espace
verifier "nom avec espace refusé" "pas d'espace" "$s"   # doit être refusé : on ne pourrait plus l'appeler
s=$(lancer ceren newvote 42 "Q ?" "A;B" n "$DEMAIN")   # nom uniquement numérique
verifier "nom numérique refusé" "uniquement un nombre" "$s"   # doit être refusé : confusion avec un id
lancer ceren newvote piege "Q ?" "A;B" n "$DEMAIN" > /dev/null   # vote correct pour les tests suivants
s=$(lancer ceren "editvote piege" "Nouvelle; question" "" "" "")   # ; introduit par editvote
verifier "editvote : ; refusé" "interdits" "$s"   # editvote fait les mêmes contrôles que newvote
touch fichier_piege                         # un fichier dans le dossier courant, que * pourrait désigner
s=$(lancer zoe "repvote piege *")           # * comme réponse
verifier "* n'est pas remplacé par des noms de fichiers" "réponse '*' invalide" "$s"   # grâce à set -f, * reste * et est refusé

echo                                        # ligne vide avant le bilan
echo "Résultat : $ok test(s) réussi(s), $ko échec(s)."   # bilan final
cd / && rm -rf "$TMP"                       # on sort du dossier temporaire et on le supprime
[ "$ko" -eq 0 ]                             # code de retour du script : 0 (succès) seulement si aucun test n'a échoué
