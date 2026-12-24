#!/bin/bash
# runvote.sh : système de vote à distance en ligne de commande
# Projet de Systèmes & Réseaux : BIRSEN Ceren, SALVA Cristian-Tudor

#  Initialisation

VOTES="data/votes.txt"                      # fichier des votes : une ligne par vote
REPS="data/reponses.txt"                    # fichier des réponses : une ligne par choix
VERROU="data/.lock"                         # fichier utilisé uniquement pour le verrou flock
ME="$USER"                                  # nom de l'utilisateur courant

# Correction du bug n°4 : sans set -f, "set -- $args" remplacerait * ou ? par des noms de fichiers
set -f                                      # désactive l'expansion des jokers (* ? [ ])

# Correction du bug n°1 : plusieurs comptes Unix partagent les mêmes fichiers
umask 000                                   # tout ce que le script crée (dossier, fichiers, temporaires remplacés par mv) reste modifiable par tous
mkdir -p data                               # crée le dossier data/ s'il n'existe pas (-p : pas d'erreur s'il existe)
touch "$VOTES" "$REPS" "$VERROU" 2> /dev/null   # crée les trois fichiers s'ils n'existent pas ; erreurs masquées, elles sont testées juste après
# Si un fichier n'est pas accessible, on s'arrête tout de suite au lieu d'annoncer plus tard un faux succès
if [ ! -w data ] || [ ! -w "$VOTES" ] || [ ! -w "$REPS" ] || [ ! -w "$VERROU" ]; then   # -w : droit d'écriture, -r : droit de lecture
    echo "Erreur : droits insuffisants sur le dossier data/."                              # message d'erreur
    echo "L'utilisateur qui l'a créé doit lancer : chmod 777 data && chmod 666 data/* data/.lock"   # indique comment réparer
    exit 1                                  # quitte le programme avec un code d'erreur
fi                                          # fin du test des droits

# Fonctions de validation (correction du bug n°3)

# Refuse un texte contenant ; (séparateur des champs) ou | (séparateur des propositions)
texte_valide() {
    case "$1" in                            # on compare le texte à des motifs
        *";"*|*"|"*) echo "Erreur : les caractères ; et | sont interdits."; return 1 ;;   # contient ; ou | : refus
    esac                                    # fin du case (aucun motif : le texte est valide)
}

# Le nom sert d'argument aux commandes : sans espace, et pas uniquement des chiffres
nom_valide() {
    if ! [[ "$1" =~ ^[[:alnum:]_-]+$ ]]; then   # le nom doit être composé uniquement de lettres, chiffres, _ ou -
        echo "Erreur : le nom ne doit contenir que des lettres, chiffres, _ ou - (pas d'espace)."   # sinon : refus
        return 1                            # code d'erreur
    fi                                      # fin du test
    if [[ "$1" =~ ^[0-9]+$ ]]; then         # nom composé uniquement de chiffres ?
        echo "Erreur : le nom ne peut pas être uniquement un nombre (confusion avec un id)."   # "catvote 1" serait ambigu
        return 1                            # code d'erreur
    fi                                      # fin du test
}

# Les propositions sont saisies séparées par ; : | est interdit et aucune ne doit être vide
props_valides() {
    case "$1" in                            # recherche du caractère |
        *"|"*) echo "Erreur : le caractère | est interdit."; return 1 ;;   # | trouvé : refus
    esac                                    # fin du case
    # awk découpe la saisie selon ; ; après suppression des espaces, un champ vide = proposition vide ; exit 0 (vrai pour le if) s'il y en a une
    if echo "$1" | awk -F';' '{ for (i = 1; i <= NF; i++) { gsub(/ /, "", $i); if ($i == "") vide = 1 } } END { exit !vide }'; then
        echo "Erreur : une proposition est vide."   # par exemple "A;;B"
        return 1                            # code d'erreur
    fi                                      # fin du test
}

# newvote : création d'un vote 

newvote() {
    read -r -p "Tapez le nom du vote : " nom                    # -p affiche la question, -r garde les \ tels quels
    read -r -p "C’est quoi la question : " question             # texte de la question
    read -r -p "Propositions (écrivez en séparant par ;) : " props   # propositions séparées par ;
    read -r -p "Choix multiple ? (o/n) : " multi                # o = choix multiple, autre = choix simple
    read -r -p "Date de fin du vote (AAAA-MM-JJ) : " fin        # date de clôture

    # Tous les champs sont obligatoires (-z : chaîne vide)
    if [ -z "$nom" ] || [ -z "$question" ] || [ -z "$props" ] || [ -z "$fin" ]; then
        echo "Erreur : tous les champs sont obligatoires."      # un champ est vide
        return 1                                                # on arrête la commande
    fi                                                          # fin du test
    nom_valide "$nom" || return 1                               # nom sans espace et non numérique, sinon arrêt
    texte_valide "$question" || return 1                        # question sans ; ni |, sinon arrêt
    props_valides "$props" || return 1                          # propositions sans | et non vides, sinon arrêt
    # La date doit être au format AAAA-MM-JJ (regex) et être une vraie date (date -d refuse 2026-02-30)
    if ! [[ "$fin" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || ! date -d "$fin" > /dev/null 2>&1; then
        echo "Erreur : date invalide (format attendu AAAA-MM-JJ)."   # format ou date incorrecte
        return 1                                                # arrêt
    fi                                                          # fin du test
    # La date de fin ne doit pas être dans le passé (au format AAAA-MM-JJ, l'ordre alphabétique = l'ordre chronologique)
    if [[ "$fin" < "$(date +%F)" ]]; then                       # date +%F = date du jour en AAAA-MM-JJ
        echo "Erreur : la date de fin est déjà passée."         # date dépassée
        return 1                                                # arrêt
    fi                                                          # fin du test

    # Début de la section critique : un seul processus à la fois (la saisie est terminée, on ne bloque personne)
    verrouiller                                                 # prend le verrou exclusif

    # Le nom doit être unique : on cherche une ligne "chiffres;nom;"
    if grep -q "^[0-9]*;$nom;" "$VOTES"; then                   # -q : pas d'affichage, seul le code de retour compte
        echo "Erreur : un vote nommé '$nom' existe déjà."       # nom déjà pris
        deverrouiller                                           # on libère le verrou avant de quitter
        return 1                                                # arrêt
    fi                                                          # fin du test

    # Le type de vote
    if [ "$multi" = "o" ]; then                                 # réponse "o" ?
        type="multiple"                                         # plusieurs réponses autorisées
    else                                                        # toute autre réponse
        type="simple"                                           # une seule réponse autorisée
    fi                                                          # fin du test

    # Format de stockage : ; remplacé par |, espaces autour des ; supprimés ("Oui; Un peu ;Non" -> "Oui|Un peu|Non")
    props=$(echo "$props" | sed 's/ *; */|/g')

    # Nouvel id = plus grand id existant + 1 (m reste à 0 si le fichier est vide)
    id=$(awk -F';' 'BEGIN{m=0} $1>m {m=$1} END{print m+1}' "$VOTES")

    # Ajout de la ligne à la fin de votes.txt ; si l'écriture échoue, on ne prétend pas avoir réussi
    if ! echo "$id;$nom;$ME;$question;$props;$type;$(date +%F);$fin;ouvert" >> "$VOTES"; then
        echo "Erreur : écriture impossible dans $VOTES."        # écriture échouée
        deverrouiller                                           # libère le verrou
        return 1                                                # arrêt
    fi                                                          # fin du test
    deverrouiller                                               # fin de la section critique : libère le verrou
    echo "Vote créé : id=$id"                                   # confirmation à l'utilisateur
}

# catvote : affichage d'un vote (Cristian)

catvote() {
    if [ -z "$1" ]; then                                        # aucun argument donné ?
        echo "Erreur : Précisez l'argument."                    # message d'erreur
        return 1                                                # arrêt
    fi                                                          # fin du test
    nomOUid=$1                                                  # l'argument peut être un id ou un nom
    # awk affiche la question (champ 4) puis chaque proposition du vote correspondant
    ligne=$(awk -F';' -v nomID="$nomOUid" '{
        if (nomID == $1 || nomID == $2) { print $4;             # ligne du vote cherché : on affiche la question
            taille = split($5, contenu, "|");                   # découpe les propositions dans le tableau contenu
            for (i = 1; i <= taille; i++) { print contenu[i]; } # affiche chaque proposition sur une ligne
        }}' "$VOTES")
    echo "$ligne"                                               # affiche le résultat
}

# lsvote : recherche de votes (Cristian) 

lsvote() {
    if [ -z "$1" ]; then                                        # aucun argument donné ?
        echo "Erreur : Précisez l'argument."                    # message d'erreur
        return 1                                                # arrêt
    fi                                                          # fin du test
    userOUmotifNQ=$1                                            # nom d'auteur ou motif à chercher
    # awk renvoie les id des votes dont l auteur est égal à l argument, ou dont le nom ou la question contient le motif
    ligne=$(
        awk -F';' -v UorPNQ="$userOUmotifNQ" '{
        if (UorPNQ == $3 || $2 ~ UorPNQ || $4 ~ UorPNQ) { print $1; }   # == : égalité, ~ : correspondance avec une regex
        }' "$VOTES"
    )
    if [ -z "$ligne" ]; then                                    # aucun id trouvé ?
        echo "Aucun mot ou motif correspondant"                 # message
        return 1                                                # code d'erreur
    else                                                        # au moins un vote trouvé
        for id in $ligne                                        # pour chaque id trouvé...
        do
            catvote "$id"                                       # ...on affiche le vote avec catvote
        done                                                    # fin de la boucle
    fi                                                          # fin du test
}

# closevote : clôture d'un vote (Cristian) 

closevote() {
    if [ -z "$1" ]; then                                        # aucun argument donné ?
        echo "Erreur : Précisez l'argument."                    # message d'erreur
        return 1                                                # arrêt
    fi                                                          # fin du test
    nomOUid=$1                                                  # id ou nom du vote
    dateactuel=$(date +%Y-%m-%d)                                # date du jour au format AAAA-MM-JJ

    # -F : séparateur en lecture, OFS : séparateur en écriture, -v : variables shell transmises à awk
    # si l utilisateur est l auteur du vote : date de fin = aujourd hui et état = fermé ; toutes les lignes sont réécrites
    awk -F';' -v OFS=';' -v nomID="$nomOUid" -v dateAC="$dateactuel" -v user="$ME" '{ if (user == $3 && (nomID == $1 || nomID == $2)) { $8 = dateAC; $9 = "fermé"; } print; }' "$VOTES" > fichiertempo.txt
    mv fichiertempo.txt "$VOTES"                                # remplace l'ancien fichier par le nouveau
}

# Gestion de la concurrence (flock)

# Verrou exclusif (écriture) : si un autre processus le tient, on attend
verrouiller() {
    exec 9<> "$VERROU"                                           # ouvre le fichier de verrou sur le descripteur 9 en lecture-écriture (<>) : nécessaire pour flock sur un disque réseau (NFS)
    if ! flock -n 9; then                                       # -n : essaie de prendre le verrou sans attendre
        echo "Un autre utilisateur modifie les données, veuillez patienter..."   # verrou déjà pris : on prévient
        flock 9                                                 # cette fois on attend que le verrou soit libéré
        echo "C'est votre tour."                                # verrou obtenu
    fi                                                          # fin du test
}

# Verrou partagé (lecture) : plusieurs lecteurs en même temps, mais on attend si quelqu'un écrit
verrouiller_lecture() {
    exec 9<> "$VERROU"                                           # ouvre le fichier de verrou sur le descripteur 9
    if ! flock -s -n 9; then                                    # -s : verrou partagé, -n : sans attendre
        echo "Un autre utilisateur modifie les données, veuillez patienter..."   # un écrivain tient le verrou
        flock -s 9                                              # on attend la fin de l'écriture
        echo "C'est votre tour."                                # verrou obtenu
    fi                                                          # fin du test
}

# Libère le verrou
deverrouiller() {
    flock -u 9                                                  # -u : unlock
}

# Exécute une commande entière en tenant le verrou exclusif
avec_verrou() {
    verrouiller                                                 # prend le verrou
    "$@"                                                        # exécute la commande reçue avec ses arguments
    code=$?                                                     # mémorise son code de retour (0 = succès)
    deverrouiller                                               # libère le verrou, quel que soit le résultat
    return $code                                                # renvoie le code de la commande
}

# Exécute une commande de lecture en tenant le verrou partagé
avec_lecture() {
    verrouiller_lecture                                         # prend le verrou partagé
    "$@"                                                        # exécute la commande
    code=$?                                                     # mémorise son code de retour
    deverrouiller                                               # libère le verrou
    return $code                                                # renvoie le code de la commande
}

# Fonctions utilitaires

# Ferme automatiquement les votes dont la date de fin est dépassée
fermer_votes_expires() {
    aujourdhui=$(date +%F)                                      # date du jour
    # Test rapide sans verrou : y a-t-il au moins un vote ouvert et expiré ? (exit 0 si oui)
    if ! awk -F';' -v t="$aujourdhui" '$9 == "ouvert" && $8 < t { trouve = 1 } END { exit !trouve }' "$VOTES"; then
        return 0                                                # aucun : rien à faire, on évite de prendre le verrou
    fi                                                          # fin du test
    # Il y en a : on réécrit le fichier sous verrou
    verrouiller                                                 # prend le verrou exclusif
    awk -F';' -v OFS=';' -v t="$aujourdhui" '
        $9 == "ouvert" && $8 < t { $9 = "fermé" }
        { print }' "$VOTES" > "$VOTES.tmp" && mv "$VOTES.tmp" "$VOTES"   # passe les votes expirés à "fermé", recopie le reste, puis remplace le fichier
    deverrouiller                                               # libère le verrou
}

# Renvoie l'id d'un vote à partir de son id OU de son nom (vide si inexistant)
find_id() {
    awk -F';' -v r="$1" '$1==r || $2==r {print $1; exit}' "$VOTES"   # première ligne dont l'id ou le nom correspond ; exit : arrêt immédiat
}

# Renvoie la colonne numéro $2 du vote d'id $1
get_colonne() {
    awk -F';' -v id="$1" -v f="$2" '$1==id {print $f}' "$VOTES"   # $f : champ dont le numéro est dans f
}

# repvote : répondre à un vote

repvote() {
    modif=0                                                     # 1 si l'option -m est donnée
    anonyme=0                                                   # 1 si l'option -a est donnée
    # Lecture des options -m et -a, dans n'importe quel ordre
    while [ "$1" = "-m" ] || [ "$1" = "-a" ]; do                # tant que le premier argument est une option
        if [ "$1" = "-m" ]; then modif=1; fi                    # -m : modification
        if [ "$1" = "-a" ]; then anonyme=1; fi                  # -a : anonymat
        shift                                                   # on enlève l'option : $1 devient l'argument suivant
    done                                                        # fin de la boucle
    if [ $# -lt 2 ]; then                                       # il faut au moins le vote et une réponse
        echo "Usage : repvote [-m] [-a] <idvote | nom> reponse..."   # rappel de la syntaxe
        return 1                                                # arrêt
    fi                                                          # fin du test

    # Identifiant anonyme : 12 premiers caractères de l'empreinte SHA-256 du nom (toujours la même pour une personne)
    anon="anon:$(printf '%s' "$ME" | sha256sum | cut -c1-12)"
    if [ $anonyme -eq 1 ]; then                                 # vote anonyme ?
        ident="$anon"                                           # on enregistrera l'empreinte
    else                                                        # vote normal
        ident="$ME"                                             # on enregistrera le nom
    fi                                                          # fin du test

    id=$(find_id "$1")                                          # id du vote (l'utilisateur a pu donner le nom)
    shift                                                       # il ne reste plus que les réponses dans $@
    if [ -z "$id" ]; then                                       # vote inexistant ?
        echo "Erreur : vote introuvable."                       # message
        return 1                                                # arrêt
    fi                                                          # fin du test

    # Le vote est-il encore ouvert ?
    etat=$(get_colonne "$id" 9)                                 # champ 9 : ouvert ou fermé
    fin=$(get_colonne "$id" 8)                                  # champ 8 : date de fin
    if [ "$etat" != "ouvert" ] || [[ "$(date +%F)" > "$fin" ]]; then   # fermé ou date dépassée
        echo "Erreur : ce vote est déjà terminé."               # message
        return 1                                                # arrêt
    fi                                                          # fin du test

    # Une seule réponse si le vote est simple ($# = nombre de réponses restantes)
    if [ "$(get_colonne "$id" 6)" = "simple" ] && [ $# -gt 1 ]; then
        echo "Erreur : ce vote n'accepte qu'une seule réponse."  # trop de réponses
        return 1                                                # arrêt
    fi                                                          # fin du test

    # Chaque réponse doit être un numéro entre 1 et le nombre de propositions
    nb=$(get_colonne "$id" 5 | awk -F'|' '{print NF}')          # NF = nombre de champs séparés par | = nombre de propositions
    for c in "$@"; do                                           # pour chaque réponse...
        if ! [[ "$c" =~ ^[0-9]+$ ]] || [ "$c" -lt 1 ] || [ "$c" -gt "$nb" ]; then   # pas un entier, ou hors de [1, nb]
            echo "Erreur : réponse '$c' invalide (choisir entre 1 et $nb)."   # message
            return 1                                            # arrêt
        fi                                                      # fin du test
    done                                                        # fin de la boucle

    # A-t-il déjà voté pour ce vote ? (sous son nom OU de façon anonyme) : ligne qui commence par "id;nom;" ou "id;empreinte;"
    if grep -q -e "^$id;$ME;" -e "^$id;$anon;" "$REPS"; then    # -e : plusieurs motifs, il suffit qu'un seul corresponde
        if [ $modif -eq 0 ]; then                               # a déjà voté sans -m
            echo "Erreur : vous avez déjà voté (utilisez repvote -m pour modifier)."   # refus
            return 1                                            # arrêt
        fi                                                      # fin du test
        # -m : on supprime ses anciennes réponses ; ! (...) garde toutes les lignes SAUF les siennes pour ce vote
        awk -F';' -v id="$id" -v u="$ME" -v a="$anon" '!($1==id && ($2==u || $2==a))' "$REPS" > "$REPS.tmp"
        mv "$REPS.tmp" "$REPS"                                  # remplace le fichier par la version nettoyée
    elif [ $modif -eq 1 ]; then                                 # n'a jamais voté mais utilise -m
        echo "Erreur : aucune réponse précédente à modifier."    # refus
        return 1                                                # arrêt
    fi                                                          # fin du test

    # Enregistrement : une ligne par réponse
    for c in "$@"; do                                           # pour chaque réponse...
        if ! echo "$id;$ident;$c;$(date +%F)" >> "$REPS"; then   # ...ajout à la fin de reponses.txt, avec la date de la réponse (utilisée par statvote)
            echo "Erreur : écriture impossible dans $REPS."     # écriture échouée : pas de faux succès
            return 1                                            # arrêt
        fi                                                      # fin du test
    done                                                        # fin de la boucle
    if [ $anonyme -eq 1 ]; then mention=" (anonyme)"; else mention=""; fi   # complément du message
    if [ $modif -eq 1 ]; then echo "Réponse modifiée$mention."; else echo "Réponse enregistrée$mention."; fi   # confirmation
}

# resultvote : résultats d'un vote

resultvote() {
    if [ -z "$1" ]; then                                        # aucun argument ?
        echo "Usage : resultvote <idvote | nom>"                # rappel de la syntaxe
        return 1                                                # arrêt
    fi                                                          # fin du test
    id=$(find_id "$1")                                          # id du vote
    if [ -z "$id" ]; then                                       # vote inexistant ?
        echo "Erreur : vote '$1' introuvable."                  # message
        return 1                                                # arrêt
    fi                                                          # fin du test

    # Question et propositions récupérées en shell, puis passées à awk avec -v : awk ne lit que reponses.txt
    question=$(get_colonne "$id" 4)                             # champ 4 : question
    props=$(get_colonne "$id" 5)                                # champ 5 : propositions séparées par |

    awk -F';' -v id="$id" -v q="$question" -v props="$props" '
        BEGIN { n = split(props, p, "|") }                      # avant la lecture : découpe les propositions, n = leur nombre
        $1 == id {                                              # pour chaque réponse à ce vote :
            cpt[$3]++                                           # une voix de plus pour la proposition choisie
            if (!($2 in vu)) { vu[$2] = 1; votants++ }          # nouveau votant : on le compte une seule fois
        }
        END {                                                   # après la lecture : affichage
            printf "%s  (%d votant(s))\n", q, votants           # question et nombre de votants
            for (i = 1; i <= n; i++) {                          # pour chaque proposition :
                c = cpt[i] + 0                                  # nombre de voix (+0 : une case vide devient 0)
                if (votants > 0) {                              # évite une division par zéro
                    pct = c * 100 / votants                     # pourcentage des votants ayant choisi cette proposition
                } else {                                        # aucun votant
                    pct = 0                                     # pourcentage nul
                }
                barre = ""                                      # barre de histogramme vide
                for (k = 0; k < int(pct / 5); k++) barre = barre "#"   # un # pour 5 %
                printf "  %-12s %-20s %3d  %5.1f%%\n", p[i], barre, c, pct   # ligne alignée : proposition, barre, voix, pourcentage
            }
        }' "$REPS"
}

# rmvote : suppression d'un vote 

rmvote() {
    # 0) Argument obligatoire
    if [ -z "$1" ]; then                                        # aucun argument ?
        echo "Usage : rmvote <idvote | nom>"                    # rappel de la syntaxe
        return 1                                                # arrêt
    fi                                                          # fin du test

    # 1) Le vote existe-t-il ?
    id=$(find_id "$1")                                          # id du vote
    if [ -z "$id" ]; then                                       # introuvable ?
        echo "Erreur : vote '$1' introuvable."                  # message
        return 1                                                # arrêt
    fi                                                          # fin du test

    # 2) Seul l'auteur peut supprimer
    if [ "$(get_colonne "$id" 3)" != "$ME" ]; then              # champ 3 : auteur
        echo "Erreur : seul l'auteur peut supprimer ce vote."   # refus
        return 1                                                # arrêt
    fi                                                          # fin du test

    # 3) Confirmation (hors verrou : on ne bloque personne pendant que l'utilisateur répond)
    read -r -p "Supprimer le vote $id ($(get_colonne "$id" 4)) ? (o/n) : " rep
    if [ "$rep" != "o" ]; then                                  # toute réponse autre que o
        echo "Suppression annulée."                             # message
        return 0                                                # pas une erreur : l'utilisateur a choisi d'annuler
    fi                                                          # fin du test

    # 4) Suppression dans les deux fichiers : on garde les lignes dont l'id est différent de celui du vote
    verrouiller                                                 # prend le verrou exclusif
    awk -F';' -v id="$id" '$1 != id' "$VOTES" > "$VOTES.tmp" && mv "$VOTES.tmp" "$VOTES"   # supprime le vote
    awk -F';' -v id="$id" '$1 != id' "$REPS"  > "$REPS.tmp"  && mv "$REPS.tmp"  "$REPS"    # supprime ses réponses
    deverrouiller                                               # libère le verrou
    echo "Vote $id supprimé."                                   # confirmation
}

# editvote : modification d'un vote 

editvote() {
    # 0) Argument obligatoire
    if [ -z "$1" ]; then                                        # aucun argument ?
        echo "Usage : editvote <idvote | nom>"                  # rappel de la syntaxe
        return 1                                                # arrêt
    fi                                                          # fin du test

    # 1) Le vote existe-t-il ?
    id=$(find_id "$1")                                          # id du vote
    if [ -z "$id" ]; then                                       # introuvable ?
        echo "Erreur : vote '$1' introuvable."                  # message
        return 1                                                # arrêt
    fi                                                          # fin du test

    # 2) Seul l'auteur peut modifier
    if [ "$(get_colonne "$id" 3)" != "$ME" ]; then              # champ 3 : auteur
        echo "Erreur : seul l'auteur peut modifier ce vote."    # refus
        return 1                                                # arrêt
    fi                                                          # fin du test

    # 3) Interdit si des réponses existent déjà : leurs numéros pourraient désigner d'autres propositions
    if grep -q "^$id;" "$REPS"; then                            # une ligne commence par "id;" ?
        echo "Erreur : modification impossible, des réponses ont déjà été enregistrées."   # refus
        return 1                                                # arrêt
    fi                                                          # fin du test

    # 4) Valeurs actuelles
    question=$(get_colonne "$id" 4)                             # question
    props=$(get_colonne "$id" 5)                                # propositions
    type=$(get_colonne "$id" 6)                                 # simple ou multiple
    fin=$(get_colonne "$id" 8)                                  # date de fin

    # Saisie des nouvelles valeurs (entrée vide = on garde l'ancienne) ; la valeur actuelle est affichée entre crochets
    echo "(Entrée vide = garder la valeur actuelle)"            # consigne
    read -r -p "Question [$question] : " q                      # nouvelle question
    read -r -p "Propositions [$(echo "$props" | tr '|' ';')] : " p   # propositions affichées avec ; (tr remplace | par ;)
    read -r -p "Choix multiple ? (o/n) [$type] : " m            # nouveau type
    read -r -p "Date de fin [$fin] : " f                        # nouvelle date

    if [ -n "$q" ]; then                                        # une nouvelle question a été saisie (-n : non vide)
        texte_valide "$q" || return 1                           # mêmes contrôles que newvote
        question="$q"                                           # on la garde
    fi                                                          # fin du test
    if [ -n "$p" ]; then                                        # de nouvelles propositions ont été saisies
        props_valides "$p" || return 1                          # mêmes contrôles que newvote
        props=$(echo "$p" | sed 's/ *; */|/g')                  # conversion au format de stockage
    fi                                                          # fin du test
    [ "$m" = "o" ] && type="multiple"                           # o : choix multiple
    [ "$m" = "n" ] && type="simple"                             # n : choix simple (vide : inchangé)
    if [ -n "$f" ]; then                                        # une nouvelle date a été saisie
        if ! [[ "$f" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || ! date -d "$f" > /dev/null 2>&1; then   # même contrôle que newvote
            echo "Erreur : date invalide (format attendu AAAA-MM-JJ)."   # message
            return 1                                            # arrêt
        fi                                                      # fin du test
        if [[ "$f" < "$(date +%F)" ]]; then                     # date passée ?
            echo "Erreur : la date de fin est déjà passée."     # message
            return 1                                            # arrêt
        fi                                                      # fin du test
        fin="$f"                                                # on garde la nouvelle date
    fi                                                          # fin du test

    verrouiller                                                 # début de la section critique
    # On revérifie : quelqu'un a pu voter pendant la saisie
    if grep -q "^$id;" "$REPS"; then                            # une réponse est apparue ?
        echo "Erreur : une réponse a été enregistrée pendant la modification."   # refus
        deverrouiller                                           # libère le verrou
        return 1                                                # arrêt
    fi                                                          # fin du test
    awk -F';' -v OFS=';' -v id="$id" -v q="$question" -v p="$props" -v t="$type" -v f="$fin" '
        $1 == id { $4 = q; $5 = p; $6 = t; $8 = f }
        { print }' "$VOTES" > "$VOTES.tmp" && mv "$VOTES.tmp" "$VOTES"   # remplace les champs 4, 5, 6, 8 du vote, recopie le reste
    echo "Vote $id modifié."                                    # confirmation
    deverrouiller                                               # fin de la section critique
}

#sysvote : statistiques du système en PDF 

sysvote() {
    # 1) Période optionnelle : par défaut, depuis toujours jusqu'à toujours
    debut="${1:-0000-00-00}"                                    # ${1:-x} : $1 s'il existe, sinon x
    finp="${2:-9999-99-99}"                                     # date de fin de la période

    # 2) Nom unique : utilisateur + date et heure + numéro du processus ($$), même si deux sysvote démarrent dans la même seconde
    horodatage="$(date +%Y-%m-%d_%Hh%Mm%Ss)_$$"                 # par exemple 2026-12-05_15h48m24s_1748
    if [ -z "$1" ]; then                                        # pas de période
        nomfic="sysvote_${ME}_${horodatage}"                    # nom sans période
    else                                                        # période donnée
        nomfic="sysvote_${ME}_${debut}_${finp}_${horodatage}"   # la période apparaît dans le nom
    fi                                                          # fin du test
    mkdir -p rapports                                           # dossier de destination des PDF

    # Dossier temporaire propre à ce processus : deux sysvote simultanés ne peuvent pas écraser leurs fichiers
    tmpdir=$(mktemp -d)                                         # crée un dossier au nom unique

    # Lecture cohérente des deux fichiers : verrou partagé pendant awk
    verrouiller_lecture                                         # personne ne peut écrire pendant le calcul

    # 3) awk lit votes.txt puis reponses.txt, calcule les statistiques et écrit le fichier LaTeX
    awk -F';' -v d="$debut" -v f="$finp" -v today="$(date +%F)" '
        function esc(s) {                                       # protège les caractères spéciaux de LaTeX
            gsub(/[_&%#$]/, "\\\\&", s)                         # ajoute un antislash devant _ & % # $
            return s                                            # texte protégé
        }
        NR == FNR {                                             # vrai seulement pendant le 1er fichier (votes.txt)
            if ($7 >= d && $7 <= f) {                           # vote créé pendant la période ?
                garde[$1] = 1                                   # on retient son id
                nbvotes++                                       # nombre de votes
                if ($9 == "ouvert" && $8 >= today) ouverts++    # encore ouvert
                else fermes++                                   # terminé
                auteur[$3]++                                    # nombre de votes par auteur
                nom[$1] = $2                                    # nom du vote
                quest[$1] = $4                                  # question du vote
            }
            next                                                # passe à la ligne suivante sans exécuter la suite
        }
        ($1 in garde) {                                         # 2e fichier (reponses.txt) : réponse à un vote retenu
            nbrep++                                             # nombre total de réponses
            if (!(($1 ";" $2) in dejavu)) { dejavu[$1 ";" $2] = 1; part[$1]++; total_part++ }   # couple vote/votant nouveau : un participant de plus
            if (!($2 in votant)) { votant[$2] = 1; nbvotants++ }   # votant nouveau sur tout le système
        }
        END {                                                   # écriture du document LaTeX
            print "\\documentclass{article}"
            print "\\usepackage[utf8]{inputenc}"
            print "\\usepackage[T1]{fontenc}"
            print "\\begin{document}"
            print "\\section*{Statistiques du système de vote}"
            printf "Période : %s au %s \\\\ Généré le %s\n\n", (d=="0000-00-00" ? "lancement" : d), (f=="9999-99-99" ? "maintenant" : f), today   # période et date de génération
            print "\\begin{itemize}"                            # liste des chiffres clés
            printf "\\item Nombre de votes : %d (%d ouverts, %d terminés)\n", nbvotes, ouverts, fermes
            printf "\\item Nombre de votants distincts : %d\n", nbvotants
            printf "\\item Nombre de réponses enregistrées : %d\n", nbrep
            printf "\\item Participation moyenne : %.1f votant(s) par vote\n", (nbvotes > 0 ? total_part / nbvotes : 0)   # évite une division par zéro
            print "\\end{itemize}"
            print "\\subsection*{Votes par auteur}"              # premier tableau
            print "\\begin{tabular}{|l|r|}\\hline Auteur & Votes \\\\ \\hline"
            for (a in auteur) printf "%s & %d \\\\\n", esc(a), auteur[a]   # une ligne par auteur
            print "\\hline\\end{tabular}"
            print "\\subsection*{Participation par vote}"        # second tableau
            print "\\begin{tabular}{|r|l|l|r|}\\hline Id & Nom & Question & Votants \\\\ \\hline"
            for (i in garde) printf "%s & %s & %s & %d \\\\\n", i, esc(nom[i]), esc(quest[i]), part[i] + 0   # une ligne par vote
            print "\\hline\\end{tabular}"
            print "\\end{document}"
        }' "$VOTES" "$REPS" > "$tmpdir/sysvote.tex"
    deverrouiller                                               # fin de la lecture

    # 4) Compilation en PDF dans le dossier temporaire, puis déplacement
    if pdflatex -interaction=nonstopmode -output-directory "$tmpdir" "$tmpdir/sysvote.tex" > /dev/null 2>&1; then   # nonstopmode : pas de question en cas d'erreur
        mv "$tmpdir/sysvote.pdf" "rapports/$nomfic.pdf"         # le PDF prend son nom unique
        rm -rf "$tmpdir"                                        # supprime les fichiers intermédiaires
        echo "PDF généré : rapports/$nomfic.pdf"                # confirmation
    else                                                        # la compilation a échoué
        cp "$tmpdir/sysvote.log" "rapports/$nomfic.log" 2>/dev/null   # on garde le journal pour comprendre l'erreur
        rm -rf "$tmpdir"                                        # nettoyage
        echo "Erreur : la compilation LaTeX a échoué (voir rapports/$nomfic.log)."   # message
        return 1                                                # code d'erreur
    fi                                                          # fin du test
}

# statvote : statistiques d'un vote en PDF (Cristian)

statvote(){
    userouid=$1
    periode=$2
    # on suppose la période au format aaaa-mm-jj/aaaa-mm-jj
    if [ -n "$periode" ]; then                                  # si l'utilisateur a renseigné la période
        IFS='/' read -r debut fin <<< "$periode"
    else
        debut="0000-00-00"                                      # on place des périodes max pour avoir tous les votes possibles au lieu de faire des distinctions de cas à chaque fois
        fin="9999-99-99"
    fi
    if [ -z "$userouid" ]; then 
        echo "Erreur veuillez saisir au moins le nom ou l'id de l'utilisateur"
        return 1
    fi
    mkdir -p rapports                                           # crée le dossier des PDF s'il n'existe pas encore
    verrouiller_lecture
    idduvote=$(find_id "$userouid") 
    nbvotant=$(
        # cette façon marche grâce au fait que les votes à choix multiple se suivent obligatoirement et qu'un utilisateur ne peut voter qu'une fois pour un vote
        # attention à rajouter les sécurités pour lire les réponses
        awk -F ';' -v idvote="$idduvote" -v debut="$debut" -v fin="$fin" 'BEGIN{compt = 0; nomvotant = " "}{
        if ($1 == idvote && $2 != nomvotant && $4 >= debut && $4 <= fin) {nomvotant = $2; compt++}} END { print compt}
        ' "$REPS"
    )
    # on a besoin du nombre de votants avec les doubles considérés, c.-à-d. les doubles pour les votes à choix multiple
    nbvotantD=$(
        awk -F ';' -v idvote="$idduvote" -v debut="$debut" -v fin="$fin" 'BEGIN{compt = 0}{
        if ($1 == idvote && $4 >= debut && $4 <= fin) {compt++}} END { print compt}
        ' "$REPS"
    )
    reponses=$(
        awk -F ';' -v idvote="$idduvote" '
            {if($1 == idvote){print $5}}
        ' "$VOTES"
    )
    #echo "$reponses"
    IFS='|' read -r -a tabRep <<< "$reponses"                   # on met les réponses possibles dans un tableau
    #echo "${tabRep[0]}"
    #echo "${tabRep[1]}"
    #echo "${tabRep[2]}"
    #declare -p tabRep
    strRep=$(IFS=","; echo "${tabRep[*]}")
    numrep=0
    tabNbVPR=()
    for rep in "${tabRep[@]}"; do                               # pour chaque réponse possible, on regarde le nombre de votes pour cette dernière et on les ajoute dans un tableau
        #echo "$rep"
        ((numrep++))                                            # contexte arithmétique, sinon pris en compte comme du texte
        tabNbVPR+=($(
            awk -F ';' -v NRP="$numrep" -v  idvote="$idduvote" -v debut="$debut" -v fin="$fin" 'BEGIN{compt = 0}
            {if ($1 == idvote && $3 == NRP && $4 >= debut && $4 <= fin){compt ++}}END{print compt}
            ' "$REPS"
        ))
    done 
    #echo "${tabNbVPR[0]}"
    #echo "${tabNbVPR[1]}"
    #echo "${tabNbVPR[2]}"
    # on reprend la même syntaxe que dans statvote pour afficher la question et les réponses possibles dans le pdf
    ligne=$(awk -F';' -v ID="$idduvote" '{
		if(ID == $1 || ID == $2){print $4;
			# il faut découper le champ des propositions grâce à split
			taille = split($5,contenu,"|");
			for(i = 1; i<=taille; i++){print contenu[i];}
			}}' "$VOTES")
    # dans ligne j'ai : quelle reponse ?\noui\nnon\npeutetre\n...
    IFS=$'\n' read -r -d '' -a ligneSep <<< "$ligne"            # le d pour lire jusqu'à la fin
    deverrouiller
# pour les couleurs, on a une limite en se disant qu'un vote comporte rarement plus de 10 réponses, les couleurs vont seulement se répéter
cat > "rapports/rapport.tex" << EOF 
\documentclass{article}
\usepackage[utf8]{inputenc}
\usepackage[T1]{fontenc}
\usepackage{pgf-pie}
\usepackage{pgfplots}
\usepackage[french]{babel}
\usetikzlibrary{babel}
\pgfplotsset{compat=1.18}
\begin{document}
\section*{Rapport du vote numéros $idduvote}
EOF
if [ -n "$periode" ]; then
echo " sur la période $debut à $fin \\newline" >> "rapports/rapport.tex"
fi
for qAn in "${ligneSep[@]}"; do
echo "$qAn" >> "rapports/rapport.tex"
echo "\\newline" >> "rapports/rapport.tex"
done
cat >> "rapports/rapport.tex" << EOF 
Nombre de personnes ayant voté : $nbvotant
\begin{tikzpicture}
\pie[
radius=4,
sum=$nbvotantD,
color={blue, blue!40, orange, orange!50, teal, teal!40, red, red!40, purple, purple!40, green!60!black}
]{
EOF
for i in "${!tabNbVPR[@]}"; do 
echo "${tabNbVPR[$i]}/${tabRep[$i]}," >> "rapports/rapport.tex"
done
truncate -s -1 "rapports/rapport.tex"                                      # c'est \n pour le saut de ligne car on utilise echo
truncate -s -1 "rapports/rapport.tex"                                      # le dernier caractère est la virgule en trop
cat >> "rapports/rapport.tex" << EOF 
}
\end{tikzpicture}
\begin{tikzpicture}
\begin{axis}[
ybar,
bar width=0.4cm,
width=\textwidth,
ymin=0,
ylabel={Nombre de voix},
symbolic x coords={$strRep},
xtick=data,
x tick label style={rotate=45, anchor=east},
nodes near coords,
enlarge x limits=0.2,
ymajorgrids=true,
grid style=dashed
]
\addplot[fill=blue!40, draw=blue!80] coordinates {
EOF
for i in "${!tabNbVPR[@]}"; do 
echo "(${tabRep[$i]},${tabNbVPR[$i]})" >> "rapports/rapport.tex"
done
truncate -s -1 "rapports/rapport.tex"                                      # c'est \n pour le saut de ligne car on utilise echo
cat >> "rapports/rapport.tex" << EOF 
};
\end{axis}
\end{tikzpicture}
\end{document}
EOF
    if pdflatex -interaction=nonstopmode -output-directory rapports "rapports/rapport.tex"; then
        echo "PDF généré"
    else
        echo "Erreur LaTeX :" >&2
        grep -A 3 '^!' "rapports/rapport.log" >&2
    fi
}

#  Aide 

# Affiche la liste des commandes disponibles
aide() {
    echo "Commandes disponibles :"
    echo "  newvote                              créer un nouveau vote"
    echo "  catvote    <id|nom>                  afficher la question et les propositions"
    echo "  lsvote     <user|motif>              lister les votes d'un auteur ou contenant un motif"
    echo "  repvote    [-m] [-a] <id|nom> <rép>... répondre (-m : modifier, -a : anonyme)"
    echo "  resultvote <id|nom>                  afficher les résultats (histogramme)"
    echo "  closevote  <id|nom>                  clore un vote (auteur seulement)"
    echo "  editvote   <id|nom>                  modifier un vote sans réponse (auteur seulement)"
    echo "  rmvote     <id|nom>                  supprimer un vote (auteur seulement)"
    echo "  statvote   <id|nom> [<début>/<fin>]  PDF des statistiques d'un vote"
    echo "  sysvote    [<début> <fin>]           PDF des statistiques du système"
    echo "  help                                 afficher cette aide"
    echo "  quit                                 quitter"
}

#Programme principal

while read -r -p "vote> " cmd args; do                          # lit une ligne : le 1er mot dans cmd, le reste dans args ; s'arrête en fin d'entrée
    fermer_votes_expires                                        # avant chaque commande, ferme les votes expirés
    set -- $args                                                # découpe les arguments dans $1, $2... (sans guillemets exprès)
    case "$cmd" in                                              # choisit la fonction selon la commande
        newvote)    newvote ;;                                  # verrouille elle-même la partie qui écrit
        catvote)    avec_lecture catvote "$@" ;;                # lecture : verrou partagé
        lsvote)     avec_lecture lsvote "$@" ;;                 # lecture : verrou partagé
        closevote)  avec_verrou closevote "$@" ;;               # écriture sans saisie : toute la commande sous verrou
        repvote)    avec_verrou repvote "$@" ;;                 # écriture sans saisie : toute la commande sous verrou
        resultvote) avec_lecture resultvote "$@" ;;             # lecture : verrou partagé
        rmvote)     rmvote "$@" ;;                              # verrouille elle-même après la confirmation
        editvote)   editvote "$@" ;;                            # verrouille elle-même après la saisie
        statvote)   statvote "$@" ;;                            # prend elle-même le verrou partagé
        sysvote)    sysvote "$@" ;;                             # prend elle-même le verrou partagé
        help)       aide ;;                                     # affiche l'aide
        quit)       break ;;                                    # sort de la boucle : fin du programme
        "")         ;;                                          # ligne vide : on ne fait rien
        *)          echo "Commande inconnue : $cmd (tapez help)" ;;   # toute autre commande
    esac                                                        # fin du case
done                                                            # fin de la boucle principale