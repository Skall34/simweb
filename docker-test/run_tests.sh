#!/bin/bash
# =============================================================================
# Batterie de non-régression simweb (Docker local, jamais contre la prod)
# Usage : bash docker-test/run_tests.sh   (démarre docker, prépare les données, lance les tests)
#         SECTIONS="23 25" bash docker-test/run_tests.sh   (sections 0 et 1 + celles demandées, pendant le travail)
# Mode d'emploi : docker-test/CAS_DE_TESTS.md. Lancée par githooks/pre-push.
# =============================================================================
set -u
cd "$(dirname "$0")"
# config.ini local (non versionné) : créé depuis le modèle s'il manque
[ -f config.ini ] || cp config.ini.example config.ini
# Rapport HTML (rapport_tests.html) : le script se relance lui-même, sortie copiée dans run_last.log
if [ -z "${RT_INNER:-}" ]; then
  T0=$(date +%s)
  SCRIPT="$(basename "$0")"
  if [ -n "${SECTIONS:-}" ]; then
    # Batterie partielle : garde l'en-tête, les sections 0 et 1 (Docker, données), les sections demandées et le résultat
    awk -v liste=" 0 1 $SECTIONS " '
      /^echo "== [0-9]+\. / { n=$0; sub(/^echo "== /,"",n); sub(/\..*/,"",n); garder=index(liste," " n " ")>0 }
      /^echo "== Résultat/ { garder=1 }
      # section sautée : on garde les fonctions sur une ligne et les identifiants (PID...) utiles aux suivantes
      NR==1 || garder || !debut || /^[a-z_0-9]+\(\) *\{.*\} *;? *$/ || /^(PID|PID2|AID)=/ { print }
      /^echo "== 0\. / { debut=1 }' "$SCRIPT" > _run_sections.sh
    echo "== Batterie PARTIELLE : sections 0 1 $SECTIONS (avant un commit : batterie complète, sans SECTIONS) =="
    SCRIPT=_run_sections.sh
  fi
  RT_INNER=1 bash "$SCRIPT" "$@" 2>&1 | tee run_last.log
  rc=${PIPESTATUS[0]}
  rm -f _run_sections.sh
  python rapport_tests.py run_last.log "$T0" || echo "!! rapport HTML non généré"
  exit $rc
fi
BASE="http://localhost:8080"
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  OK   %s\n' "$1"; }
ko(){ FAIL=$((FAIL+1)); printf '  KO   %s\n' "$1"; }
check_eq(){ if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 | attendu=[$2] obtenu=[$3]"; fi; }
check_in(){ if printf '%s' "$3" | grep -qF -- "$2"; then ok "$1"; else ko "$1 | [$2] absent de: $(printf '%s' "$3" | head -c 200)"; fi; }
not_in(){ if printf '%s' "$3" | grep -qF -- "$2"; then ko "$1 | [$2] présent"; else ok "$1"; fi; }
sq(){ docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database -N -B -e "SET FOREIGN_KEY_CHECKS=0; $1"; }

echo "== 0. Démarrage de l'environnement docker =="
if ! UP=$(docker compose up -d 2>&1); then echo "!! docker compose up a échoué :"; printf '%s\n' "$UP" | tail -5; exit 1; fi
for i in $(seq 1 60); do curl -s -o /dev/null "$BASE/api/api_getMissions.php" && break; sleep 2; done
curl -s -o /dev/null "$BASE/api/api_getMissions.php" || { echo "!! serveur web injoignable sur $BASE"; exit 1; }

echo "== 1. Préparation des données de test =="
# Migration 015 (PILOTES.langue, mails_actifs) : la base Docker garde son volume, l'installeur ne repasse pas
if [ "$(docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database -N -B -e "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='VA_Database' AND TABLE_NAME='PILOTES' AND COLUMN_NAME='langue'")" = "0" ]; then
  docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database < ../install/sql_database/migrations/015_pilotes_langue_mails.sql && echo "   migration 015 appliquée"
fi
# Migration 016 (table verifications_email, validation du compte par mail, 22/12/2026)
if [ "$(docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database -N -B -e "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='VA_Database' AND TABLE_NAME='verifications_email'")" = "0" ]; then
  docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database < ../install/sql_database/migrations/016_verifications_email.sql && echo "   migration 016 appliquée"
fi
{ echo "SET FOREIGN_KEY_CHECKS=0;"; cat seed-test.sql; echo "SET FOREIGN_KEY_CHECKS=1;"; } | docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database
HASH=$(php -r "echo password_hash('testpw', PASSWORD_DEFAULT);")
sq "UPDATE PILOTES SET password='$HASH' WHERE callsign='TEST01'"
# Validation du compte par mail (22/12/2026) : le formulaire d'inscription porte un jeton signé, refusé s'il a moins de 3 s.
# Un seul jeton pour toute la batterie (valable 12 h), pris ici puis 3 s d'attente ; chaque POST d'inscription l'envoie (t_form).
# Jetons de confirmation orphelins (les tests suppriment des pilotes avec FOREIGN_KEY_CHECKS=0, sans cascade)
sq "DELETE FROM verifications_email WHERE pilote_id NOT IN (SELECT id FROM PILOTES)"
regtok(){ curl -s "$BASE/pages/register.php?lang=fr" | grep -o 'name="t_form" value="[^"]*"' | sed 's/.*value="//; s/"$//'; }
REGTOK=$(regtok); sleep 3
sq "UPDATE MISSIONS SET types_autorises='Liner' WHERE libelle='Op Liner'"
sq "UPDATE MISSIONS SET types_autorises='Monomoteur,Bimoteur' WHERE libelle='Taxi'"
sq "UPDATE MISSIONS SET est_controle=1, types_autorises='*' WHERE libelle='Mission De Contrôle'"
sq "DELETE FROM MISSIONS WHERE libelle IN ('Mission Jet','Mission Inactive')"
sq "INSERT INTO MISSIONS (libelle,majoration_mission,Active,est_controle,types_autorises) VALUES ('Mission Jet',1.0,1,0,'Jet'),('Mission Inactive',1.0,0,0,'Liner')"
sq "DELETE FROM FLOTTE WHERE immat IN ('F-TEST5','F-TEST6')"
# FLEET_TYPE n'a pas de clé unique sur fleet_type : INSERT IGNORE le recréait à chaque passage (F-TEST5 inséré en double)
sq "DELETE FROM FLEET_TYPE WHERE fleet_type='Liner HS'"
sq "INSERT INTO FLEET_TYPE (fleet_type,type,cout_horaire,cout_appareil,cout_maintenance) VALUES ('Liner HS','Liner',1,1,1)"
sq "INSERT INTO FLOTTE (fleet_type,immat,localisation,hub,status,etat,fuel_restant,compteur_immo,en_vol,nb_maintenance,Actif) SELECT id,'F-TEST5','LFPG','LFPG',0,100,100,0,0,0,0 FROM FLEET_TYPE WHERE fleet_type='Liner HS'"
sq "INSERT INTO FLOTTE (fleet_type,immat,localisation,hub,status,etat,fuel_restant,compteur_immo,en_vol,nb_maintenance,Actif) VALUES (NULL,'F-TEST6','LFPG','LFPG',0,100,100,0,0,0,1)"
sq "UPDATE FLOTTE SET controle_a_faire=1 WHERE immat='F-TEST2'"
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=(SELECT id FROM PILOTES WHERE callsign='TEST01')"
# Limites d'inscription (09/12/2026) : les sections 18 et 29 s'inscrivent depuis la même IP, compteurs remis à zéro
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global')"
ICAOS=$(sq "SELECT GROUP_CONCAT(ident) FROM (SELECT ident FROM AEROPORTS ORDER BY (ident IN ('LFPG','LFLL','LFBO','LFMN')) DESC, ident LIMIT 4) x")
IFS=',' read -ra A <<< "$ICAOS"; DEP1=${A[0]}; ARR1=${A[1]}; DEP2=${A[2]}; ARR2=${A[3]}
echo "   aéroports de test: $DEP1 $ARR1 $DEP2 $ARR2"

echo "== 2. API GET api_getFlotte.php (filtre ?mission=) =="
immats(){ curl -s "$BASE/api/api_getFlotte.php$1" | php -r '$d=json_decode(stream_get_contents(STDIN),true); echo ($d&&!empty($d["success"])) ? implode(",", array_column($d["immats"],"immat")) : "ERR:".substr(json_encode($d),0,120);'; }
ALL="F-TEST1,F-TEST2,F-TEST3,F-TEST4,F-TEST6"
check_eq "F1 flotte complète (avion inactif F-TEST5 exclu)" "$ALL" "$(immats '')"
check_eq "F2 ?mission=Op Liner (Liner seul)" "F-TEST3" "$(immats '?mission=Op%20Liner')"
check_eq "F3 ?mission=Taxi (Monomoteur,Bimoteur)" "F-TEST1,F-TEST2" "$(immats '?mission=Taxi')"
check_eq "F4 ?mission=Vol Libre (* = tous)" "$ALL" "$(immats '?mission=Vol%20Libre')"
check_eq "F5 ?mission=Mission Jet (aucun avion habilité -> liste vide)" "" "$(immats '?mission=Mission%20Jet')"
check_eq "F6 mission inconnue -> aucun filtre" "$ALL" "$(immats '?mission=NimportQuoi')"
check_eq "F7 ?mission= vide -> aucun filtre" "$ALL" "$(immats '?mission=')"
ctl=$(curl -s "$BASE/api/api_getFlotte.php" | php -r '$d=json_decode(stream_get_contents(STDIN),true); foreach($d["immats"] as $i){ if($i["immat"]=="F-TEST2") echo $i["controle_a_faire"]; }')
check_eq "F8 champ controle_a_faire=1 pour F-TEST2" "1" "$ctl"

echo "== 3. API GET api_getMissions.php (filtre ?type=) =="
miss(){ curl -s "$BASE/api/api_getMissions.php$1" | php -r '$d=json_decode(stream_get_contents(STDIN),true); echo ($d&&!empty($d["success"])) ? implode(",", array_column($d["missions"],"libelle")) : "ERR";'; }
check_eq "M1 toutes les missions actives (Mission Inactive exclue)" "Mission De Contrôle,Mission Jet,Op Liner,Taxi,Vol Libre" "$(miss '')"
check_eq "M2 ?type=Liner" "Mission De Contrôle,Op Liner,Vol Libre" "$(miss '?type=Liner')"
check_eq "M3 ?type=Helico" "Mission De Contrôle,Vol Libre" "$(miss '?type=Helico')"
check_eq "M4 ?type=Bimoteur" "Mission De Contrôle,Taxi,Vol Libre" "$(miss '?type=Bimoteur')"

echo "== 4. API POST api_import_vol_direct.php (validation serveur) =="
postvol(){ local mission="$1" immat="$2" dep="$3" arr="$4" payload="$5" note="$6"; shift 6
  # /!\ curl Windows (mingw) convertit l'UTF-8 en latin1 avec --data-urlencode :
  # on pré-encode la mission en percent-encoding UTF-8 soi-même (comme Uri.EscapeDataString côté C#)
  local menv; menv=$(php -r 'echo urlencode($argv[1]);' "$mission")
  curl -s -X POST "$BASE/api/api_import_vol_direct.php" \
    --data "callsign=TEST01" --data "immatriculation=$immat" \
    --data "departure_icao=$dep" --data "arrival_icao=$arr" \
    --data "departure_fuel=500" --data "arrival_fuel=400" \
    --data "departure_time=2026-06-01T10:00" --data "arrival_time=2026-06-01T11:00" \
    --data "payload=$payload" --data "note_du_vol=$note" \
    --data "mission=$menv" --data "session_token=token-test-123" "$@"
}
vstatus(){ php -r '$d=json_decode(stream_get_contents(STDIN),true); echo $d["status"]??"ERR";'; }
vmsg(){ php -r '$d=json_decode(stream_get_contents(STDIN),true); echo $d["message"]??"";'; }

r=$(postvol "Vol Libre" F-TEST1 "$DEP1" "$ARR1" 100 8);   check_eq "V1 vol valide (mission *) accepté" "success" "$(printf '%s' "$r" | vstatus)"
r=$(postvol "Vol Libre" F-TEST1 "$DEP1" "$ARR1" 100 8);   check_in  "V2 doublon rejeté" "doublon" "$(printf '%s' "$r" | vmsg)"
r=$(postvol "Op Liner" F-TEST1 "$DEP2" "$ARR2" 200 8);    check_in  "V3 mission Liner sur monomoteur rejetée" "incompatible" "$(printf '%s' "$r" | vmsg)"
r=$(postvol "Op Liner" F-TEST3 "$DEP1" "$ARR1" 300 8);    check_eq  "V4 mission Liner sur liner accepté" "success" "$(printf '%s' "$r" | vstatus)"
code=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/api_import_vol_direct.php" --data-urlencode "callsign=TEST01" --data-urlencode "session_token=token-test-123")
check_eq "V5 champ requis manquant -> HTTP 400" "400" "$code"
r=$(postvol "Vol Libre" F-TEST5 "$DEP1" "$ARR2" 400 8);   check_in  "V6 avion inactif rejeté" "inactif" "$(printf '%s' "$r" | vmsg)"
r=$(postvol "Vol Libre" F-TEST2 "$DEP1" "$ARR1" 500 8);   check_in  "V7 avion en attente de contrôle + mission normale -> rejet" "mission de contrôle" "$(printf '%s' "$r" | vmsg)"
r=$(postvol "Mission De Contrôle" F-TEST2 "$DEP1" "$ARR2" 600 8);                          check_in "V8 vol de contrôle sans stall_ok -> rejet" "décrochage" "$(printf '%s' "$r" | vmsg)"
r=$(postvol "Mission De Contrôle" F-TEST2 "$DEP1" "$ARR2" 600 8 --data-urlencode "stall_ok=1"); check_in "V9 bimoteur sans engine_cut_ok -> rejet" "arrêt moteur" "$(printf '%s' "$r" | vmsg)"
r=$(postvol "Mission De Contrôle" F-TEST2 "$DEP1" "$ARR2" 600 8 --data-urlencode "stall_ok=1" --data-urlencode "engine_cut_ok=1"); check_eq "V10 vol de contrôle complet -> accepté" "success" "$(printf '%s' "$r" | vstatus)"
check_eq "V11 controle_a_faire remis à 0 en BDD" "0" "$(sq "SELECT controle_a_faire FROM FLOTTE WHERE immat='F-TEST2'")"
check_eq "V11b status remis à 0 après vol de contrôle" "0" "$(sq "SELECT status FROM FLOTTE WHERE immat='F-TEST2'")"
etat=$(sq "SELECT etat FROM FLOTTE WHERE immat='F-TEST2'"); if [ "$etat" -gt 0 ] 2>/dev/null; then ok "V11c etat (potentiel) restauré après vol de contrôle (>0, usure du vol déduite ensuite)"; else ko "V11c etat restauré | attendu >0 obtenu=$etat"; fi
r=$(postvol "Vol Libre" F-TEST2 "$DEP1" "$ARR2" 700 8);   check_eq  "V12 avion à nouveau utilisable en mission normale" "success" "$(printf '%s' "$r" | vstatus)"
# règle symétrique (commit 5e858b4) : pas de vol de contrôle sur un avion qui n'en attend pas
sq "UPDATE FLOTTE SET controle_a_faire=0 WHERE immat='F-TEST1'"
r=$(postvol "Mission De Contrôle" F-TEST1 "$DEP2" "$ARR1" 800 8 --data-urlencode "stall_ok=1"); check_in "V13 vol de contrôle sur monomoteur sans contrôle en attente -> rejet" "n'est pas en attente" "$(printf '%s' "$r" | vmsg)"
sq "UPDATE FLOTTE SET controle_a_faire=1 WHERE immat='F-TEST1'"
r=$(postvol "Mission De Contrôle" F-TEST1 "$DEP2" "$ARR1" 800 8 --data-urlencode "stall_ok=1"); check_eq "V13b vol de contrôle sur monomoteur en attente (engine_cut non requis) accepté" "success" "$(printf '%s' "$r" | vstatus)"
r=$(postvol "Vol Libre" F-TEST4 "$DEP2" "$ARR2" 900 1);   check_eq  "V14 note=1 (crash) accepté" "success" "$(printf '%s' "$r" | vstatus)"
check_eq "V15 note=1 -> avion en maintenance crash (status=2)" "2" "$(sq "SELECT status FROM FLOTTE WHERE immat='F-TEST4'")"

echo "== 5. Pages web (login, saisie manuelle, fleet, admin) =="
CJ=$(mktemp)
check_eq "W1 GET /login.php -> 200" "200" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/login.php")"
code=$(curl -s -c "$CJ" -o /dev/null -w '%{http_code}' -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw")
check_eq "W2 login TEST01/testpw -> 302" "302" "$code"
page=$(curl -s -b "$CJ" "$BASE/pages/saisie_manuelle.php")
check_eq "W3 GET saisie_manuelle.php (logué) -> 200" "200" "$(curl -s -b "$CJ" -o /dev/null -w '%{http_code}' "$BASE/pages/saisie_manuelle.php")"
check_in "W4 la page embarque les data-types (filtre JS avion->missions)" "data-types" "$page"
# date du vol : hier par défaut (la page refuse sans confirmation un départ de plus de 7 jours)
DSM=$(date -d '-1 day' +%Y-%m-%d)
sm(){ d="${6:-$DSM}"; curl -s -b "$CJ" -X POST "$BASE/pages/saisie_manuelle.php" \
  --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=$1" \
  --data-urlencode "departure_icao=$2" --data-urlencode "arrival_icao=$3" \
  --data-urlencode "departure_fuel=500" --data-urlencode "arrival_fuel=400" \
  --data-urlencode "departure_datetime=${d}T10:00" --data-urlencode "arrival_datetime=${d}T11:00" \
  --data-urlencode "payload=$4" --data-urlencode "note_du_vol=8" --data-urlencode "mission=$5" "${@:7}"; }
check_in "W4b date de départ pré-remplie avec aujourd'hui" "id=\"departure_datetime\" value=\"$(date +%Y-%m-%d)T" "$page"
check_in "W4c date d'arrivée pré-remplie avec aujourd'hui" "id=\"arrival_datetime\" value=\"$(date +%Y-%m-%d)T" "$page"
r=$(sm F-TEST1 "$DEP2" "$ARR1" 1000 "Op Liner"); check_in "W5 saisie manuelle: mission incompatible -> erreur affichée" "incompatible" "$r"
r=$(sm F-TEST1 "$DEP1" "$ARR2" 1100 "Vol Libre"); check_in "W6 saisie manuelle: vol valide -> succès" "Vol ajouté avec succès" "$r"
# départ de plus de 7 jours (erreur de mois du 04/12/2026, SKY2802) : refus tant que la date n'est pas confirmée
DOLD=$(date -d '-35 days' +%Y-%m-%d)
nbt01(){ sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL c JOIN PILOTES p ON p.id=c.pilote_id WHERE p.callsign='TEST01' ${1:-}"; }
nbav=$(nbt01)
r=$(sm F-TEST1 "$DEP1" "$ARR2" 1210 "Vol Libre" "$DOLD"); check_in "W6b départ > 7 jours sans confirmation -> refusé" "plus de 7 jours" "$r"
check_in "W6c la case de confirmation de date apparaît" 'name="confirm_date_ancienne"' "$r"
check_eq "W6d vol non enregistré" "$nbav" "$(nbt01)"
check_in "W6d2 la date saisie par le pilote est gardée (pas remplacée par aujourd'hui)" "id=\"departure_datetime\" value=\"${DOLD}T10:00\"" "$r"
# limite : 8 jours (juste au-delà des 7) refusé ; case cochée + autre erreur : la case reste affichée et cochée
r=$(sm F-TEST1 "$DEP1" "$ARR2" 1212 "Vol Libre" "$(date -d '-8 days' +%Y-%m-%d)"); check_in "W6d3 départ à 8 jours sans confirmation -> refusé" "plus de 7 jours" "$r"
r=$(sm F-TEST1 "$DEP1" "ZZ" 1214 "Vol Libre" "$DOLD" --data-urlencode "confirm_date_ancienne=1"); check_in "W6d4 case cochée + autre erreur -> case toujours affichée et cochée" 'name="confirm_date_ancienne" value="1" checked' "$r"
not_in "W6d5 date confirmée : pas de message de date ancienne" "remonte à plus de" "$r"
# message et case traduits, {n} remplacé (EN puis ES), puis retour en français pour la suite
for lg in "en|more than 7 days ago|I confirm the departure date (flight more than 7 days ago)" "es|hace más de 7 días|Confirmo la fecha de salida (vuelo de hace más de 7 días)"; do
  IFS='|' read -r l m c <<< "$lg"
  r=$(curl -s -b "$CJ" -X POST "$BASE/pages/saisie_manuelle.php?lang=$l" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1" \
    --data-urlencode "departure_icao=$DEP1" --data-urlencode "arrival_icao=$ARR2" --data-urlencode "departure_fuel=500" --data-urlencode "arrival_fuel=400" \
    --data-urlencode "departure_datetime=${DOLD}T10:00" --data-urlencode "arrival_datetime=${DOLD}T11:00" --data-urlencode "payload=1216" --data-urlencode "note_du_vol=8" --data-urlencode "mission=Vol Libre")
  check_in "W6d6 [$l] message de date ancienne traduit" "$m" "$r"; check_in "W6d7 [$l] case de confirmation traduite" "$c" "$r"
done
curl -s -o /dev/null -b "$CJ" "$BASE/pages/saisie_manuelle.php?lang=fr"
check_eq "W6d8 aucun vol enregistré par les refus W6b à W6d7" "$nbav" "$(nbt01)"
r=$(sm F-TEST1 "$DEP1" "$ARR2" 1220 "Vol Libre" "$DOLD" --data-urlencode "confirm_date_ancienne=1"); check_in "W6e départ > 7 jours confirmé -> succès" "Vol ajouté avec succès" "$r"
not_in "W6e2 après le vol enregistré, la case de confirmation disparaît" 'name="confirm_date_ancienne"' "$r"
check_eq "W6f vol enregistré à la date saisie" "1" "$(nbt01 "AND DATE(c.date_vol)='$DOLD'")"
r=$(sm F-TEST1 "$DEP1" "$ARR2" 1230 "Vol Libre" "$(date -d '-6 days' +%Y-%m-%d)"); check_in "W6g départ à 6 jours -> accepté sans confirmation" "Vol ajouté avec succès" "$r"
r=$(curl -s -b "$CJ" -X POST "$BASE/pages/saisie_manuelle.php" --data-urlencode "reset=1"); check_in "W6h après Réinitialiser, date pré-remplie avec aujourd'hui" "id=\"departure_datetime\" value=\"$(date +%Y-%m-%d)T" "$r"
# Réinitialiser ne doit pas déclencher la validation du navigateur (champs required vides : popup, envoi bloqué ; JF 05/12)
check_in "W6i bouton Réinitialiser envoyé sans validation des champs obligatoires" "formnovalidate" "$(printf '%s' "$page" | grep 'name="reset"')"
# garde-fous : le bouton Ajouter garde la validation ; Réinitialiser envoyé par le navigateur avec un formulaire rempli (tous les champs + reset) n'enregistre rien et vide les champs
not_in "W6i2 bouton Ajouter toujours validé par le navigateur" "formnovalidate" "$(printf '%s' "$page" | grep 'type="submit"' | grep -v 'name="reset"')"
nbav=$(nbt01)
r=$(curl -s -b "$CJ" -X POST "$BASE/pages/saisie_manuelle.php" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1" \
    --data-urlencode "departure_icao=$DEP1" --data-urlencode "arrival_icao=$ARR2" --data-urlencode "departure_fuel=500" --data-urlencode "arrival_fuel=400" \
    --data-urlencode "departure_datetime=$(date +%Y-%m-%d)T10:00" --data-urlencode "arrival_datetime=$(date +%Y-%m-%d)T11:00" --data-urlencode "payload=1240" \
    --data-urlencode "note_du_vol=8" --data-urlencode "mission=Vol Libre" --data-urlencode "reset=1")
check_eq "W6i3 Réinitialiser sur un formulaire rempli : aucun vol enregistré" "$nbav" "$(nbt01)"
check_in "W6i4 Réinitialiser sur un formulaire rempli : ICAO départ vidé" 'id="departure_icao" maxlength="4" value=""' "$r"
sq "UPDATE FLOTTE SET controle_a_faire=1 WHERE immat='F-TEST2'"
r=$(curl -s -b "$CJ" "$BASE/pages/fleet.php");         check_in "W7 fleet.php affiche le badge contrôle à faire" "Contrôle post-maintenance à effectuer" "$r"
r=$(curl -s -b "$CJ" "$BASE/admin/admin_missions.php"); check_in "W8 admin_missions.php affiche les cases types_autorises" "types_autorises" "$r"

echo "== 6. Pistes & surfaces (table PISTES, SURFACES, API, admin) =="
check_eq "P1 nb de pistes (28491 - 3 doublons dedup par migration 012)" "28488" "$(sq "SELECT COUNT(*) FROM PISTES")"
check_eq "P2 nb de codes surface" "9" "$(sq "SELECT COUNT(*) FROM SURFACES")"
check_eq "P3 nb de surfaces distinctes en base (9 codes, NULL exclu par DISTINCT)" "9" "$(sq "SELECT COUNT(DISTINCT surface) FROM PISTES")"
check_eq "P4 surface FK valide (hors SURFACES)" "0" "$(sq "SELECT COUNT(*) FROM PISTES p LEFT JOIN SURFACES s ON s.code=p.surface WHERE p.surface IS NOT NULL AND s.code IS NULL")"
check_eq "P4b plus de colonne surface_code (migration 012)" "0" "$(sq "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='VA_Database' AND TABLE_NAME='PISTES' AND COLUMN_NAME='surface_code'")"
check_eq "P4c unicite designation par aeroport" "0" "$(sq "SELECT COUNT(*) FROM (SELECT aeroport_ident, designation FROM PISTES WHERE designation IS NOT NULL GROUP BY 1,2 HAVING COUNT(*)>1) x")"
check_eq "P5 AA00 = 1 piste 2-20 / 198 m / TURF" "2-20|198|TURF" "$(sq "SELECT CONCAT(designation,'|',longueur_m,'|',surface) FROM PISTES WHERE aeroport_ident='AA00'")"
check_eq "P6 AA06 = 2 pistes" "2" "$(sq "SELECT COUNT(*) FROM PISTES WHERE aeroport_ident='AA06'")"
check_eq "P7 FK cascade : pas de piste orpheline" "0" "$(sq "SELECT COUNT(*) FROM PISTES p LEFT JOIN AEROPORTS a ON a.ident=p.aeroport_ident WHERE a.ident IS NULL")"
api=$(curl -s "$BASE/api/api_getAirports.php")
check_in "P8 api_getAirports expose pistes[]" '"pistes"' "$api"
check_in "P9 api_getAirports retrocompat SimAddon (Longueur_de_piste en m)" '"Longueur_de_piste"' "$api"
aa00pistes=$(printf '%s' "$api" | php -r '$d=json_decode(stream_get_contents(STDIN),true); foreach($d["aeroports"] as $a){ if($a["ident"]==="AA00"){ echo is_string($a["pistes"]) ? $a["pistes"] : json_encode($a["pistes"]); } }')
check_in "P10 AA00 pistes=[2-20,198m,TURF]" '"longueur_m":198' "$aa00pistes"
aa00legacy=$(printf '%s' "$api" | php -r '$d=json_decode(stream_get_contents(STDIN),true); foreach($d["aeroports"] as $a){ if($a["ident"]==="AA00"){ echo $a["Longueur_de_piste"] ?? ""; } }')
check_eq "P10b AA00 Longueur_de_piste legacy = 198 (mètres, sans conversion ft)" "198" "$aa00legacy"
check_eq "P11 admin_surfaces.php -> 200" "200" "$(curl -s -b "$CJ" -o /dev/null -w '%{http_code}' "$BASE/admin/admin_surfaces.php")"
r=$(curl -s -b "$CJ" "$BASE/admin/admin_surfaces.php"); check_in "P12 admin_surfaces affiche 9 codes" "Codes de surface" "$r"
r=$(curl -s -b "$CJ" -X POST "$BASE/admin/admin_aeroport.php" --data-urlencode "action=rechercher" --data-urlencode "ident=AA06")
check_in "P13 admin_aeroport AA06 affiche le select surfaces" 'name="pistes[' "$r"
check_in "P14 select surfaces alimente par SURFACES (libelle seul, value=code)" 'value="UNK">Inconnu</option>' "$r"
# ICAO recherché rappelé en lecture seule juste au-dessus du nom (JF, 16/12/2026 : il disparaissait de la page)
check_in "P15 ICAO recherché affiché en lecture seule" 'value="AA06" readonly' "$r"
check_eq "P15b champ ICAO juste avant le nom" "ok" "$(printf '%s' "$r" | tr -d '\n' | grep -q 'value="AA06" readonly>[[:space:]]*</label>[[:space:]]*<label>Nom :' && echo ok || echo ko)"
r=$(curl -s -b "$CJ" -X POST "$BASE/admin/admin_aeroport.php" --data-urlencode "action=rechercher" --data-urlencode "ident= zz9q ")
check_in "P15c ICAO inconnu (création) : rappelé en majuscules, sans espaces" 'value="ZZ9Q" readonly' "$r"
r=$(curl -s -b "$CJ" -X POST "$BASE/admin/admin_aeroport.php" --data-urlencode "action=rechercher" --data-urlencode 'ident=X"><B>')
not_in "P15d ICAO saisi échappé (pas de HTML injecté)" '"><B>" readonly' "$r"
rm -f "$CJ"

echo "== 7. Script maintenance : status=0 dès la sortie (sélectionnable ACARS) =="
# F-TEST3 entre en maintenance (usure), F-TEST2 simulé en attente de contrôle, F-TEST4 reset
sq "UPDATE FLOTTE SET status=1, etat=0, compteur_immo=1, controle_a_faire=0 WHERE immat='F-TEST3'"
sq "UPDATE FLOTTE SET status=0, etat=0, compteur_immo=0, controle_a_faire=1 WHERE immat='F-TEST2'"
sq "UPDATE FLOTTE SET status=0, etat=100, compteur_immo=0, controle_a_faire=0 WHERE immat='F-TEST4'"
# NB: sous Git Bash, /var/... serait manglé en C:/... -> on passe par sh -c 'cd ...'
timeout 60 docker exec -e SIMWEB_MAIL_SUMMARY=0 simweb-web-test sh -c 'cd /var/www/html && php scripts/maintenance.php' >/dev/null 2>&1
check_eq "M1 sortie maintenance usure -> status=0 (sélectionnable ACARS)" "0" "$(sq "SELECT status FROM FLOTTE WHERE immat='F-TEST3'")"
check_eq "M2 sortie maintenance usure -> controle_a_faire=1" "1" "$(sq "SELECT controle_a_faire FROM FLOTTE WHERE immat='F-TEST3'")"
check_eq "M3 sortie maintenance usure -> etat=0 (potentiel non restauré)" "0" "$(sq "SELECT etat FROM FLOTTE WHERE immat='F-TEST3'")"
# Garde-fou : un 2e passage ne doit pas remettre en maintenance un avion en attente de contrôle (etat=0)
timeout 60 docker exec -e SIMWEB_MAIL_SUMMARY=0 simweb-web-test sh -c 'cd /var/www/html && php scripts/maintenance.php' >/dev/null 2>&1
check_eq "M4 garde-fou boucle : F-TEST2 (controle_a_faire=1, etat=0) reste status=0" "0" "$(sq "SELECT status FROM FLOTTE WHERE immat='F-TEST2'")"
check_eq "M5 garde-fou boucle : F-TEST2 toujours controle_a_faire=1" "1" "$(sq "SELECT controle_a_faire FROM FLOTTE WHERE immat='F-TEST2'")"
check_eq "M6 garde-fou boucle : F-TEST3 toujours controle_a_faire=1" "1" "$(sq "SELECT controle_a_faire FROM FLOTTE WHERE immat='F-TEST3'")"
fl=$(immats '')
check_in "M7 F-TEST3 présent dans api_getFlotte (sélectionnable ACARS)" "F-TEST3" "$fl"
# Hélicoptère (F-TEST4, H125, catégorie Helico) : pas de vol de contrôle, remis en service à la sortie (JF, 13/12/2026)
# Attendu : status etat controle_a_faire compteur_immo
etatH() { sq "SELECT CONCAT(status,' ',ROUND(etat),' ',controle_a_faire,' ',compteur_immo) FROM FLOTTE WHERE immat='F-TEST4'"; }
sq "UPDATE FLOTTE SET status=1, etat=0, compteur_immo=1, controle_a_faire=0 WHERE immat='F-TEST4'"
timeout 60 docker exec -e SIMWEB_MAIL_SUMMARY=0 simweb-web-test sh -c 'cd /var/www/html && php scripts/maintenance.php' >/dev/null 2>&1
check_eq "M8 hélico, sortie maintenance usure : en service sans vol de contrôle" "0 100 0 0" "$(etatH)"
check_in "M8b hélico : MAINTENANCES_LOG le dit" "hélicoptère : remis en service" "$(sq "SELECT commentaire FROM MAINTENANCES_LOG WHERE appareil_id=(SELECT id FROM FLOTTE WHERE immat='F-TEST4') ORDER BY id DESC LIMIT 1")"
sq "UPDATE FLOTTE SET status=2, etat=0, compteur_immo=3, controle_a_faire=0 WHERE immat='F-TEST4'"
timeout 60 docker exec -e SIMWEB_MAIL_SUMMARY=0 simweb-web-test sh -c 'cd /var/www/html && php scripts/maintenance.php' >/dev/null 2>&1
check_eq "M9 hélico, sortie maintenance crash : en service sans vol de contrôle" "0 100 0 0" "$(etatH)"
check_eq "M10 avion (F-TEST3) toujours en attente de contrôle après ces passages" "1" "$(sq "SELECT controle_a_faire FROM FLOTTE WHERE immat='F-TEST3'")"
sq "UPDATE FLOTTE SET status=0, etat=100, compteur_immo=0, controle_a_faire=0 WHERE immat='F-TEST4'"

echo "== 8. Sécurité : paramètre lang et échappement (rapport_grades) =="
CL=$(mktemp); CA=$(mktemp)
r=$(curl -s "$BASE/index.php?lang=../api/api_getMissions"); not_in "S1 ?lang=../ n'inclut pas un autre fichier PHP" '"missions"' "$r"
check_in "S1b repli sur le français" '<html lang="fr">' "$r"
XSS='fr"><script>alert(1)</script>'
r=$(curl -s -c "$CL" -G "$BASE/index.php" --data-urlencode "lang=$XSS"); not_in "S2 ?lang= non réinjecté dans le HTML" '<script>alert(1)' "$r"
r=$(curl -s -b "$CL" "$BASE/index.php"); not_in "S3 valeur invalide non gardée en session" '<script>alert(1)' "$r"
# session empoisonnée avant le correctif : doit être nettoyée (inclusion et affichage)
docker exec simweb-web-test sh -c 'printf "%s" "lang|s:22:\"../api/api_getMissions\";" > /tmp/sess_audits4a && printf "%s" "lang|s:29:\"fr\"><script>alert(1)</script>\";" > /tmp/sess_audits4b && chown www-data /tmp/sess_audits4a /tmp/sess_audits4b'
r=$(curl -s -H "Cookie: PHPSESSID=audits4a" "$BASE/index.php"); not_in "S4a ancienne session piégée : pas d'inclusion" '"missions"' "$r"
r=$(curl -s -H "Cookie: PHPSESSID=audits4b" "$BASE/index.php"); not_in "S4b ancienne session piégée : pas de XSS" '<script>alert(1)' "$r"
code=$(curl -s -o /dev/null -w '%{http_code}' -g "$BASE/index.php?lang[]=fr"); check_eq "S5 ?lang[]=fr (tableau) -> 200" "200" "$code"
for l in en es fr; do r=$(curl -s -b "$CL" -c "$CL" "$BASE/index.php?lang=$l"); check_in "S6 lang=$l accepté" "<html lang=\"$l\">" "$r"; done
curl -s -b "$CL" -c "$CL" -o /dev/null "$BASE/index.php?lang=en"; r=$(curl -s -b "$CL" "$BASE/pages/about.php"); check_in "S7 langue conservée d'une page à l'autre" '<html lang="en">' "$r"
r=$(curl -s -b "$CL" -c "$CL" "$BASE/index.php?lang=zz"); check_in "S7b langue inconnue : on garde la langue en cours" '<html lang="en">' "$r"
sq "DELETE FROM PILOTES WHERE callsign='SKY9998'"
# insertion directe : passer par register.php enverrait un mail à l'admin
NOM8='"><b id=xss8>'
sq "INSERT INTO PILOTES (callsign,password,prenom,nom,email,admin,grade_id,revenus,actif) VALUES ('SKY9998','x','$NOM8','Test','xss8@example.invalid',0,1,0,1)"
check_eq "S8 pilote de test créé" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE callsign='SKY9998'")"
curl -s -c "$CA" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
r=$(curl -s -b "$CA" "$BASE/pages/rapport_grades.php")
check_in "S9 rapport_grades liste le pilote" 'data-callsign="sky9998"' "$r"
not_in "S9b nom du pilote échappé dans rapport_grades" '"><b id=xss8>' "$r"
check_in "S9c attribut data-nom normal inchangé" 'data-nom="jean test"' "$r"
sq "DELETE FROM PILOTES WHERE callsign='SKY9998'"
rm -f "$CL" "$CA"

echo "== 9. Photo d'avion : réduction automatique et messages (admin_fleet_image) =="
# Images fabriquées dans le conteneur (GD), puis copiées pour les envois HTTP
docker exec simweb-web-test sh -c 'rm -rf /tmp/img && mkdir -p /tmp/img'
docker exec simweb-web-test php -r '
mt_srand(7);
$i = imagecreatetruecolor(4000, 3000);
for ($k = 0; $k < 150000; $k++) { imagesetpixel($i, mt_rand(0, 3999), mt_rand(0, 2999), mt_rand(0, 0xFFFFFF)); }
imagejpeg($i, "/tmp/img/gros.jpg", 60);
$p = imagecreatetruecolor(800, 600); imagesavealpha($p, true); imagealphablending($p, false);
imagefill($p, 0, 0, imagecolorallocatealpha($p, 0, 0, 0, 127)); imagepng($p, "/tmp/img/transp.png");
imagegif(imagecreatetruecolor(300, 200), "/tmp/img/a.gif");
if (function_exists("imagewebp")) { imagewebp(imagecreatetruecolor(300, 200), "/tmp/img/a.webp"); }
$s = imagecreatetruecolor(400, 300); imagejpeg($s, "/tmp/img/petit.jpg", 90);
file_put_contents("/tmp/img/faux.jpg", "<?php echo 1; ?>");
file_put_contents("/tmp/img/doc.txt", "texte");'
U=$(docker exec simweb-web-test php -r '
require "/var/www/html/includes/image_avion.php";
foreach (["gros.jpg", "transp.png", "a.gif", "a.webp", "petit.jpg", "faux.jpg"] as $f) {
    $d = "/tmp/img/out_" . $f . ".jpg";
    $c = image_avion_enregistrer("/tmp/img/" . $f, $d);
    $s = @getimagesize($d);
    $blanc = "";
    if ($f === "transp.png" && $s) { $im = imagecreatefromjpeg($d); $rgb = imagecolorat($im, 10, 10); $blanc = (($rgb >> 16) & 255) > 240 && ($rgb & 255) > 240 ? ":blanc" : ":pasblanc"; }
    echo $f . "=" . $c . ($s ? ":" . max($s[0], $s[1]) . ":" . $s[2] . ":" . (filesize($d) <= 250 * 1024 ? "leger" : "lourd") : ":aucun") . $blanc . " ";
}
echo "lourd=" . image_avion_enregistrer("/tmp/img/gros.jpg", "/tmp/img/out_lourd.jpg", 1000) . (file_exists("/tmp/img/out_lourd.jpg") ? ":fichier" : ":aucun") . " ";
echo "dossier=" . image_avion_enregistrer("/tmp/img/petit.jpg", "/tmp/img/absent/x.jpg") . (glob("/tmp/img/absent*") ? ":reste" : ":propre") . " ";
echo "tmp=" . (glob("/tmp/img/*.tmp") ? "reste" : "propre");
')
check_eq "P0 image de test entre 250 Ko et 2 Mo" "1" "$(docker exec simweb-web-test sh -c 's=$(stat -c %s /tmp/img/gros.jpg); [ $s -gt 256000 ] && [ $s -lt 2000000 ] && echo 1')"
check_in "P1 gros JPEG 4000x3000 -> réduit (1600 px max), JPEG, <= 250 Ko" "gros.jpg=ok:1600:2:leger" "$U"
check_in "P2 PNG transparent -> JPEG à fond blanc" "transp.png=ok:800:2:leger:blanc" "$U"
check_in "P3 GIF accepté -> JPEG" "a.gif=ok:300:2:leger" "$U"
if [ "$(docker exec simweb-web-test php -r 'echo function_exists("imagecreatefromwebp") ? 1 : 0;')" = 1 ]; then check_in "P4 WEBP accepté -> JPEG" "a.webp=ok:300:2:leger" "$U"; else check_in "P4 WEBP sans support GD -> refus propre (format)" "a.webp=format:aucun" "$U"; fi
check_in "P5 petit JPEG accepté" "petit.jpg=ok:400:2:leger" "$U"
check_in "P6 faux JPEG (contenu PHP) refusé, rien écrit" "faux.jpg=format:aucun" "$U"
check_in "P7 impossible sous la limite -> trop_lourd, rien écrit" "lourd=trop_lourd:aucun" "$U"
check_in "P8 écriture impossible -> ecriture, pas de reste" "dossier=ecriture:propre" "$U"
check_in "P9 aucun fichier .tmp laissé" "tmp=propre" "$U"

IMG=$(mktemp -d)
for f in gros.jpg transp.png faux.jpg doc.txt; do docker cp "simweb-web-test:/tmp/img/$f" "$IMG/$f" >/dev/null; done
head -c 3000000 /dev/urandom > "$IMG/3mo.jpg"
head -c 10000000 /dev/urandom > "$IMG/10mo.jpg"
CI=$(mktemp)
curl -s -c "$CI" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
FLEETDIR=/var/www/html/assets/images/fleet
docker exec simweb-web-test sh -c "rm -f $FLEETDIR/F-TEST1.jpg $FLEETDIR/F-TEST2.jpg"
up(){ curl -s -b "$CI" -o /dev/null -w '%{http_code} %{redirect_url}' -F "immat=$1" -F "image=@$2" "$BASE/scripts/admin_fleet_image.php"; }
r=$(up F-TEST1 "$IMG/gros.jpg"); check_in "P10 envoi gros JPEG -> retour fleet.php?immat=F-TEST1&img=ok" "302 $BASE/pages/fleet.php?immat=F-TEST1&img=ok" "$r"
check_eq "P11 fichier enregistré sous F-TEST1.jpg, <= 250 Ko" "1" "$(docker exec simweb-web-test sh -c "[ -f $FLEETDIR/F-TEST1.jpg ] && [ \$(stat -c %s $FLEETDIR/F-TEST1.jpg) -le 256000 ] && echo 1")"
r=$(up F-TEST2 "$IMG/transp.png"); check_in "P12 envoi PNG -> img=ok, enregistré en .jpg" "img=ok" "$r"
check_eq "P12b F-TEST2.jpg existe, pas de F-TEST2.png" "1" "$(docker exec simweb-web-test sh -c "[ -f $FLEETDIR/F-TEST2.jpg ] && [ ! -e $FLEETDIR/F-TEST2.png ] && echo 1")"
r=$(up F-TEST1 "$IMG/faux.jpg"); check_in "P13 faux JPEG -> img=format" "img=format" "$r"
r=$(up F-TEST1 "$IMG/doc.txt"); check_in "P14 fichier .txt -> img=format" "img=format" "$r"
r=$(up "" "$IMG/gros.jpg"); check_in "P15 sans immat -> img=invalide" "img=invalide" "$r"
r=$(curl -s -b "$CI" -o /dev/null -w '%{redirect_url}' -F "immat=F-TEST1" "$BASE/scripts/admin_fleet_image.php"); check_in "P16 sans fichier -> img=invalide" "img=invalide" "$r"
r=$(curl -s -b "$CI" -o /dev/null -w '%{redirect_url}' "$BASE/scripts/admin_fleet_image.php"); check_in "P17 GET -> img=invalide" "img=invalide" "$r"
r=$(up F-TEST1 "$IMG/3mo.jpg"); check_in "P18 plus gros que upload_max_filesize -> img=trop_gros, immat gardée" "immat=F-TEST1&img=trop_gros" "$r"
r=$(curl -s -b "$CI" -w '%{redirect_url}' -F "immat=F-TEST1" -F "image=@$IMG/10mo.jpg" "$BASE/scripts/admin_fleet_image.php"); check_in "P19 plus gros que post_max_size -> retour fleet.php?img=trop_gros (redirection ou page de renvoi)" "fleet.php?img=trop_gros" "$r"
r=$(curl -s -w '%{redirect_url}' -F "immat=F-TEST1" -F "image=@$IMG/10mo.jpg" "$BASE/scripts/admin_fleet_image.php"); check_in "P19b idem sans connexion (rien enregistré, la page flotte reste protégée)" "fleet.php?img=trop_gros" "$r"
r=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -F "immat=F-TEST1" -F "image=@$IMG/gros.jpg" "$BASE/scripts/admin_fleet_image.php"); check_in "P20 sans connexion -> renvoyé à l'accueil" "302 $BASE/index.php" "$r"
docker exec simweb-web-test sh -c "rm -f $FLEETDIR/F-TEST1.jpg"
sq "UPDATE PILOTES SET admin=0 WHERE callsign='TEST01'"
r=$(up F-TEST1 "$IMG/gros.jpg"); check_in "P20b pilote connecté non admin -> refusé" "302 $BASE/index.php" "$r"
sq "UPDATE PILOTES SET admin=1 WHERE callsign='TEST01'"
check_eq "P20c rien enregistré pour un non-admin" "0" "$(docker exec simweb-web-test sh -c "ls $FLEETDIR/F-TEST1.jpg 2>/dev/null | wc -l")"
r=$(curl -s -b "$CI" "$BASE/pages/fleet.php?immat=F-TEST1&img=ok"); check_in "P21 message de succès affiché" "Image enregistrée." "$r"
check_in "P21b anti-cache sur l'image après envoi" "'?v=' + Date.now()" "$r"
check_in "P21c formats acceptés dans le formulaire" 'accept=".jpg,.jpeg,.png,.gif,.webp"' "$r"
not_in "P21d pas de titre « Actions » au-dessus de l'envoi de photo (JF, 09/12/2026)" '+ "Actions" +' "$r"
r=$(curl -s -b "$CI" "$BASE/pages/fleet.php?img=trop_gros"); check_in "P22 message trop gros avec la limite du serveur" "limite : $(docker exec simweb-web-test php -r 'echo ini_get("upload_max_filesize");')" "$r"
r=$(curl -s -b "$CI" -G "$BASE/pages/fleet.php" --data-urlencode 'img=<script>x</script>'); not_in "P23 code inconnu : rien d'affiché ni de réinjecté" "<script>x</script>" "$r"
not_in "P23b pas de bloc message pour un code inconnu" 'class="message-error"' "$r"
L=$(docker exec simweb-web-test php -r '
$codes = ["ok","trop_gros","format","dimensions","gd","trop_lourd","ecriture","envoi","invalide"];
foreach (["fr","en","es"] as $l) { ob_start(); $a = include "/var/www/html/lang/$l.php"; ob_end_clean(); $m = 0; foreach ($codes as $c) { if (empty($a["fleet_img_$c"])) $m++; } echo "$l:$m "; }')
check_eq "P24 9 messages présents en fr, en, es" "fr:0 en:0 es:0 " "$L"
docker exec simweb-web-test sh -c "rm -f $FLEETDIR/F-TEST1.jpg $FLEETDIR/F-TEST2.jpg; rm -rf /tmp/img"
rm -rf "$IMG" "$CI"

echo "== 10. API carburant api_fuel_stats.php (unité kg, erreur SQL masquée) =="
sq "DELETE c FROM CARNET_DE_VOL_GENERAL c JOIN FLOTTE f ON f.id=c.appareil_id WHERE f.immat='F-TESTF'"
sq "DELETE FROM FLOTTE WHERE immat='F-TESTF'"; sq "DELETE FROM FLEET_TYPE WHERE fleet_type='Fuel Test'"
sq "INSERT INTO FLEET_TYPE (fleet_type,type,cout_horaire,cout_appareil,cout_maintenance) VALUES ('Fuel Test','Liner',1,1,1)"
sq "INSERT INTO FLOTTE (fleet_type,immat,localisation,hub,status,etat,fuel_restant,compteur_immo,en_vol,nb_maintenance,Actif) SELECT id,'F-TESTF','$DEP1','$DEP1',0,100,100,0,0,0,1 FROM FLEET_TYPE WHERE fleet_type='Fuel Test'"
PID=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST01'"); AID=$(sq "SELECT id FROM FLOTTE WHERE immat='F-TESTF'")
for a in 0 0 0 1; do sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule) VALUES (CURDATE(),$PID,$AID,'$DEP1','$ARR1',500,400,'10:00','11:00','01:00:00',$a)"; done
# crash (note 1, 500 → 0 kg, accepté depuis le 16/12/2026) : écarté des statistiques (JF, 16/12/2026) ;
# une note 2 et une note absente (anciens vols) restent comptées : 3 vols à 100 kg ci-dessus + 1 note 2 à 100 kg
sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule,note_du_vol) VALUES (CURDATE(),$PID,$AID,'$DEP1','$ARR1',500,0,'10:00','11:00','01:00:00',0,1), (CURDATE(),$PID,$AID,'$DEP1','$ARR1',500,400,'10:00','11:00','01:00:00',0,2)"
FS=$(curl -s "$BASE/api/api_fuel_stats.php")
ft(){ printf '%s' "$FS" | php -r '$d=json_decode(stream_get_contents(STDIN),true); foreach($d["fleet_types"] as $f){ if($f["label"]=="Fuel Test"){ echo $f[$argv[1]]; } }' "$1"; }
check_eq "U1 unité annoncée : kg" "kg" "$(printf '%s' "$FS" | php -r '$d=json_decode(stream_get_contents(STDIN),true); echo $d["units"]["fuel"];')"
not_in "U2 plus aucun champ en litres" "_l_per_" "$FS"
not_in "U2b plus de total_fuel_l" '"total_fuel_l"' "$FS"
check_eq "U3 vol annulé et crash (note 1) écartés, note 2 gardée (4 vols)" "4" "$(ft nb_vols)"
check_eq "U4 total_fuel_kg = 4 x 100 (pas les 500 kg du crash)" "400" "$(ft total_fuel_kg)"
check_eq "U5 conso_kg_per_h = 100" "100" "$(ft conso_kg_per_h)"
NM=$(ft total_nm); CNM=$(ft conso_kg_per_nm)
check_eq "U6 conso_kg_per_nm = total_fuel_kg / total_nm" "$(php -r "echo round(400/$NM,4);")" "$CNM"
check_in "U7 global en kg" '"conso_kg_per_nm"' "$(printf '%s' "$FS" | php -r '$d=json_decode(stream_get_contents(STDIN),true); echo json_encode($d["global"]);')"
check_eq "U7b prix_kg présent, égal à prix_litre (ancien nom gardé)" "ok" "$(printf '%s' "$FS" | php -r '$d=json_decode(stream_get_contents(STDIN),true); echo (array_key_exists("prix_kg",$d) && $d["prix_kg"]===$d["prix_litre"]) ? "ok" : "ko";')"
# un vol sans durée (temps_vol 00:00:00) ne compte pas dans la conso horaire (09/12/2026)
CH10=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/fonctions_fuel_stats.php"; $r=fuel_stats_build_response([["id"=>1,"label"=>"A"]], [["fleet_type_id"=>1,"fuel_kg"=>100,"dist_nm"=>100,"duree_s"=>3600],["fleet_type_id"=>1,"fuel_kg"=>100,"dist_nm"=>100,"duree_s"=>0]], 1.0); echo $r["fleet_types"][0]["conso_kg_per_h"], " ", $r["global"]["conso_kg_per_h"], " ", $r["fleet_types"][0]["total_fuel_kg"], " ", (array_key_exists("fuel_kg_avec_duree", $r["fleet_types"][0]) ? "fuite" : "ok");' 2>&1)
check_eq "U9 vol sans durée : conso horaire 100 kg/h (type et global), carburant total 200, pas de champ interne dans le JSON" "100 100 200 ok" "$CH10"
sq "RENAME TABLE CARNET_DE_VOL_GENERAL TO CARNET_TMP_TEST"
ERR=$(curl -s -w ' HTTP%{http_code}' "$BASE/api/api_fuel_stats.php")
sq "RENAME TABLE CARNET_TMP_TEST TO CARNET_DE_VOL_GENERAL"
check_in "U8 erreur SQL : HTTP 500 et message générique" '"Erreur lors du calcul des statistiques carburant."} HTTP500' "$ERR"
not_in "U8b ni nom de table ni détail SQL" "CARNET" "$ERR"
not_in "U8c pas de SQLSTATE" "SQLSTATE" "$ERR"
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE appareil_id=$AID"; sq "DELETE FROM FLOTTE WHERE id=$AID"; sq "DELETE FROM FLEET_TYPE WHERE fleet_type='Fuel Test'"

echo "== 11. Authentification des API d'écriture SimAddon (G-05, G-06) =="
# Deuxième pilote et jetons : TEST02 (token-test-456), jeton expiré dans le délai de grâce, jeton expiré hors délai
sq "DELETE FROM simaddon_tokens WHERE token IN ('token-test-456','token-grace','token-perime')"
sq "DELETE FROM PILOTES WHERE callsign='TEST02'"
sq "INSERT INTO PILOTES (callsign, grade_id, password, prenom, nom, email, admin, actif) VALUES ('TEST02',1,'x','Paul','Test','test2@localhost.local',0,1)"
PID2=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST02'")
sq "INSERT INTO simaddon_tokens (user_id, token, expires_at) VALUES ($PID2,'token-test-456',NULL), ($PID,'token-grace',NOW() - INTERVAL 2 HOUR), ($PID,'token-perime',NOW() - INTERVAL 30 HOUR)"
nbvols(){ sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID"; }
# vol complet avec un jeton donné ; renvoie "code_http corps"
volauth(){ curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" \
    --data "callsign=${2:-TEST01}" --data "immatriculation=F-TEST1" \
    --data "departure_icao=$ARR2" --data "arrival_icao=$DEP2" \
    --data "departure_fuel=$3" --data "arrival_fuel=400" \
    --data "departure_time=2026-06-02T10:00" --data "arrival_time=2026-06-02T11:00" \
    --data "payload=0" --data "note_du_vol=8" --data "mission=Vol%20Libre" --data "session_token=$1"; }
sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100 WHERE immat='F-TEST1'"
N0=$(nbvols)
r=$(volauth "jeton-bidon" TEST01 501);   check_in "A1 import, jeton inconnu -> HTTP 401" "HTTP401" "$r"
check_in "A1b message explicite (reconnexion)" "reconnectez-vous" "$r"
r=$(volauth "token-test-456" TEST01 502); check_in "A2 import, jeton d'un autre pilote -> HTTP 401" "HTTP401" "$r"
r=$(volauth "token-perime" TEST01 503);   check_in "A3 import, jeton expiré depuis 30 h -> HTTP 401" "HTTP401" "$r"
check_eq "A4 aucun vol créé par A1 à A3" "$N0" "$(nbvols)"
r=$(volauth "token-grace" TEST01 504);    check_in "A5 import, jeton expiré depuis 2 h (délai de grâce) -> accepté" '"status":"success"' "$r"
r=$(volauth "token-test-123" TEST01 505); check_in "A6 import, bon jeton -> accepté" '"status":"success"' "$r"
check_eq "A6b deux vols créés (A5, A6)" "$((N0+2))" "$(nbvols)"
# api_update_status
st(){ curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_update_status.php" --data "callsign=TEST01" --data "plane=F-TEST1" \
    --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" --data "flying=1" --data "latitude=45.5" --data "longitude=4.5" "$@"; }
r=$(st);                                   check_in "A7 statut sans jeton -> HTTP 401" "HTTP401" "$r"
check_eq "A7b aucune ligne Live_FLIGHTS créée" "0" "$(sq "SELECT COUNT(*) FROM Live_FLIGHTS WHERE Callsign='TEST01'")"
r=$(st --data "session_token=token-test-456"); check_in "A8 statut, jeton d'un autre pilote -> HTTP 401" "HTTP401" "$r"
r=$(st --data "session_token=token-test-123"); check_in "A9 statut, bon jeton -> succès" '"status":"success"' "$r"
check_eq "A9b ligne Live_FLIGHTS créée" "1" "$(sq "SELECT COUNT(*) FROM Live_FLIGHTS WHERE Callsign='TEST01'")"
sq "DELETE FROM Live_FLIGHTS WHERE Callsign='TEST01'"
sq "UPDATE FLOTTE SET en_vol=0 WHERE immat='F-TEST1'"
# réservations : une pour TEST01 (F-TEST3), une pour TEST02 (F-TEST4)
sq "DELETE FROM RESERVATIONS WHERE pilote_id IN ($PID,$PID2)"
sq "INSERT INTO RESERVATIONS (ligne_id,pilote_id,immat,statut) VALUES (99001,$PID,'F-TEST3','reserved'),(99002,$PID2,'F-TEST4','reserved')"
RID2=$(sq "SELECT id FROM RESERVATIONS WHERE pilote_id=$PID2")
resa(){ local api=$1; shift; curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/$api.php" "$@"; }
code=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/api/api_complete_reservation.php?callsign=TEST01&debug=1")
check_eq "A10 complete_reservation en GET -> HTTP 405" "405" "$code"
code=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/api/api_consume_reservation.php?callsign=TEST01")
check_eq "A10b consume_reservation en GET -> HTTP 405" "405" "$code"
r=$(resa api_consume_reservation --data "callsign=TEST01" --data "immat=F-TEST3"); check_in "A11 consume sans jeton -> HTTP 401" "HTTP401" "$r"
check_eq "A11b réservation toujours 'reserved'" "reserved" "$(sq "SELECT statut FROM RESERVATIONS WHERE pilote_id=$PID")"
r=$(resa api_consume_reservation --data "callsign=TEST01" --data "reservation_id=$RID2" --data "session_token=token-test-123"); check_in "A12 consume de la réservation d'un autre pilote -> rien" '"consumed":false' "$r"
check_eq "A12b réservation de TEST02 intacte" "reserved" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID2")"
r=$(resa api_consume_reservation --data "callsign=TEST01" --data "immat=F-TEST3" --data "session_token=token-test-123" --data "departureIcao=$DEP1"); check_in "A13 consume avec bon jeton (format SimAddon 6.1.1) -> consommée" '"consumed":true' "$r"
check_eq "A13b statut in_flight" "in_flight" "$(sq "SELECT statut FROM RESERVATIONS WHERE pilote_id=$PID")"
r=$(resa api_complete_reservation --data "callsign=TEST01" --data "immat=F-TEST3" --data "session_token=token-test-456"); check_in "A14 complete avec le jeton d'un autre pilote -> HTTP 401" "HTTP401" "$r"
r=$(resa api_complete_reservation --data "callsign=TEST01" --data "pilote_id=$PID2" --data "session_token=token-test-123"); check_in "A15 pilote_id reçu ignoré : clôt la réservation de TEST01" '"completed":true' "$r"
check_eq "A15b réservation de TEST01 terminée" "completed" "$(sq "SELECT statut FROM RESERVATIONS WHERE pilote_id=$PID")"
check_eq "A15c réservation de TEST02 intacte" "reserved" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID2")"
r=$(resa api_complete_reservation --data "callsign=TEST01" --data "session_token=token-test-123" --data "debug=1"); not_in "A16 plus de mode debug (pas de trace)" '"trace"' "$r"
check_eq "A17 jeton absent des logs" "0" "$(docker exec simweb-web-test sh -c "grep -rl 'token-test-123' /var/www/html/scripts/logs /var/www/html/logs 2>/dev/null | wc -l")"
sq "DELETE FROM RESERVATIONS WHERE pilote_id IN ($PID,$PID2)"
sq "DELETE FROM simaddon_tokens WHERE token IN ('token-test-456','token-grace','token-perime')"
sq "DELETE FROM PILOTES WHERE callsign='TEST02'"

echo "== 12. Temps de vol sans les pauses (flight_time_seconds, facultatif) =="
sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100 WHERE immat='F-TEST1'"
# volt <fuel_dep> <heure_dep> <heure_arr> [champs curl en plus] ; affiche le temps_vol enregistré
volt(){ local f=$1 d=$2 a=$3; shift 3
  curl -s -o /dev/null -X POST "$BASE/api/api_import_vol_direct.php" \
    --data "callsign=TEST01" --data "immatriculation=F-TEST1" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR2" \
    --data "departure_fuel=$f" --data "arrival_fuel=300" --data "departure_time=$d" --data "arrival_time=$a" \
    --data "payload=0" --data "note_du_vol=8" --data "mission=Vol%20Libre" --data "session_token=token-test-123" "$@"
  sq "SELECT temps_vol FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID AND fuel_depart=$f ORDER BY id DESC LIMIT 1"; }
check_eq "T1 sans le champ (SimAddon 6.1.1) : arrivée - départ" "01:00:00" "$(volt 601 10:00 11:00)"
check_eq "T2 durée sans pause 3000 s -> 00:50:00" "00:50:00" "$(volt 602 10:00 11:00 --data flight_time_seconds=3000)"
check_eq "T3 durée plus grande que les heures (+2 min tolérées) -> 01:01:40" "01:01:40" "$(volt 603 10:00 11:00 --data flight_time_seconds=3700)"
check_eq "T4 durée absurde (99999 s) ignorée" "01:00:00" "$(volt 604 10:00 11:00 --data flight_time_seconds=99999)"
check_eq "T5 valeur non numérique ignorée" "01:00:00" "$(volt 605 10:00 11:00 --data flight_time_seconds=abc)"
check_eq "T6 zéro ou négatif ignoré" "01:00:00" "$(volt 606 10:00 11:00 --data flight_time_seconds=-50)"
check_eq "T7 vol de nuit 23:30 -> 00:30 avec 3500 s" "00:58:20" "$(volt 607 23:30 00:30 --data flight_time_seconds=3500)"
check_eq "T8 vol de nuit sans le champ" "01:00:00" "$(volt 608 23:30 00:30)"
check_eq "T9 décimales arrondies (2999.6 s)" "00:50:00" "$(volt 609 10:00 11:00 --data flight_time_seconds=2999.6)"

echo "== 13. Import : formats d'heure, rejet en HTTP 422, transaction (M-01, M-02, S-01) =="
sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100 WHERE immat='F-TEST1'"
# volh <fuel_dep> <heure_dep> <heure_arr> [payload] [arrival_fuel] ; affiche "HTTPcode corps"
volh(){ curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" \
    --data "callsign=TEST01" --data "immatriculation=F-TEST1" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" \
    --data "departure_fuel=$1" --data "arrival_fuel=${5:-300}" --data-urlencode "departure_time=$2" --data-urlencode "arrival_time=$3" \
    --data "payload=${4:-0}" --data "note_du_vol=8" --data "mission=Vol%20Libre" --data "session_token=token-test-123"; }
lastv(){ sq "SELECT CONCAT(heure_depart,' ',heure_arrivee,' ',temps_vol) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID AND fuel_depart=$1 ORDER BY id DESC LIMIT 1"; }
r=$(volh 701 "2:30 PM" "3:45 PM");    check_in "H1 heure en-US (2:30 PM) acceptée" "HTTP200" "$r"; check_eq "H1b enregistrée en 24 h" "14:30:00 15:45:00 01:15:00" "$(lastv 701)"
r=$(volh 702 "14 h 30" "15 h 30");    check_in "H2 heure fr-CA (14 h 30) acceptée" "HTTP200" "$r"; check_eq "H2b enregistrée" "14:30:00 15:30:00 01:00:00" "$(lastv 702)"
r=$(volh 703 "14.30" "16.00");        check_in "H3 heure fi-FI (14.30) acceptée" "HTTP200" "$r"; check_eq "H3b enregistrée" "14:30:00 16:00:00 01:30:00" "$(lastv 703)"
r=$(volh 704 "11:50 PM" "12:20 AM");  check_eq "H4 vol de nuit en AM/PM" "23:50:00 00:20:00 00:30:00" "$(lastv 704)"
r=$(volh 705 "14:30" "15:30");        check_eq "H5 format habituel inchangé" "14:30:00 15:30:00 01:00:00" "$(lastv 705)"
FRET0=$(sq "SELECT fret FROM AEROPORTS WHERE ident='$DEP1'")
N0=$(nbvols)
r=$(volh 706 "n'importe quoi" "15:30" 50); check_in "H6 heure illisible -> HTTP 422" "HTTP422" "$r"; check_in "H6b motif explicite" "illisible" "$r"
check_eq "H6c fret de départ inchangé (avant : déplacé puis erreur 500)" "$FRET0" "$(sq "SELECT fret FROM AEROPORTS WHERE ident='$DEP1'")"
check_eq "H6d aucun vol créé" "$N0" "$(nbvols)"
r=$(volh 705 "14:30" "15:30");        check_in "R1 doublon -> HTTP 422 (SimAddon 6.1.1 affiche le refus)" "HTTP422" "$r"; check_in "R1b motif doublon" "doublon" "$r"
# M-01 : une erreur SQL après l'ajout au carnet annule tout (déclencheur qui refuse la mise à jour de la flotte)
sq "DROP TRIGGER IF EXISTS t_test_echec"
printf '%s
' "DELIMITER //" "CREATE TRIGGER t_test_echec BEFORE UPDATE ON FLOTTE FOR EACH ROW BEGIN IF NEW.fuel_restant = 4242 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'echec de test'; END IF; END//" | docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database
check_eq "X0 déclencheur de test en place" "1" "$(sq "SELECT COUNT(*) FROM information_schema.TRIGGERS WHERE TRIGGER_NAME='t_test_echec'")"
FRET0=$(sq "SELECT fret FROM AEROPORTS WHERE ident='$DEP1'"); FRETA=$(sq "SELECT fret FROM AEROPORTS WHERE ident='$ARR1'")
N0=$(nbvols); REC0=$(sq "SELECT COUNT(*) FROM finances_recettes")
r=$(volh 9999 "10:00" "11:00" 50 4242); sq "DROP TRIGGER IF EXISTS t_test_echec"
check_in "X1 erreur en cours d'import -> HTTP 500" "HTTP500" "$r"
not_in "X1b pas de détail SQL renvoyé" "echec de test" "$r"
check_eq "X2 aucun vol au carnet" "$N0" "$(nbvols)"
check_eq "X3 fret du départ restauré" "$FRET0" "$(sq "SELECT fret FROM AEROPORTS WHERE ident='$DEP1'")"
check_eq "X4 fret de l'arrivée restauré" "$FRETA" "$(sq "SELECT fret FROM AEROPORTS WHERE ident='$ARR1'")"
check_eq "X5 aucune recette" "$REC0" "$(sq "SELECT COUNT(*) FROM finances_recettes")"
r=$(volh 9999 "10:00" "11:00" 50 4242); check_in "X6 renvoi du même vol ensuite accepté (pas de doublon fantôme)" "HTTP200" "$r"

echo "== 14. Crons financiers : pas de double exécution (M-04) =="
cli(){ MSYS_NO_PATHCONV=1 docker exec simweb-web-test php "/var/www/html/scripts/$1" "${@:2}" 2>&1; }
# Faux SMTP (fake_smtp.py) dans l'espace réseau du conteneur web, sur localhost:25 (smtp du config.ini local) :
# sans lui, chaque mail récapitulatif fait 10 essais et ~2 min d'attente (10 min perdues sur cette section). Tests seuls.
docker rm -f simweb-smtp-cron >/dev/null 2>&1; rm -rf _mail_cron; mkdir -p _mail_cron; chmod 777 _mail_cron 2>/dev/null
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-cron --network container:simweb-web-test \
    -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" -v "$PWD/_mail_cron:/out" python:3.12-alpine python -u /s/fake_smtp.py 25 /out >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-cron python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done
nbass(){ sq "SELECT COUNT(*) FROM finances_depenses WHERE type='assurance' AND date >= DATE_FORMAT(CURDATE(),'%Y-%m-01')"; }
sq "DELETE FROM finances_depenses WHERE type='assurance' AND date >= DATE_FORMAT(CURDATE(),'%Y-%m-01')"
T14=$(date +%s)
cli assurance_mensuelle.php >/dev/null
check_eq "C1 1er lancement de l'assurance : 1 prélèvement" "1" "$(nbass)"
# garde-fou de durée : si le faux SMTP ne répond pas, le cron attend ~2 min et la batterie redevient lente
check_eq "C1m mail récapitulatif parti sans attente (faux SMTP joignable)" "oui" "$([ $(( $(date +%s) - T14 )) -lt 30 ] && echo oui || echo non)"
out=$(cli assurance_mensuelle.php)
check_eq "C2 2e lancement le même mois : rien de plus" "1" "$(nbass)"
check_in "C2b message clair" "déjà prélevée" "$out"
cli assurance_mensuelle.php --force >/dev/null
check_eq "C3 --force : prélèvement volontaire" "2" "$(nbass)"
# exécution simultanée : une autre connexion tient le verrou pendant 8 s
docker exec simweb-db-test mariadb -uroot -prootpw -e "SELECT GET_LOCK('skywings_cron_assurance_mensuelle',0), SLEEP(8)" >/dev/null 2>&1 &
LOCKPID=$!
for i in $(seq 1 20); do [ "$(sq "SELECT IS_USED_LOCK('skywings_cron_assurance_mensuelle') IS NOT NULL")" = "1" ] && break; sleep 0.3; done
out=$(cli assurance_mensuelle.php --force)
check_in "C4 lancement pendant une autre exécution : arrêt" "Déjà en cours" "$out"
check_eq "C4b aucun prélèvement en plus" "2" "$(nbass)"
wait $LOCKPID 2>/dev/null
sq "DELETE FROM finances_depenses WHERE type='assurance' AND date >= DATE_FORMAT(CURDATE(),'%Y-%m-01')"
# salaires : un vol de 2 h le mois dernier pour TEST01
sq "UPDATE PILOTES SET actif=1 WHERE id=$PID"
PERIODE=$(sq "SELECT DATE_FORMAT(CURDATE(),'%Y-%m-01')")          # date de versement (convention historique)
MOISVOL=$(sq "SELECT DATE_FORMAT(CURDATE() - INTERVAL 1 MONTH,'%Y-%m-01')")  # mois payé
sq "DELETE FROM SALAIRES WHERE id_pilote=$PID AND date_de_paiement IN ('$PERIODE','$MOISVOL')"
# incident 01/12/2026 : le salaire du mois précédent, versé le 1er du mois payé, ne doit pas bloquer
sq "INSERT INTO SALAIRES (id_pilote,date_de_paiement,montant) VALUES ($PID,'$MOISVOL',1.00)"
sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule) VALUES ('$MOISVOL' + INTERVAL 3 DAY,$PID,(SELECT id FROM FLOTTE WHERE immat='F-TEST1'),'$DEP1','$ARR1',500,400,'10:00','12:00','02:00:00',0)"
REV0=$(sq "SELECT revenus FROM PILOTES WHERE id=$PID")
MSYS_NO_PATHCONV=1 docker exec simweb-web-test php /var/www/html/scripts/paiement_salaires_pilotes.php >/dev/null 2>&1
check_eq "C5 1er paiement des salaires : 1 salaire pour la période" "1" "$(sq "SELECT COUNT(*) FROM SALAIRES WHERE id_pilote=$PID AND date_de_paiement='$PERIODE'")"
REV1=$(sq "SELECT revenus FROM PILOTES WHERE id=$PID")
# lot 4 des mails (08/12/2026) : le mail de salaire part en HTML (présentation A), fiche de paie PDF jointe
lm14(){ python -I lire_mail.py _mail_cron/rcpt_test.eml "$1" 2>&1 | tr -d '\r'; }
check_eq "CS1 mail de salaire : HTML + texte + pièce jointe" "multipart/mixed" "$(lm14 type)"
check_in "CS1b fiche de paie PDF jointe" "application/pdf %PDF" "$(lm14 pj)"
check_in "CS1c mail dans le gabarit (SALAIRE VERSÉ)" "SALAIRE VERSÉ" "$(lm14 html)"
out=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php /var/www/html/scripts/paiement_salaires_pilotes.php 2>&1)
check_eq "C6 2e lancement : toujours 1 salaire" "1" "$(sq "SELECT COUNT(*) FROM SALAIRES WHERE id_pilote=$PID AND date_de_paiement='$PERIODE'")"
check_eq "C6b revenus du pilote non augmentés une 2e fois" "$REV1" "$(sq "SELECT revenus FROM PILOTES WHERE id=$PID")"
check_in "C6c message clair" "déjà versé" "$out"
if [ "$REV1" != "$REV0" ]; then ok "C7 le 1er paiement a bien augmenté les revenus ($REV0 -> $REV1)"; else ko "C7 revenus inchangés au 1er paiement ($REV0)"; fi
check_eq "C8 salaire du mois précédent intact (pas pris pour celui-ci)" "1" "$(sq "SELECT COUNT(*) FROM SALAIRES WHERE id_pilote=$PID AND date_de_paiement='$MOISVOL'")"
sq "DELETE FROM SALAIRES WHERE id_pilote=$PID AND date_de_paiement IN ('$PERIODE','$MOISVOL')"
docker rm -f simweb-smtp-cron >/dev/null 2>&1
rm -rf _mail_cron

echo "== 15. G-11 droits super-admin, G-09 formulaires venant d'un autre site =="
sq "DELETE FROM PILOTES WHERE callsign IN ('SKY0707','TSTADM','TSTPIL')"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('SKY0707',1,'$HASH','Super','Admin','sup@example.invalid',1,1),('TSTADM',1,'$HASH','Simple','Admin','adm@example.invalid',1,1),('TSTPIL',1,'$HASH','Pilote','Normal','pil@example.invalid',0,1)"
SUPID=$(sq "SELECT id FROM PILOTES WHERE callsign='SKY0707'")
ADMID=$(sq "SELECT id FROM PILOTES WHERE callsign='TSTADM'")
PILID=$(sq "SELECT id FROM PILOTES WHERE callsign='TSTPIL'")
CS=$(mktemp); CD=$(mktemp)
curl -s -c "$CS" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=SKY0707" --data-urlencode "password=testpw"
curl -s -c "$CD" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTADM" --data-urlencode "password=testpw"
code=$(curl -s -b "$CD" -o /dev/null -w '%{http_code} %{redirect_url}' "$BASE/admin/admin_config.php")
check_eq "G1 admin simple : admin_config refusé (redirection)" "302 $BASE/index.php" "$code"
r=$(curl -s -b "$CS" "$BASE/admin/admin_config.php")
check_in "G2 super-admin : admin_config affiché" "<form" "$r"
code=$(curl -s -b "$CD" -o /dev/null -w '%{http_code}' -X POST "$BASE/admin/admin_config.php" --data-urlencode "download_backup=1")
check_eq "G3 admin simple : sauvegarde de config.ini refusée" "302" "$code"
upd(){ curl -s -b "$1" -o /dev/null -X POST "$BASE/admin/admin_gestion_pilotes.php" --data-urlencode "pilote_id=$2" --data-urlencode "update=1" --data-urlencode "prenom=$3" --data-urlencode "nom=Modifie" --data-urlencode "email=$4" --data-urlencode "grade_id=1" ${5:+--data-urlencode "actif=1"} ${6:+--data-urlencode "admin=1"}; }
upd "$CD" "$SUPID" "Pirate" "pirate@example.invalid" ""
check_eq "G4 admin simple : e-mail du super-admin inchangé" "sup@example.invalid" "$(sq "SELECT email FROM PILOTES WHERE id=$SUPID")"
check_eq "G4b admin simple : droits admin du super-admin conservés" "1" "$(sq "SELECT admin FROM PILOTES WHERE id=$SUPID")"
check_eq "G4c admin simple : super-admin toujours actif" "1" "$(sq "SELECT actif FROM PILOTES WHERE id=$SUPID")"
check_eq "G4d admin simple : prénom du super-admin modifiable" "Pirate" "$(sq "SELECT prenom FROM PILOTES WHERE id=$SUPID")"
r=$(curl -s -b "$CD" -X POST "$BASE/admin/admin_gestion_pilotes.php" --data-urlencode "pilote_id=$SUPID")
check_in "G5 champ e-mail grisé pour un super-admin" 'value="sup@example.invalid" disabled' "$r"
upd "$CD" "$PILID" "Pilote" "pil2@example.invalid" "1"
check_eq "G6 admin simple : e-mail d'un pilote normal modifiable" "pil2@example.invalid" "$(sq "SELECT email FROM PILOTES WHERE id=$PILID")"
upd "$CS" "$ADMID" "Simple" "adm2@example.invalid" "1" "1"
check_eq "G7 super-admin : e-mail d'un admin modifiable" "adm2@example.invalid" "$(sq "SELECT email FROM PILOTES WHERE id=$ADMID")"
upd "$CS" "$SUPID" "Super" "sup2@example.invalid" "1" "1"
check_eq "G8 super-admin : son propre e-mail modifiable" "sup2@example.invalid" "$(sq "SELECT email FROM PILOTES WHERE id=$SUPID")"

# G-09 : fonction de comparaison
gk(){ MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/garde_origine.php"; $a=json_decode($argv[1],true); echo garde_origine_ok($a[0],$a[1],$a[2]) ? "oui" : "non";' "$1"; }
check_eq "O1 même site (Origin)" "oui" "$(gk '["https://skywings.example","","skywings.example"]')"
check_eq "O2 autre site (Origin)" "non" "$(gk '["https://evil.example","","skywings.example"]')"
check_eq "O3 Origin null" "non" "$(gk '["null","","skywings.example"]')"
check_eq "O4 Referer d'un autre site, sans Origin" "non" "$(gk '[null,"https://evil.example/x.html","skywings.example"]')"
check_eq "O5 Referer du site, sans Origin" "oui" "$(gk '[null,"https://skywings.example/admin/a.php?x=1","skywings.example"]')"
check_eq "O6 ni Origin ni Referer : accepté" "oui" "$(gk '[null,"","skywings.example"]')"
check_eq "O7 port explicite identique" "oui" "$(gk '["http://localhost:8080","","localhost:8080"]')"
check_eq "O8 port différent" "non" "$(gk '["http://localhost:9090","","localhost:8080"]')"
check_eq "O9 port par défaut :443 contre Host sans port" "oui" "$(gk '["https://skywings.example:443","","skywings.example"]')"
check_eq "O10 casse différente" "oui" "$(gk '["https://SkyWings.Example","","skywings.example"]')"
check_eq "O11 sous-domaine piège" "non" "$(gk '["https://skywings.example.evil.example","","skywings.example"]')"

# G-09 : en situation (session réelle)
code=$(curl -s -b "$CS" -o /dev/null -w '%{http_code}' -H "Origin: https://evil.example" -X POST "$BASE/admin/admin_gestion_pilotes.php" --data-urlencode "pilote_id=$PILID")
check_eq "O12 POST admin depuis un autre site : 403" "403" "$code"
code=$(curl -s -b "$CS" -o /dev/null -w '%{http_code}' -H "Origin: $BASE" -X POST "$BASE/admin/admin_gestion_pilotes.php" --data-urlencode "pilote_id=$PILID")
check_eq "O13 POST admin depuis le site : 200" "200" "$code"
code=$(curl -s -b "$CD" -o /dev/null -w '%{http_code}' -H "Referer: https://evil.example/" -X POST "$BASE/pages/mon_compte.php" --data-urlencode "cancel_reservation_id=999999")
check_eq "O14 POST pilote (mon_compte) depuis un autre site : 403" "403" "$code"
code=$(curl -s -b "$CD" -o /dev/null -w '%{http_code}' -H "Referer: $BASE/pages/mon_compte.php" -X POST "$BASE/pages/mon_compte.php" --data-urlencode "cancel_reservation_id=999999")
check_eq "O15 POST pilote depuis le site : 200" "200" "$code"
code=$(curl -s -b "$CD" -o /dev/null -w '%{http_code}' -H "Origin: https://evil.example" "$BASE/pages/mon_compte.php")
check_eq "O16 GET depuis un autre site non bloqué (simple lien)" "200" "$code"
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Origin: https://evil.example" -X POST "$BASE/login.php" --data-urlencode "callsign=TSTADM" --data-urlencode "password=testpw")
check_eq "O17 login.php depuis un autre site : 403 (garde sur les pages publiques, 09/12/2026)" "403" "$code"

# G-09 : actions de admin_flotte en POST seulement
FID=$(sq "SELECT id FROM FLOTTE WHERE immat='F-TEST4'")
sq "UPDATE FLOTTE SET en_vol=1, reservee=1, controle_a_faire=1, status=1 WHERE id=$FID"
curl -s -b "$CS" -o /dev/null "$BASE/admin/admin_flotte.php?action=liberer&id=$FID"
check_eq "O18 liberer par lien GET : sans effet" "1 1" "$(sq "SELECT CONCAT(en_vol,' ',reservee) FROM FLOTTE WHERE id=$FID")"
curl -s -b "$CS" -o /dev/null "$BASE/admin/admin_flotte.php?action=controle_ok&id=$FID"
check_eq "O19 controle_ok par lien GET : sans effet" "1" "$(sq "SELECT controle_a_faire FROM FLOTTE WHERE id=$FID")"
curl -s -b "$CS" -o /dev/null -H "Origin: https://evil.example" -X POST "$BASE/admin/admin_flotte.php" --data-urlencode "action=liberer" --data-urlencode "id=$FID"
check_eq "O20 liberer en POST depuis un autre site : sans effet" "1 1" "$(sq "SELECT CONCAT(en_vol,' ',reservee) FROM FLOTTE WHERE id=$FID")"
curl -s -b "$CS" -o /dev/null -H "Origin: $BASE" -X POST "$BASE/admin/admin_flotte.php" --data-urlencode "action=liberer" --data-urlencode "id=$FID"
check_eq "O21 liberer en POST depuis le site : avion libéré" "0 0" "$(sq "SELECT CONCAT(en_vol,' ',reservee) FROM FLOTTE WHERE id=$FID")"
curl -s -b "$CS" -o /dev/null -H "Origin: $BASE" -X POST "$BASE/admin/admin_flotte.php" --data-urlencode "action=controle_ok" --data-urlencode "id=$FID"
check_eq "O22 controle_ok en POST depuis le site : contrôle validé" "0 0" "$(sq "SELECT CONCAT(controle_a_faire,' ',status) FROM FLOTTE WHERE id=$FID")"
r=$(curl -s -b "$CS" "$BASE/admin/admin_flotte.php")
check_in "O23 page flotte : formulaire caché d'action" 'id="actionAvionForm"' "$r"
not_in "O23b plus de lien GET liberer" '?action=liberer' "$r"
sq "UPDATE FLOTTE SET en_vol=0, reservee=0, controle_a_faire=0, status=0 WHERE id=$FID"

# Menu super-admin : bouton « Remplir le fret » (JF, 11/12/2026)
sq "DROP TABLE IF EXISTS _fret_bak; CREATE TABLE _fret_bak AS SELECT ident, fret FROM AEROPORTS"
sq "UPDATE AEROPORTS SET fret=0 WHERE ident='$DEP1'; UPDATE AEROPORTS SET fret=500000 WHERE ident='$ARR1'"
fr15(){ sq "SELECT CONCAT((SELECT fret FROM AEROPORTS WHERE ident='$DEP1'),' ',(SELECT fret FROM AEROPORTS WHERE ident='$ARR1'))"; }
SAM="$BASE/admin/admin_SuperAdminMenu.php"
r=$(curl -s -b "$CS" "$SAM"); check_in "FB1 menu super-admin : bouton présent" 'name="remplir_fret"' "$r"
check_in "FB1b texte du bouton" "Remplir le fret des aéroports" "$r"
check_eq "FB2 afficher le menu ne change rien" "0 500000" "$(fr15)"
curl -s -b "$CD" -o /dev/null -H "Origin: $BASE" -X POST "$SAM" --data-urlencode "remplir_fret=1"
check_eq "FB3 admin simple : sans effet" "0 500000" "$(fr15)"
curl -s -b "$CS" -o /dev/null -H "Origin: https://evil.example" -X POST "$SAM" --data-urlencode "remplir_fret=1"
check_eq "FB4 depuis un autre site : sans effet" "0 500000" "$(fr15)"
r=$(curl -s -b "$CS" -H "Origin: $BASE" -X POST "$SAM" --data-urlencode "remplir_fret=1")
check_eq "FB5 super-admin : aéroport vide à 200 000 kg, l'autre inchangé" "200000 500000" "$(fr15)"
check_eq "FB5b aucun aéroport sous le minimum" "0" "$(sq "SELECT COUNT(*) FROM AEROPORTS WHERE fret IS NULL OR fret<200000")"
check_in "FB5c confirmation affichée" "Aéroports remontés à 200 000 kg :" "$r"
r=$(curl -s -b "$CS" -H "Origin: $BASE" -X POST "$SAM?lang=en" --data-urlencode "remplir_fret=1")
check_in "FB6 deuxième clic, en anglais : aucun aéroport à remonter" "Airports topped up to 200,000 kg: 0" "$r"
curl -s -b "$CS" -c "$CS" -o /dev/null "$SAM?lang=fr"
sq "UPDATE AEROPORTS a JOIN _fret_bak b ON b.ident=a.ident SET a.fret=b.fret; DROP TABLE _fret_bak"
sq "DELETE FROM PILOTES WHERE callsign IN ('SKY0707','TSTADM','TSTPIL')"
rm -f "$CS" "$CD"

echo "== 16. M-13 expiration des réservations in_flight, doc du script =="
sq "DELETE FROM RESERVATIONS WHERE ligne_id BETWEEN 99100 AND 99199"
sq "DELETE FROM VARIABLES_CONFIG WHERE nom='reservation_inflight_timeout_hours'"
sq "UPDATE FLOTTE SET reservee=1 WHERE immat IN ('F-TEST1','F-TEST2','F-TEST3','F-TEST4')"
# R1 reserved ancienne, R2 reserved récente, R3 in_flight 60 h, R4 in_flight réservée il y a 70 h mais partie il y a 10 h,
# R5 in_flight sans date_debut (70 h), R6 in_flight 60 h sur un avion qui a aussi une réservation récente
sq "INSERT INTO RESERVATIONS (ligne_id,pilote_id,immat,statut,date_reservation,date_debut) VALUES
 (99101,$PID,'F-TEST1','reserved', NOW() - INTERVAL 40 HOUR, NULL),
 (99102,$PID,'F-TEST2','reserved', NOW() - INTERVAL 2 HOUR, NULL),
 (99103,$PID,'F-TEST3','in_flight',NOW() - INTERVAL 61 HOUR, NOW() - INTERVAL 60 HOUR),
 (99104,$PID2,NULL,'in_flight',NOW() - INTERVAL 70 HOUR, NOW() - INTERVAL 10 HOUR),
 (99105,$PID2,NULL,'in_flight',NOW() - INTERVAL 70 HOUR, NULL),
 (99106,$PID2,'F-TEST4','in_flight',NOW() - INTERVAL 61 HOUR, NOW() - INTERVAL 60 HOUR),
 (99107,$PID,'F-TEST4','reserved', NOW() - INTERVAL 1 HOUR, NULL)"
st(){ sq "SELECT statut FROM RESERVATIONS WHERE ligne_id=$1"; }
rv(){ sq "SELECT reservee FROM FLOTTE WHERE immat='$1'"; }
out=$(cli expire_reservations.php)
check_in "R0 script exécuté (seuil in_flight affiché)" "in_flight:" "$out"
check_eq "R1 reserved de 40 h : expirée" "expired" "$(st 99101)"
check_eq "R1b son avion libéré" "0" "$(rv F-TEST1)"
check_eq "R2 reserved de 2 h : intacte" "reserved" "$(st 99102)"
check_eq "R2b son avion toujours réservé" "1" "$(rv F-TEST2)"
check_eq "R3 in_flight partie il y a 60 h : expirée" "expired" "$(st 99103)"
check_eq "R3b son avion libéré" "0" "$(rv F-TEST3)"
check_eq "R3c date de fin notée" "1" "$(sq "SELECT date_fin IS NOT NULL AND date_fin >= NOW() - INTERVAL 5 MINUTE FROM RESERVATIONS WHERE ligne_id=99103")"
check_eq "R4 in_flight partie il y a 10 h (réservée il y a 70 h) : intacte" "in_flight" "$(st 99104)"
check_eq "R5 in_flight sans date de départ, réservée il y a 70 h : expirée" "expired" "$(st 99105)"
check_eq "R6 in_flight de 60 h : expirée" "expired" "$(st 99106)"
check_eq "R6b avion gardé : autre réservation active dessus" "1" "$(rv F-TEST4)"
check_eq "R6c l'autre réservation intacte" "reserved" "$(st 99107)"
n=$(sq "SELECT COUNT(*) FROM RESERVATIONS WHERE statut='expired' AND ligne_id BETWEEN 99100 AND 99199 AND COALESCE(date_fin, date_reservation) >= DATE_SUB(CURDATE(), INTERVAL 2 DAY) AND COALESCE(date_fin, date_reservation) < DATE_ADD(CURDATE(), INTERVAL 1 DAY)")
check_eq "R7 rapport quotidien : les 4 expirées dans la fenêtre (R5 réservée il y a 70 h comprise)" "4" "$n"
out=$(cli expire_reservations.php)
check_in "R8 second passage : rien de plus" "Expired 0 reservations" "$out"
# Durée réglable
sq "UPDATE RESERVATIONS SET statut='in_flight', date_fin=NULL WHERE ligne_id=99103"
sq "INSERT INTO VARIABLES_CONFIG (nom,valeur) VALUES ('reservation_inflight_timeout_hours','72')"
cli expire_reservations.php >/dev/null
check_eq "R9 durée réglée à 72 h : in_flight de 60 h gardée" "in_flight" "$(st 99103)"
sq "UPDATE VARIABLES_CONFIG SET valeur='0' WHERE nom='reservation_inflight_timeout_hours'"
cli expire_reservations.php >/dev/null
check_eq "R10 valeur 0 invalide : retour à 48 h" "expired" "$(st 99103)"
sq "DELETE FROM VARIABLES_CONFIG WHERE nom='reservation_inflight_timeout_hours'"
# Pages
sq "DELETE FROM PILOTES WHERE callsign='TSTAD2'"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('TSTAD2',1,'$HASH','Admin','Deux','ad2@example.invalid',1,1)"
CA=$(mktemp)
curl -s -c "$CA" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTAD2" --data-urlencode "password=testpw"
r=$(curl -s -b "$CA" "$BASE/admin/admin_variables.php")
check_in "R11 admin Variables : champ de la durée in_flight" 'name="reservation_inflight_timeout_hours" step="1" value="48"' "$r"
check_in "R11c admin Variables : prix du carburant au kg (M-12)" "Prix du carburant (€ par kg)" "$r"
check_eq "R11b variable créée avec 48 par défaut" "48" "$(sq "SELECT valeur FROM VARIABLES_CONFIG WHERE nom='reservation_inflight_timeout_hours'")"
r=$(curl -s -b "$CA" "$BASE/pages/documentation.php")
check_in "R12 documentation : lien vers l'expiration des réservations" 'doc_scripts/doc_expire_reservations.php' "$r"
check_in "R12b documentation : lien vers le nettoyage des orphelines" 'doc_scripts/doc_cleanup_orphan_reservations.php' "$r"
not_in "R12c documentation : plus de style inline sur les liens" 'text-decoration:underline;"' "$r"
for lg in fr en es; do
  r=$(curl -s -b "$CA" "$BASE/pages/doc_scripts/doc_expire_reservations.php?lang=$lg")
  check_in "R13 page doc expiration ($lg) : texte traduit" "reservation_inflight_timeout_hours</code>" "$r"
  not_in "R13b page doc expiration ($lg) : aucune clé brute" "doc_expire_reservations_" "$r"
done
curl -s -b "$CA" -o /dev/null "$BASE/pages/doc_scripts/doc_expire_reservations.php?lang=fr"
sq "DELETE FROM RESERVATIONS WHERE ligne_id BETWEEN 99100 AND 99199"
sq "UPDATE FLOTTE SET reservee=0 WHERE immat IN ('F-TEST1','F-TEST2','F-TEST3','F-TEST4')"
sq "DELETE FROM PILOTES WHERE callsign='TSTAD2'"
rm -f "$CA"

echo "== 17. Documentation du site à jour (import, crons) =="
sq "DELETE FROM PILOTES WHERE callsign='TSTAD3'"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('TSTAD3',1,'$HASH','Doc','Lecteur','ad3@example.invalid',0,1)"
CL=$(mktemp)
curl -s -c "$CL" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTAD3" --data-urlencode "password=testpw"
for lg in fr en es; do
  r=$(curl -s -b "$CL" -c "$CL" "$BASE/pages/doc_scripts/doc_importer_vol.php?lang=$lg")
  check_in "D1 doc import ($lg) : jeton documenté" "<code>session_token</code>" "$r"
  check_in "D2 doc import ($lg) : pauses documentées" "<code>flight_time_seconds</code>" "$r"
  check_in "D3 doc import ($lg) : codes HTTP 422 / 401" "422" "$r"
  not_in "D4 doc import ($lg) : aucune clé brute" "doc_importer_" "$r"
  r=$(curl -s -b "$CL" -c "$CL" "$BASE/pages/doc_scripts/doc_assurance_mensuelle.php?lang=$lg")
  check_in "D5 doc assurance ($lg) : double exécution documentée" "<code>--force</code>" "$r"
  not_in "D5b doc assurance ($lg) : aucune clé brute" "doc_assurance_" "$r"
  r=$(curl -s -b "$CL" -c "$CL" "$BASE/pages/doc_scripts/doc_paiement_salaires_pilotes.php?lang=$lg")
  not_in "D6 doc salaires ($lg) : aucune clé brute" "doc_paiement_" "$r"
done
check_in "D6b doc salaires (es) : double exécution documentée" "doble ejecución" "$r"
r=$(curl -s -b "$CL" -c "$CL" "$BASE/pages/doc_scripts/doc_update_fret.php?lang=fr")
check_in "D7 lien retour en classe CSS" 'class="text-center doc-back"' "$r"
not_in "D7b plus de style inline sur le lien retour" 'style="margin-top: 38px;"' "$r"
lgchk(){ r=$(curl -s -b "$CL" -c "$CL" "$BASE/pages/doc_scripts/$1?lang=$2"); check_in "D8 $1 ($2) : texte dans la bonne langue" "$3" "$r"; }
lgchk doc_importer_vol.php fr "Vérifie le jeton de session SimAddon"
lgchk doc_importer_vol.php en "Checks the SimAddon session token"
lgchk doc_importer_vol.php es "Comprueba el token de sesión de SimAddon"
lgchk doc_expire_reservations.php fr "Script : Expiration des réservations"
lgchk doc_expire_reservations.php en "Script: Reservation expiry"
lgchk doc_expire_reservations.php es "Script: Caducidad de las reservas"
lgchk doc_paiement_salaires_pilotes.php en "a pilot already paid for the period is skipped"
lgchk doc_update_fret.php fr "200 000 kg"
lgchk doc_update_fret.php en "200,000 kg"
lgchk doc_update_fret.php es "200 000 kg"
sq "DELETE FROM PILOTES WHERE callsign='TSTAD3'"
rm -f "$CL"

echo "== 18. Comptes (G-13 à G-15), doc du calcul, langues, CSS =="
sq "DELETE FROM PILOTES WHERE callsign IN ('TSTPW1','TSTPW2') OR email IN ('pw1@example.invalid','pw2@example.invalid','reg@example.invalid')"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('TSTPW1',1,'$HASH','Mot','Passe','pw1@example.invalid',0,1),('TSTPW2',1,'$HASH','Reset','Mail','pw2@example.invalid',0,1)"
PW1=$(sq "SELECT id FROM PILOTES WHERE callsign='TSTPW1'")
PW2=$(sq "SELECT id FROM PILOTES WHERE callsign='TSTPW2'")
# G-14 : redirection après connexion
# MSYS_NO_PATHCONV : sinon Git Bash change « redirect=/pages/... » en chemin Windows et « //x » en « /x »
redir(){ MSYS_NO_PATHCONV=1 curl -s -o /dev/null -w '%{redirect_url}' -X POST "$BASE/login.php" --data-urlencode "callsign=TSTPW1" --data-urlencode "password=testpw" --data-urlencode "redirect=$1"; }
check_eq "K1 redirection interne acceptée" "$BASE/pages/mon_compte.php" "$(redir '/pages/mon_compte.php')"
check_eq "K2 « /\\autre-site » refusé" "$BASE/index.php" "$(redir '/\evil.example')"
check_eq "K3 « //autre-site » refusé" "$BASE/index.php" "$(redir '//evil.example')"
check_eq "K4 tabulation « /<tab>/autre-site » refusée" "$BASE/index.php" "$(redir "$(printf '/\t/evil.example')")"
check_eq "K5 retour vers SimAddon (127.0.0.1) accepté" "http://127.0.0.1:5123/simaddon-callback/?ok=1" "$(redir 'http://127.0.0.1:5123/simaddon-callback/?ok=1')"
check_eq "K6 « \\\\autre-site/simaddon-callback » refusé" "$BASE/index.php" "$(redir '\\evil.example/simaddon-callback/')"
check_eq "K7 autre hôte avec simaddon-callback refusé" "$BASE/index.php" "$(redir 'http://evil.example/simaddon-callback/')"
check_eq "K8 javascript: avec simaddon-callback refusé" "$BASE/index.php" "$(redir 'javascript:alert(1)//simaddon-callback')"
# G-14 : identifiant de session renouvelé à la connexion sans jeton
CP=$(mktemp)
curl -s -c "$CP" -b "$CP" -o /dev/null "$BASE/login.php"
S1=$(awk '$6=="PHPSESSID"{print $7}' "$CP")
curl -s -c "$CP" -b "$CP" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTPW1" --data-urlencode "password=testpw"
S2=$(awk '$6=="PHPSESSID"{print $7}' "$CP")
if [ -n "$S1" ] && [ -n "$S2" ] && [ "$S1" != "$S2" ]; then ok "K9 identifiant de session renouvelé à la connexion"; else ko "K9 identifiant de session renouvelé | avant=[$S1] après=[$S2]"; fi
# G-15 et G-13 : Mon compte
sq "DELETE FROM simaddon_tokens WHERE user_id IN ($PW1,$PW2)"
sq "INSERT INTO simaddon_tokens (user_id, token, expires_at) VALUES ($PW1,'tok-pw1-a',NOW() + INTERVAL 1 DAY),($PW1,'tok-pw1-b',NULL),($PW2,'tok-pw2',NULL)"
chgtok(){ curl -s -b "$CP" -c "$CP" "$BASE/pages/mon_compte.php" | grep -o 'name="csrf_token" value="[0-9a-f]*"' | head -1 | sed 's/.*value="//; s/"$//'; }
chg(){ curl -s -b "$CP" -c "$CP" -X POST "$BASE/pages/mon_compte.php?lang=$1" --data-urlencode "csrf_token=$(chgtok)" --data-urlencode "old_password=$2" --data-urlencode "new_password=$3" --data-urlencode "new_password_confirm=$4"; }
r=$(chg fr testpw court court)
check_in "K10 mot de passe de 5 caractères refusé (fr)" "au moins 8 caractères" "$r"
check_eq "K10b jetons conservés après un refus" "2" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE user_id=$PW1")"
r=$(chg en testpw court court)
check_in "K11 message en anglais" "at least 8 characters" "$r"
r=$(chg es testpw abcdefgh abcdefgX)
check_in "K12 confirmation différente (es)" "Las nuevas contraseñas no coinciden." "$r"
r=$(chg fr mauvais nouveaupw nouveaupw)
check_in "K13 mot de passe actuel faux" "Mot de passe actuel incorrect." "$r"
r=$(chg fr testpw nouveaupw nouveaupw)
check_in "K14 changement accepté, message vert" "<div class='message-success'>Mot de passe modifié avec succès." "$r"
check_eq "K15 G-13 : jetons SimAddon du pilote révoqués" "0" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE user_id=$PW1")"
check_eq "K15b jetons des autres pilotes intacts" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE user_id=$PW2")"
code=$(curl -s -o /dev/null -w '%{redirect_url}' -X POST "$BASE/login.php" --data-urlencode "callsign=TSTPW1" --data-urlencode "password=nouveaupw")
check_eq "K16 connexion avec le nouveau mot de passe" "$BASE/index.php" "$code"
not_in "K16b plus de style inline sur le message" "style='font-weight:bold" "$r"
check_in "K16c champ avec minlength" 'minlength="8"' "$r"
# G-15 et G-13 : réinitialisation par mail
sq "DELETE FROM password_resets WHERE email='pw2@example.invalid'"
sq "INSERT INTO password_resets (email, token, expires_at) VALUES ('pw2@example.invalid','reset-test-pw2',NOW() + INTERVAL 1 DAY)"  # la page compare à l'heure de Paris (VA_TIMEZONE), la base est en UTC
r=$(curl -s -X POST "$BASE/pages/reset_password.php?token=reset-test-pw2&lang=fr" --data-urlencode "newpass=court")
check_in "K17 réinitialisation : mot de passe court refusé" "au moins 8 caractères" "$r"
check_in "K17b formulaire réaffiché" 'name="newpass"' "$r"
check_eq "K17c lien toujours valable" "1" "$(sq "SELECT COUNT(*) FROM password_resets WHERE token='reset-test-pw2'")"
r=$(curl -s -X POST "$BASE/pages/reset_password.php?token=reset-test-pw2&lang=fr" --data-urlencode "newpass=nouveaupw2")
check_in "K18 réinitialisation acceptée" "Votre mot de passe a bien été réinitialisé" "$r"
check_eq "K18b G-13 : jetons révoqués après réinitialisation" "0" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE user_id=$PW2")"
check_eq "K18c lien de réinitialisation consommé" "0" "$(sq "SELECT COUNT(*) FROM password_resets WHERE token='reset-test-pw2'")"
# G-15 : inscription
r=$(curl -s -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=$REGTOK" --data-urlencode "prenom=Ins" --data-urlencode "nom=Cription" --data-urlencode "email=reg@example.invalid" --data-urlencode "motdepasse=court" --data-urlencode "motdepasse2=court" --data-urlencode "callsign=")
check_in "K19 inscription : mot de passe court refusé" "au moins 8 caractères" "$r"
check_eq "K19b aucun compte créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='reg@example.invalid'")"
# Doc du calcul : la page affichait des clés brutes
for lg in fr en es; do
  r=$(curl -s -b "$CP" -c "$CP" "$BASE/pages/doc_scripts/doc_calcul_cout.php?lang=$lg")
  not_in "DC1 doc calcul ($lg) : aucune clé brute" "doc_calcul_" "$r"
  check_in "DC2 doc calcul ($lg) : exemple cohérent (4320)" "4320 –" "$r"
  check_in "DC3 doc calcul ($lg) : carburant en kg" "600 kg" "$r"
done
check_in "DC4 doc calcul (fr) : crash, assurance" "l'assurance paie 90 %" "$(curl -s -b "$CP" "$BASE/pages/doc_scripts/doc_calcul_cout.php?lang=fr" | php -r 'echo html_entity_decode(stream_get_contents(STDIN), ENT_QUOTES);')"
# Fichiers de langue
for lg in fr en es; do
  check_eq "LG1 $lg.php : aucune clé en double" "0" "$(grep -oE "^\s*'[^']+'\s*=>" ../lang/$lg.php | tr -d ' ' | sort | uniq -d | wc -l)"
done
check_eq "LG2 es.php sans BOM" "3c3f70" "$(head -c 3 ../lang/es.php | od -An -tx1 | tr -d ' \n')"
k=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r '$f=include "/var/www/html/lang/fr.php"; $e=include "/var/www/html/lang/en.php"; $s=include "/var/www/html/lang/es.php"; echo count(array_diff_key($f,$e))+count(array_diff_key($f,$s))+count(array_diff_key($e,$f))+count(array_diff_key($s,$f));')
check_eq "LG3 mêmes clés dans les trois langues" "0" "$k"
check_eq "LG4 mission_kangourou traduite" "Operación Canguro" "$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r '$s=include "/var/www/html/lang/es.php"; echo $s["mission_kangourou"];')"
# CSS
o=$(tr -cd '{' < ../css/styles.css | wc -c); f=$(tr -cd '}' < ../css/styles.css | wc -c)
check_eq "CSS1 styles.css : accolades équilibrées" "$o" "$f"
check_in "CSS2 classe .alert.error définie" ".alert.error {" "$(cat ../css/styles.css)"
check_eq "CSS3 styles.css en CRLF uniquement" "$(wc -l < ../css/styles.css | tr -d ' ')" "$(grep -c $'\r$' ../css/styles.css)"
echo "== 19. Déconnexion du site : le jeton SimAddon est conservé (régression du 01/12/2026) =="
# Scénario réel (incident du 01/12/2026) : connexion depuis SimAddon (login.php avec token), déconnexion sur le site, puis envoi du vol
sq "DELETE FROM simaddon_tokens WHERE user_id IN ($PW1,$PW2)"
# Mails de vol de TSTPW1 coupés : sans SMTP ici, le mail du vol L4 est réessayé en arrière-plan (~30 s) et tombait
# dans le faux SMTP de la section 23 quand le hook saute les sections 20 à 22 (H4, H7, H10b en KO, 09/12/2026).
sq "UPDATE PILOTES SET mails_actifs=0 WHERE id=$PW1"
CL=$(mktemp)
curl -s -c "$CL" -b "$CL" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTPW1" --data-urlencode "password=nouveaupw" --data-urlencode "token=tok-logout-1" --data-urlencode "redirect=http://127.0.0.1:5123/simaddon-callback/?token=tok-logout-1"
check_eq "L1 connexion depuis SimAddon : jeton enregistré" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-1'")"
curl -s -c "$CL" -b "$CL" -o /dev/null "$BASE/logout.php"
check_eq "L2 déconnexion sur le site : jeton SimAddon conservé" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-1'")"
check_eq "L2b cookie simaddon_token effacé du navigateur" "0" "$(awk '$6=="simaddon_token" && $7!=""' "$CL" | wc -l | tr -d ' ')"
check_eq "L3 session SimAddon toujours valide (LED)" "200" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/api_check_session.php?token=tok-logout-1")"
sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0 WHERE immat='F-TEST1'"
r=$(volauth "tok-logout-1" TSTPW1 506); check_in "L4 envoi du vol après déconnexion du site -> accepté" '"status":"success"' "$r"
# Navigateur sans connexion SimAddon : l'ancien code supprimait alors TOUS les jetons du pilote
sq "INSERT INTO simaddon_tokens (user_id, token, expires_at) VALUES ($PW1,'tok-logout-2',NULL)"
CL2=$(mktemp)
curl -s -c "$CL2" -b "$CL2" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTPW1" --data-urlencode "password=nouveaupw"
curl -s -c "$CL2" -b "$CL2" -o /dev/null "$BASE/logout.php"
check_eq "L5 déconnexion d'un navigateur sans jeton : jetons du pilote conservés" "2" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE user_id=$PW1")"
# File > Logout de SimAddon : pas de session PHP, cookie simaddon_token seul
curl -s -o /dev/null -A "Mozilla/5.0 (Windows NT) SimAddon/1.0" -b "simaddon_token=tok-logout-1" "$BASE/logout.php"
check_eq "L6 File > Logout de SimAddon : jeton révoqué" "0" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-1'")"
check_eq "L6b autre jeton du pilote intact" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-2'")"
r=$(volauth "tok-logout-1" TSTPW1 507); check_in "L6c envoi avec le jeton révoqué -> HTTP 401" "HTTP401" "$r"
LOGL=$(docker exec simweb-web-test sh -c "tail -n 30 /var/www/html/scripts/logs/login.log")
check_in "L7 trace : déconnexion du site" "logged out from the site, SimAddon token kept." "$LOGL"
check_in "L7b trace : déconnexion SimAddon" "SimAddon logout: token of user $PW1 revoked." "$LOGL"
not_in "L7c jeton absent du log" "tok-logout" "$LOGL"
# Testeur 01/12/2026 : File > Logout quand le pot à cookies de SimAddon contient déjà un PHPSESSID anonyme
# (Logout suit la redirection vers index.php : la déconnexion suivante renvoie ce cookie de session vide)
sq "INSERT INTO simaddon_tokens (user_id, token, expires_at) VALUES ($PW1,'tok-logout-3',NULL)"
CL3=$(mktemp)
curl -s -c "$CL3" -b "$CL3" -o /dev/null -A "Mozilla/5.0 (Windows NT) SimAddon/1.0" "$BASE/index.php"
printf 'localhost\tFALSE\t/\tFALSE\t0\tsimaddon_token\ttok-logout-3\n' >> "$CL3"
check_eq "L8 pot SimAddon avec PHPSESSID anonyme (prérequis)" "1" "$(awk '$6=="PHPSESSID"' "$CL3" | wc -l | tr -d ' ')"
curl -s -L -c "$CL3" -b "$CL3" -o /dev/null -A "Mozilla/5.0 (Windows NT) SimAddon/1.0" "$BASE/logout.php"
check_eq "L8b File > Logout avec PHPSESSID anonyme : jeton révoqué" "0" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-3'")"
# Testeur 01/12/2026 : connexion depuis SimAddon, onglet du site laissé ouvert, session PHP expirée côté serveur
# (session.gc_maxlifetime, 24 min par défaut), puis clic sur « Déconnexion » : le navigateur n'envoie plus que le cookie simaddon_token
CL4=$(mktemp)
curl -s -c "$CL4" -b "$CL4" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTPW1" --data-urlencode "password=nouveaupw" --data-urlencode "token=tok-logout-4" --data-urlencode "redirect=http://127.0.0.1:5123/simaddon-callback/?token=tok-logout-4"
SID4=$(awk '$6=="PHPSESSID"{print $7}' "$CL4")
check_eq "L9 connexion depuis SimAddon : jeton enregistré" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-4'")"
docker exec simweb-web-test sh -c "rm -f /tmp/sess_$SID4"
curl -s -c "$CL4" -b "$CL4" -o /dev/null "$BASE/logout.php"
check_eq "L9b session du site expirée puis Déconnexion dans le navigateur : jeton SimAddon conservé" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-4'")"
check_in "L9c trace : déconnexion avec session expirée" "Logout from the site with an expired session, SimAddon token kept." "$(docker exec simweb-web-test sh -c "tail -n 10 /var/www/html/scripts/logs/login.log")"
# Testeur 01/12/2026 : suite du parcours W2b côté SimAddon (LED, puis envoi du vol avec le jeton de la connexion)
check_eq "L9d après la Déconnexion (session expirée) : LED SimAddon toujours verte" "200" "$(curl -s -o /dev/null -w '%{http_code}' -b "simaddon_token=tok-logout-4" -A "Mozilla/5.0 (Windows NT) SimAddon/1.0" "$BASE/api/api_check_session.php?token=tok-logout-4")"
sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0 WHERE immat='F-TEST1'"
r=$(volauth "tok-logout-4" TSTPW1 508); check_in "L9e puis envoi du vol depuis SimAddon -> accepté" '"status":"success"' "$r"
# Même parcours avec un vrai navigateur (User-Agent Chrome) : seul « SimAddon/ » doit révoquer
CL5=$(mktemp); UA_NAV="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
curl -s -c "$CL5" -b "$CL5" -o /dev/null -A "$UA_NAV" -X POST "$BASE/login.php" --data-urlencode "callsign=TSTPW1" --data-urlencode "password=nouveaupw" --data-urlencode "token=tok-logout-5" --data-urlencode "redirect=http://127.0.0.1:5123/simaddon-callback/?token=tok-logout-5"
docker exec simweb-web-test sh -c "rm -f /tmp/sess_$(awk '$6=="PHPSESSID"{print $7}' "$CL5")"
curl -s -c "$CL5" -b "$CL5" -o /dev/null -A "$UA_NAV" "$BASE/logout.php"
check_eq "L9f Chrome, session expirée, Déconnexion : jeton conservé" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-5'")"
# Puis File > Logout de SimAddon (son pot contient le jeton ajouté à la connexion) : là, révoqué
curl -s -L -o /dev/null -A "Mozilla/5.0 (Windows NT) SimAddon/1.0" -b "simaddon_token=tok-logout-5" "$BASE/logout.php"
check_eq "L9g puis File > Logout dans SimAddon : jeton révoqué" "0" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-logout-5'")"
rm -f "$CL5"
# Doc de l'import : la déconnexion du site ne supprime pas le jeton (FR/EN/ES)
curl -s -c "$CL3" -b "$CL3" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTPW1" --data-urlencode "password=nouveaupw"
for lg in "fr|ne supprime pas le jeton" "en|does not delete the token" "es|no borra el token"; do
  check_in "L10 doc import (${lg%%|*}) : déconnexion du site documentée" "${lg#*|}" "$(curl -s -b "$CL3" -c "$CL3" "$BASE/pages/doc_scripts/doc_importer_vol.php?lang=${lg%%|*}")"
done
rm -f "$CL3" "$CL4"
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PW1"
rm -f "$CL" "$CL2"
sq "DELETE FROM simaddon_tokens WHERE user_id IN ($PW1,$PW2)"
sq "DELETE FROM PILOTES WHERE callsign IN ('TSTPW1','TSTPW2')"
rm -f "$CP"

echo "== 20. Contrat SimAddon 6.1.1 / 6.1.2 / 6.1.3 / 6.1.4 : un vol complet, requêtes exactes de ces versions =="
# Requêtes, champs et formats relevés dans le code des tags 6.1.1 et 6.1.2 (identiques pour ces appels).
# Catalogue : _ia/tests/parcours.md (P1 à P11). Si un cas casse ici, SimAddon casse chez les pilotes.
T=token-test-123
# jget <chemin.a.b> : valeur JSON lue sur l'entrée (ABSENT si la clé manque)
jget(){ php -r '$d=json_decode(stream_get_contents(STDIN),true); $v=$d; foreach(explode(".",$argv[1]) as $k){ if(!is_array($v)||!array_key_exists($k,$v)){echo "ABSENT";exit;} $v=$v[$k]; } echo is_bool($v)?($v?"true":"false"):(is_array($v)?"ARRAY":(string)$v);' -- "$1"; }
# cles <liste> <clé>... : clés manquantes dans au moins un élément de la liste (OK si aucune)
cles(){ php -r '$d=json_decode(stream_get_contents(STDIN),true); $l=$d[$argv[1]]??null; if(!is_array($l)||!$l){echo "LISTE VIDE OU ABSENTE";exit;} $m=[]; foreach(array_slice($argv,2) as $k){ foreach($l as $it){ if(!is_array($it)||!array_key_exists($k,$it)){$m[]=$k;break;} } } echo $m?implode(",",$m):"OK";' -- "$@"; }
# scal <liste> : nombre de valeurs non scalaires (SimAddon lit chaque élément en Dictionary<string,string> : un objet ou un tableau imbriqué fait échouer TOUTE la liste)
scal(){ php -r '$d=json_decode(stream_get_contents(STDIN),true); $l=$d[$argv[1]]??null; if(!is_array($l)||!$l){echo "LISTE VIDE OU ABSENTE";exit;} $n=0; foreach($l as $it){ foreach((array)$it as $v){ if($v!==null && !is_scalar($v)) $n++; } } echo $n;' -- "$1"; }
sq "DELETE FROM RESERVATIONS WHERE pilote_id=$PID"
sq "DELETE FROM LIGNES_REGULIERES WHERE icao_dep='$DEP1' AND icao_arr='$ARR1'"
sq "INSERT INTO LIGNES_REGULIERES (icao_dep, icao_arr, type_ligne) VALUES ('$DEP1','$ARR1',1)"
LID=$(sq "SELECT id FROM LIGNES_REGULIERES WHERE icao_dep='$DEP1' AND icao_arr='$ARR1'")
sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0, localisation='$DEP1' WHERE immat='F-TEST1'"
sq "INSERT INTO RESERVATIONS (ligne_id,pilote_id,immat,statut) VALUES ($LID,$PID,'F-TEST1','reserved')"
# P1 démarrage : session enregistrée (paramètre token et cookie, comme SiteConnection.CheckSession)
U="$BASE/api/api_check_session.php?token=$T"
check_eq "C1 check_session : HTTP 200" "200" "$(curl -s -o /dev/null -w '%{http_code}' -b "simaddon_token=$T" "$U")"
B=$(curl -s -b "simaddon_token=$T" "$U")
check_eq "C1b authenticated=true" "true" "$(printf '%s' "$B" | jget authenticated)"
check_eq "C1c user.callsign lu par SimAddon" "TEST01" "$(printf '%s' "$B" | jget user.callsign)"
check_eq "C1d jeton inconnu : HTTP 401 (SimAddon relance la connexion)" "401" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/api_check_session.php?token=jeton-inconnu")"
# P3 données de démarrage
B=$(curl -s "$BASE/api/api_getMissions.php?session_token=$T")
check_eq "C2 missions : success" "true" "$(printf '%s' "$B" | jget success)"
check_eq "C2b missions : champs lus par SimAddon" "OK" "$(printf '%s' "$B" | cles missions libelle active est_controle types_autorises)"
check_eq "C2c missions : valeurs simples uniquement" "0" "$(printf '%s' "$B" | scal missions)"
B=$(curl -s "$BASE/api/api_getFlotte.php?session_token=$T")
check_eq "C3 flotte : success" "true" "$(printf '%s' "$B" | jget success)"
check_eq "C3b flotte : champs lus par SimAddon" "OK" "$(printf '%s' "$B" | cles immats immat fleet_type etat en_vol status controle_a_faire)"
check_eq "C3c flotte : valeurs simples uniquement" "0" "$(printf '%s' "$B" | scal immats)"
B=$(curl -s "$BASE/api/api_getLastAirportUpdate.php?session_token=$T")
check_eq "C4 date de mise à jour des aéroports : success" "true" "$(printf '%s' "$B" | jget success)"
check_in "C4b champ last_update présent" "last_update" "$B"
B=$(curl -s "$BASE/api/api_getAirports.php?session_token=$T")
check_eq "C5 aéroports : success" "true" "$(printf '%s' "$B" | jget success)"
check_eq "C5b aéroports : champs lus par SimAddon" "OK" "$(printf '%s' "$B" | cles aeroports ident name latitude_deg longitude_deg)"
check_eq "C5c aéroports : valeurs simples uniquement (pistes en texte JSON)" "0" "$(printf '%s' "$B" | scal aeroports)"
# P4 fret
B=$(curl -s "$BASE/api/api_getFretByIcao.php?ICAO=$DEP1&session_token=$T")
check_eq "C6 fret : success" "true" "$(printf '%s' "$B" | jget success)"
f=$(printf '%s' "$B" | jget fret); if printf '%s' "$f" | grep -qE '^-?[0-9]+(\.[0-9]+)?$'; then ok "C6b fret numérique ($f)"; else ko "C6b fret numérique | obtenu=[$f]"; fi
# P5 réservation détectée
B=$(curl -s "$BASE/api/api_check_reservation.php?callsign=TEST01&session_token=$T")
check_eq "C7 réservation : reserved=true" "true" "$(printf '%s' "$B" | jget reserved)"
check_eq "C7b reservation.immat" "F-TEST1" "$(printf '%s' "$B" | jget reservation.immat)"
check_eq "C7c reservation.icao_dep / icao_arr" "$DEP1-$ARR1" "$(printf '%s' "$B" | jget reservation.icao_dep)-$(printf '%s' "$B" | jget reservation.icao_arr)"
# P6 décollage : réservation consommée (ReservationMgr, champs en camelCase)
resa_sa(){ curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/$1.php" --data-urlencode "callsign=TEST01" --data-urlencode "immat=F-TEST1" \
    --data-urlencode "departureIcao=$DEP1" --data-urlencode "arrivalIcao=$ARR1" --data-urlencode "session_token=$T"; }
r=$(resa_sa api_consume_reservation); check_in "C8 consume_reservation (format 6.1.x) -> HTTP 200" "HTTP200" "$r"
check_eq "C8b réservation in_flight" "in_flight" "$(sq "SELECT statut FROM RESERVATIONS WHERE pilote_id=$PID AND ligne_id=$LID")"
# P7 en vol : statut (FlightRecCtrl, coordonnées en culture invariante)
r=$(curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_update_status.php" --data-urlencode "callsign=TEST01" --data-urlencode "plane=F-TEST1" \
    --data-urlencode "departure_icao=$DEP1" --data-urlencode "flying=1" --data-urlencode "arrival_icao=$ARR1" \
    --data-urlencode "latitude=45.50000" --data-urlencode "longitude=4.50000" --data-urlencode "session_token=$T")
check_in "C9 update_status en vol -> HTTP 200" "HTTP200" "$r"
check_eq "C9b ligne Live_FLIGHTS créée" "1" "$(sq "SELECT COUNT(*) FROM Live_FLIGHTS WHERE Callsign='TEST01'")"
# P8 arrivée : envoi du vol, champs exacts de SaveFlightDialog ; heures ToShortTimeString et note ToString("0.00") dépendent de la langue de Windows
TRACE='[{"Lat":45.72,"Long":4.94,"Alt":700,"Time":"2026-12-01T10:00:00+01:00"},{"Lat":45.9,"Long":5.1,"Alt":3500,"Time":"2026-12-01T10:20:00+01:00"}]'
vol_sa(){ curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1" \
    --data-urlencode "departure_icao=$1" --data-urlencode "departure_fuel=500.00" --data-urlencode "departure_time=$3" \
    --data-urlencode "arrival_icao=$2" --data-urlencode "arrival_fuel=420.00" --data-urlencode "arrival_time=$4" \
    --data-urlencode "note_du_vol=$5" --data-urlencode "mission=Vol Libre" --data-urlencode "commentaire=Vol de contrat" \
    --data-urlencode "payload=0.00" --data-urlencode "stall_ok=0" --data-urlencode "engine_cut_ok=0" --data-urlencode "tracegps=$TRACE" \
    --data-urlencode "session_token=$T"; }
NV=$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID")
NT=$(sq "SELECT COUNT(*) FROM TRACE_GPS")
r=$(vol_sa "$DEP1" "$ARR1" "10:00" "11:05" "8,00"); check_in "C10 envoi du vol, Windows en français (10:00, note 8,00) -> succès" '"status":"success"' "$r"
check_in "C10b HTTP 200" "HTTP200" "$r"
check_eq "C10c vol enregistré" "$((NV+1))" "$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID")"
check_eq "C10d trace GPS enregistrée" "$((NT+1))" "$(sq "SELECT COUNT(*) FROM TRACE_GPS")"
sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0 WHERE immat='F-TEST1'"
r=$(vol_sa "$ARR1" "$DEP1" "2:10 PM" "3:15 PM" "8.00"); check_in "C11 envoi du vol, Windows en anglais (2:10 PM, note 8.00) -> succès" '"status":"success"' "$r"
check_eq "C11b vol enregistré" "$((NV+2))" "$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID")"
# P9 fin de réservation
r=$(resa_sa api_complete_reservation); check_in "C12 complete_reservation (format 6.1.x) -> HTTP 200" "HTTP200" "$r"
check_eq "C12b réservation terminée" "completed" "$(sq "SELECT statut FROM RESERVATIONS WHERE pilote_id=$PID AND ligne_id=$LID")"
# Réponse d'erreur lisible par SimAddon (InterpretFlightResponse : JSON avec status et message)
r2=$(curl -s -X POST "$BASE/api/api_import_vol_direct.php" --data-urlencode "callsign=TEST01" --data-urlencode "session_token=jeton-inconnu" \
    --data-urlencode "immatriculation=F-TEST1" --data-urlencode "departure_icao=$DEP1" --data-urlencode "departure_fuel=500.00" --data-urlencode "departure_time=10:00" \
    --data-urlencode "arrival_icao=$ARR1" --data-urlencode "arrival_fuel=420.00" --data-urlencode "arrival_time=11:05" --data-urlencode "payload=0.00" \
    --data-urlencode "note_du_vol=8,00" --data-urlencode "mission=Vol Libre")
check_eq "C13 refus : JSON status=error lisible par SimAddon" "error" "$(printf '%s' "$r2" | jget status)"
check_in "C13b refus : message pour le pilote" "reconnectez-vous" "$(printf '%s' "$r2" | jget message)"
# 6.1.3 (livrée le 05/12/2026), relevé dans le code du tag : heures HH:mm (S-06), note "0.00" invariante,
# flight_time_seconds (durée sans les pauses), carburant et charge au-delà de 99 999 (S-40, A340 de SKY0021 : 102 662 kg).
# SimAddon n'accepte le vol que si HTTP 2xx ET "status":"success" (S-01, InterpretFlightResponse).
sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0, localisation='$DEP1' WHERE immat='F-TEST1'"
r=$(curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1"     --data-urlencode "departure_icao=$DEP1" --data-urlencode "departure_fuel=102662.00" --data-urlencode "departure_time=14:10"     --data-urlencode "arrival_icao=$ARR1" --data-urlencode "arrival_fuel=37082.00" --data-urlencode "arrival_time=15:15"     --data-urlencode "note_du_vol=8.00" --data-urlencode "mission=Vol Libre" --data-urlencode "commentaire=Vol de contrat 6.1.3 (F.R. V6.1.3)"     --data-urlencode "payload=73578.41" --data-urlencode "stall_ok=0" --data-urlencode "engine_cut_ok=0" --data-urlencode "tracegps=$TRACE"     --data-urlencode "flight_time_seconds=3600" --data-urlencode "session_token=$T")
check_in "C14 envoi du vol 6.1.3 (HH:mm, note 8.00, flight_time_seconds, 102 662 kg) -> status success" '"status":"success"' "$r"
check_in "C14b HTTP 200 (2xx exigé par la 6.1.3)" "HTTP200" "$r"
check_eq "C14c vol enregistré" "$((NV+3))" "$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID")"
check_eq "C14d carburant au départ gardé tel quel (> 99 999)" "102662.00" "$(sq "SELECT fuel_depart FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID ORDER BY id DESC LIMIT 1")"
check_eq "C14e durée sans les pauses retenue (3600 s pour 1 h 05 affichée)" "01:00:00" "$(sq "SELECT temps_vol FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID ORDER BY id DESC LIMIT 1")"
# Onglet Fuel (6.1.3) : GET public, sans jeton, User-Agent de FuelStatsCache ; clés lues par FuelStats.Parse
B=$(curl -s -A "SimAddon-FuelPlanner/1.0" -H "Accept: application/json" "$BASE/api/api_fuel_stats.php")
check_eq "C15 api_fuel_stats sans jeton : HTTP 200" "200" "$(curl -s -o /dev/null -w '%{http_code}' -A "SimAddon-FuelPlanner/1.0" -H "Accept: application/json" "$BASE/api/api_fuel_stats.php")"
check_eq "C15b pas de champ error" "ABSENT" "$(printf '%s' "$B" | jget error)"
check_eq "C15c units.fuel = kg (sinon l'onglet Fuel refuse les données)" "kg" "$(printf '%s' "$B" | jget units.fuel)"
check_eq "C15d fleet_types : champs lus par l'onglet Fuel" "OK" "$(printf '%s' "$B" | cles fleet_types id label type nb_vols conso_kg_per_nm conso_kg_per_h)"
check_eq "C15e global : objet présent" "ARRAY" "$(printf '%s' "$B" | jget global)"
# L'onglet Fuel retrouve l'avion choisi par son type : Avion.Designation (= fleet_type de api_getFlotte, urlDeserializer)
# comparé aux label (FuelStats.FindByLabel, casse et espaces ignorés). Un label pris dans une autre colonne : plus aucun avion trouvé.
FT1=$(curl -s "$BASE/api/api_getFlotte.php?session_token=$T" | php -r '$d=json_decode(stream_get_contents(STDIN),true); foreach(($d["immats"]??[]) as $a){ if(($a["immat"]??"")==="F-TEST1") echo $a["fleet_type"]??""; }')
check_eq "C15f type de F-TEST1 dans api_getFlotte ([$FT1]) retrouvé parmi les label" "1" "$(printf '%s' "$B" | php -r '$d=json_decode(stream_get_contents(STDIN),true); $k=strtolower(trim($argv[1])); $n=0; foreach(($d["fleet_types"]??[]) as $f){ if($k!=="" && strtolower(trim((string)($f["label"]??"")))===$k) $n++; } echo $n>0?1:0;' -- "$FT1")"
# FuelStats.GetDouble : nombre JSON, ou texte numérique au point décimal ; sinon la valeur est perdue sans message (pas de conso affichée)
check_eq "C15g id, nb_vols, conso_* : nombres lisibles par SimAddon (ou null pour conso_*)" "OK" "$(printf '%s' "$B" | php -r '$d=json_decode(stream_get_contents(STDIN),true); $m=[]; $num=function($v,$nul){ return ($nul&&$v===null)||is_int($v)||is_float($v)||(is_string($v)&&preg_match("/^-?[0-9]+(\\.[0-9]+)?([eE][-+]?[0-9]+)?$/",$v)); }; foreach(($d["fleet_types"]??[]) as $i=>$f){ foreach(["id"=>false,"nb_vols"=>false,"conso_kg_per_nm"=>true,"conso_kg_per_h"=>true] as $k=>$nul){ if(!$num($f[$k]??null,$nul)) $m[]="$k#$i"; } } foreach(["conso_kg_per_nm","conso_kg_per_h"] as $k){ if(!$num($d["global"][$k]??null,true)) $m[]="global.$k"; } echo $m?implode(",",array_slice($m,0,5)):"OK";')"
# Page « Connexion réussie » de SimAddon 6.1.3 (SiteConnection.BuildLoginSuccessHtml) : logo, icône et photos chargés sur le site.
# DC3.png est aussi tiré au hasard, mais il n'est pas versionné (.gitignore assets/images/) : non vérifié ici.
for img in logo.png favicon-16x16.png A319.jpg "Toliss%20A321.jpg" opliner.jpg; do
  check_eq "C16 image de la page de connexion SimAddon 6.1.3 : $img" "200" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/assets/images/$img")"
done
# 6.1.4 (livrée le 23/12/2026), relevé par différence avec le tag 6.1.3 : ni champ ni adresse nouveaux. Changent :
# la libération (flying=0) porte l'avion et l'indicatif déclarés en vol, peut être sans destination ni position ("0"),
# et est réessayée jusqu'à 3 fois ; après un vol de contrôle accepté, la flotte est relue (controle_a_faire).
st614(){ curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/api/api_update_status.php" --data-urlencode "callsign=TEST01" --data-urlencode "plane=F-TEST1" \
    --data-urlencode "departure_icao=$DEP1" --data-urlencode "flying=$1" --data-urlencode "arrival_icao=$2" \
    --data-urlencode "latitude=$3" --data-urlencode "longitude=$4" --data-urlencode "session_token=$T"; }
check_eq "C17 6.1.4 en vol : HTTP 200" "200" "$(st614 1 "$ARR1" 45.50000 4.50000)"
check_eq "C17b ... avion en vol sur le site" "1-1" "$(sq "SELECT COUNT(*) FROM Live_FLIGHTS WHERE Callsign='TEST01'")-$(sq "SELECT en_vol FROM FLOTTE WHERE immat='F-TEST1'")"
check_eq "C18 6.1.4 libération sans destination ni position : HTTP 200" "200" "$(st614 0 "" 0 0)"
check_eq "C18b ... avion libéré" "0-0" "$(sq "SELECT COUNT(*) FROM Live_FLIGHTS WHERE Callsign='TEST01'")-$(sq "SELECT en_vol FROM FLOTTE WHERE immat='F-TEST1'")"
check_eq "C18c libération répétée (nouvel essai) : HTTP 200, sans effet de bord" "200" "$(st614 0 "" 0 0)"
ctl614(){ curl -s "$BASE/api/api_getFlotte.php?session_token=$T" | php -r '$d=json_decode(stream_get_contents(STDIN),true); foreach(($d["immats"]??[]) as $a){ if(($a["immat"]??"")==="F-TEST1") echo $a["controle_a_faire"]??"ABSENT"; }'; }
sq "UPDATE FLOTTE SET status=0, controle_a_faire=1, etat=100, en_vol=0, localisation='$DEP1' WHERE immat='F-TEST1'"
check_eq "C19 avion à contrôler annoncé à SimAddon" "1" "$(ctl614)"
r=$(curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1" \
    --data-urlencode "departure_icao=$DEP1" --data-urlencode "departure_fuel=500.00" --data-urlencode "departure_time=16:00" \
    --data-urlencode "arrival_icao=$DEP1" --data-urlencode "arrival_fuel=420.00" --data-urlencode "arrival_time=16:30" \
    --data-urlencode "note_du_vol=8.00" --data "mission=Mission+De+Contr%C3%B4le" --data-urlencode "commentaire=Vol de contrat (F.R. V6.1.4)" \
    --data-urlencode "payload=0.00" --data-urlencode "stall_ok=1" --data-urlencode "engine_cut_ok=1" --data-urlencode "tracegps=$TRACE" \
    --data-urlencode "flight_time_seconds=1800" --data-urlencode "session_token=$T")
check_in "C19b vol de contrôle 6.1.4 accepté" '"status":"success"' "$r"
check_in "C19c HTTP 200" "HTTP200" "$r"
check_eq "C19d flotte relue : contrôle levé (sinon SimAddon reverrouille l'avion)" "0" "$(ctl614)"
sq "DELETE FROM Live_FLIGHTS WHERE Callsign='TEST01'"
sq "DELETE FROM RESERVATIONS WHERE pilote_id=$PID"
sq "DELETE FROM LIGNES_REGULIERES WHERE id=$LID"
sq "UPDATE FLOTTE SET en_vol=0, status=0, etat=100, controle_a_faire=0 WHERE immat='F-TEST1'"

echo "== 21. Mails : réponse exacte du serveur SMTP dans les logs (faux SMTP, PHP 8.4 comme la prod) =="
# Le vrai includes/mail_utils.php est exécuté dans un conteneur php:8.4-cli jetable contre docker-test/fake_smtp.py,
# sur un réseau Docker isolé. Aucune base, aucun vrai envoi. MAIL_UTILS permet de rejouer la section sur un autre fichier.
REPO=$(cd .. && pwd)
MAIL_UTILS=${MAIL_UTILS:-$REPO/includes/mail_utils.php}
MNET=simweb-mailtest
docker rm -f simweb-smtp-test >/dev/null 2>&1; docker network rm $MNET >/dev/null 2>&1
docker network create $MNET >/dev/null
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-test --network $MNET --network-alias faux-smtp \
    -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" python:3.12-alpine python -u /s/fake_smtp.py 2525 >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-test python -c "import socket; socket.create_connection(('127.0.0.1',2525),1)" 2>/dev/null && break; sleep 1; done
sed 's/^port = 2525/port = 2599/' mailtest.ini > mailtest_down.ini
# mt <cas> [ini] : une ligne JSON par cas, stderr (error_log) inclus dans $MT_ALL pour le contrôle du mot de passe
# $3 : sendmail_path de PHP (fonction mail()) ; par défaut elle écrit dans /tmp/via_mail.eml, lu par la sonde
mt(){ MSYS_NO_PATHCONV=1 docker run --rm --network $MNET -v "$REPO/includes:/app/includes:ro" -v "$MAIL_UTILS:/app/includes/mail_utils.php:ro" \
    -v "$PWD/${2:-mailtest.ini}:/app/config.ini:ro" -v "$PWD/mail_probe_test.php:/app/t.php:ro" php:8.4-cli \
    php -d "sendmail_path=${3:-cat >> /tmp/via_mail.eml}" ${4:+-d "$4"} /app/t.php "$1" 2>&1; }
MT_ALL=""
o=$(mt ok);     MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP1 mail accepté du premier coup" "true-true" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget premier_essai)"
o=$(mt spam);   MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); e=$(printf '%s' "$j" | jget erreur)
check_eq "MP2 refus 550 : échec signalé" "false" "$(printf '%s' "$j" | jget succes)"
check_in "MP2b message habituel conservé (analyseur de logs, appelants)" "SMTP Error: data not accepted." "$e"
check_in "MP2c code SMTP et code étendu du serveur" "550 5.7.1" "$e"
check_in "MP2d texte exact du serveur" "Message refuse : spam (test)" "$e"
o=$(mt quota);  MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_in "MP3 refus temporaire : code 451 4.7.1 visible" "451 4.7.1" "$(printf '%s' "$j" | jget erreur)"
o=$(mt flaky);  MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); l=$(printf '%s' "$j" | jget log)
check_eq "MP4 échec puis réussite au 2e essai" "true-2" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget tentatives)"
check_in "MP4b tentative ratée tracée avec le code du serveur" "451 4.7.1" "$l"
check_in "MP4c réussite tracée" "SUCCESS: Mail envoye avec succes apres 2 tentatives" "$l"
check_in "MP4d attente réelle tracée" "INFO: Attente avant retry: 1s" "$l"
not_in "MP4e sonde supprimée : « Retry N/N » (doublon, délai faux)" "Retry 2/3" "$l"
not_in "MP4f sonde supprimée : verrou acquis/libéré" "Verrou d'envoi" "$l"
o=$(mt rcptko); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); e=$(printf '%s' "$j" | jget erreur)
check_in "MP5 destinataire refusé : détail du serveur" "Destinataire inconnu (test)" "$e"
check_eq "MP5b détail non répété" "1" "$(printf '%s' "$e" | grep -o 'Destinataire inconnu (test)' | wc -l | tr -d ' ')"
o=$(mt ok mailtest_down.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP6 serveur injoignable : échec propre" "false" "$(printf '%s' "$j" | jget succes)"
check_in "MP6b message de connexion habituel" "Could not connect" "$(printf '%s' "$j" | jget erreur)"
# Sans serveur, PHPMailer range l'errno du socket (111 refusé, 110 délai, 0 DNS) dans smtp_code et le texte dans smtp_code_ex :
# ce n'est pas une réponse SMTP, la trace ne doit pas le présenter comme « [SMTP 111 ... : ] »
e=$(printf '%s' "$j" | jget erreur)
not_in "MP6d errno du socket non présenté comme code SMTP" "[SMTP 111" "$e"
not_in "MP6e pas de texte serveur vide « : ] »" " : ]" "$e"
# Mot de passe SMTP changé chez l'hébergeur : 535 au AUTH ; le message habituel doit rester
sed 's/^username = .*/username = authko/' mailtest.ini > mailtest_authko.ini
o=$(mt ok mailtest_authko.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP8 authentification refusée : échec propre" "false" "$(printf '%s' "$j" | jget succes)"
check_in "MP8b message habituel « Could not authenticate »" "SMTP Error: Could not authenticate." "$(printf '%s' "$j" | jget erreur)"
# Repli SMTP -> mail() (23/12/2026) : OVH refuse « 550 5.7.0 Mail quota exceeded » (IP partagée) alors que le site n'envoie presque rien.
# mailtest.ini est en « transport = smtp » (MP1 à MP9) ; les variantes ci-dessous changent seulement ce réglage.
sed 's/^transport = .*/transport = auto/' mailtest.ini > mailtest_auto.ini
sed 's/^transport = .*/transport = mail/' mailtest.ini > mailtest_mail.ini
sed 's/^transport = .*/transport = auto/' mailtest_down.ini > mailtest_autodown.ini
sed 's/^transport = .*/transport = mail/' mailtest_down.ini > mailtest_maildown.ini
sed 's/^transport = .*/transport = nimportequoi/' mailtest.ini > mailtest_inconnu.ini
o=$(mt ovhquota mailtest_auto.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); l=$(printf '%s' "$j" | jget log); v=$(printf '%s' "$j" | jget via_mail)
check_eq "MP10 quota OVH, mode auto : le mail part quand même" "true-mail-1" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget transport)-$(printf '%s' "$j" | jget tentatives)"
check_in "MP10b mail() a reçu le bon destinataire" "To: ovhquota@example.invalid" "$v"
check_in "MP10c mail() a reçu le bon objet" "Subject: Test ovhquota" "$v"
check_in "MP10d expéditeur inchangé (SPF d'OVH)" "noreply@example.invalid" "$v"
check_in "MP10e repli tracé avec la réponse exacte du serveur" "Repli sur mail() apres echec SMTP" "$l"
check_in "MP10f cause du repli visible" "550 5.7.0" "$l"
check_in "MP10g réussite par mail() tracée" "SUCCESS: Mail envoye par mail() avec succes" "$l"
check_eq "MP10h repli immédiat : aucune attente entre les deux (budget 1 s)" "oui" "$(printf '%s' "$j" | jget duree | awk '{print ($1 < 1.0) ? "oui" : "non"}')"
o=$(mt ovhquota mailtest.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP11 mode smtp : quota OVH = échec, comme avant (réglage de repli coupé)" "false" "$(printf '%s' "$j" | jget succes)"
check_eq "MP11b mode smtp : mail() jamais appelé" "" "$(printf '%s' "$j" | jget via_mail)"
o=$(mt ok mailtest_auto.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP12 mode auto, SMTP en bon état : SMTP d'abord, mail() non utilisé" "true-true-" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget premier_essai)-$(printf '%s' "$j" | jget via_mail)"
o=$(mt ok mailtest_maildown.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP13 mode mail, SMTP injoignable : le mail part par mail() sans toucher au SMTP" "true" "$(printf '%s' "$j" | jget succes)"
check_in "MP13b mail() a reçu le mail" "Subject: Test ok" "$(printf '%s' "$j" | jget via_mail)"
o=$(mt ok mailtest_autodown.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP14 mode auto, SMTP injoignable : repli sur mail()" "true-mail" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget transport)"
o=$(mt ovhquota_seul mailtest_auto.ini '/bin/false'); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); e=$(printf '%s' "$j" | jget erreur)
check_eq "MP15 SMTP et mail() en échec : échec signalé" "false" "$(printf '%s' "$j" | jget succes)"
check_in "MP15b les deux causes sont dans l'erreur : SMTP" "550 5.7.0" "$e"
check_in "MP15c les deux causes sont dans l'erreur : mail()" "mail() :" "$e"
o=$(mt ovhquota_html mailtest_auto.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); v=$(printf '%s' "$j" | jget via_mail)
check_in "MP16 mail HTML par mail() : version HTML et version texte conservées" "multipart/alternative" "$v"
check_in "MP16b version texte fournie par l'appelant (corps en base64)" "$(printf 'Bonjour pilote (texte)' | base64 | tr -d '\n')" "$(printf '%s' "$v" | tr -d '\r\n')"
o=$(mt ovhquota mailtest_inconnu.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP17 réglage inconnu = auto (le mail part)" "true-mail" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget transport)"
# Testeur (23/12/2026) : ce que les vrais appelants envoient (objet accentué, pièce jointe PDF des crons de salaires et de grades) survit au repli
o=$(mt ovhquota_pj mailtest_auto.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); v=$(printf '%s' "$j" | jget via_mail)
check_eq "MP18 repli avec pièce jointe : le mail part par mail()" "true-mail" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget transport)"
check_in "MP18b objet accentué encodé UTF-8" "Subject: =?UTF-8?" "$v"
check_in "MP18c pièce jointe PDF conservée (contenu en base64)" "$(printf '%%PDF-1.4 fiche de test\n' | base64 | tr -d '\n')" "$(printf '%s' "$v" | tr -d '\r\n')"
check_in "MP18d ... avec son nom accentué" "Content-Disposition: attachment; filename=\"=?UTF-8?Q?Fiche_de_paie_=C3=A9.pdf?=\"" "$v"
check_in "MP18e corps accentué en quoted-printable" "Bonjour =C3=A9 =C3=A0 =E2=82=AC ligne1" "$v"
sed -e 's/^transport = .*/transport = mail/' -e 's/^from_email = .*/from_email =/' mailtest.ini > mailtest_mailsans.ini
o=$(mt ok mailtest_mailsans.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP19 mode mail sans expéditeur configuré : échec propre, texte inchangé" "false-Configuration SMTP manquante" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget erreur)"
o=$(mt adresse_invalide mailtest_auto.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{')
check_eq "MP20 adresse invalide, mode auto : toujours un échec (le repli ne le masque pas), 2 essais" "false-2" "$(printf '%s' "$j" | jget succes)-$(printf '%s' "$j" | jget tentatives)"
check_in "MP20b ... motif conservé dans l'erreur" "Invalid address" "$(printf '%s' "$j" | jget erreur)"
check_eq "MP20c ... mail() jamais appelé avec une adresse invalide" "" "$(printf '%s' "$j" | jget via_mail)"
o=$(mt rcptko mailtest_auto.ini); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); e=$(printf '%s' "$j" | jget erreur)
check_eq "MP21 destinataire refusé par le serveur (550 5.1.1), mode auto : échec conservé, pas de repli" "false" "$(printf '%s' "$j" | jget succes)"
check_in "MP21b ... le motif du serveur reste visible" "Destinataire inconnu (test)" "$e"
check_eq "MP21c ... mail() jamais appelé (il aurait accepté le message et masqué l'erreur)" "" "$(printf '%s' "$j" | jget via_mail)"
o=$(mt ovhquota_seul mailtest_auto.ini 'cat >> /tmp/via_mail.eml' 'disable_functions=mail'); MT_ALL="$MT_ALL$o"; j=$(printf '%s\n' "$o" | grep '^{'); e=$(printf '%s' "$j" | jget erreur)
check_eq "MP22 mail() désactivé par l'hébergeur (disable_functions) : échec propre, pas d'erreur fatale" "false" "$(printf '%s' "$j" | jget succes)"
check_in "MP22b ... cause SMTP et cause mail() dans l'erreur" "550 5.7.0" "$e"
check_in "MP22c ... mail() indisponible nommé" "mail() indisponible" "$e"
not_in "MP6c pas d'erreur PHP" "Fatal error" "$MT_ALL"
not_in "MP7 mot de passe SMTP absent de toutes les sorties" "MotDePasseSmtpDeTest" "$MT_ALL"
# MP9 : un vrai appelant, le cron update_fret.php (réglages par défaut : 10 essais, verrou actif), dans l'image du site,
# contre le faux SMTP. Ses logs vont dans un dossier jetable (jamais scripts/logs, où peuvent se trouver des copies de prod).
CNET=$(docker inspect simweb-db-test -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{end}}')
WIMG=$(docker inspect simweb-web-test -f '{{.Config.Image}}')
docker network connect --alias faux-smtp "$CNET" simweb-smtp-test
rm -rf _mail_logs; mkdir -p _mail_logs
# Base jetable de 20 aéroports (07/12/2026, budget de 30 s) : sur les 29 000 de la base de test, le cron passait 24 s par
# exécution en UPDATE ; le mail, seul objet du test, est le même. La base de test principale n'est plus touchée.
sq "DROP DATABASE IF EXISTS _mp9; CREATE DATABASE _mp9; CREATE TABLE _mp9.AEROPORTS AS SELECT * FROM AEROPORTS LIMIT 20; CREATE TABLE _mp9.VARIABLES_CONFIG LIKE VARIABLES_CONFIG"
# minimum de fret par aéroport (JF, 11/12/2026) : un vidé, un jamais rempli (NULL), un presque vide, un au-dessus du minimum
sq "SET @n=0; UPDATE _mp9.AEROPORTS SET ident=CONCAT('ZZ',LPAD(@n:=@n+1,2,'0')), fret=150; UPDATE _mp9.AEROPORTS SET fret=0 WHERE ident='ZZ01'; UPDATE _mp9.AEROPORTS SET fret=NULL WHERE ident='ZZ02'; UPDATE _mp9.AEROPORTS SET fret=500000 WHERE ident='ZZ04'"
cron_mail(){ sed -e 's/^host = nulle-part$/host = db/' -e 's/^name = aucune$/name = _mp9/' -e 's/^user = aucun$/user = root/' \
    -e 's/^password = aucun$/password = rootpw/' -e "s/^admin_email = .*/admin_email = $1/" mailtest.ini > mailtest_cron.ini
  MSYS_NO_PATHCONV=1 docker run --rm --network "$CNET" -v "$REPO:/var/www/html:ro" -v "$MAIL_UTILS:/var/www/html/includes/mail_utils.php:ro" \
    -v "$PWD/mailtest_cron.ini:/var/www/html/config.ini:ro" -v "$PWD/_mail_logs:/var/www/html/scripts/logs" "$WIMG" php /var/www/html/scripts/update_fret.php 2>&1; }
o=$(cron_mail ok-cron@example.invalid); MT_ALL="$MT_ALL$o"; l=$(cat _mail_logs/update_fret.log 2>/dev/null)
check_in "MP9 cron update_fret : mail parti du premier coup et journalisé" "Mail recapitulatif envoye a ok-cron@example.invalid" "$l"
check_eq "FR1 cron update_fret : aéroports vidé, sans valeur et presque vide remontés à 200 000 kg" "200000 200000 200000" "$(sq "SELECT GROUP_CONCAT(fret ORDER BY ident SEPARATOR ' ') FROM _mp9.AEROPORTS WHERE ident IN ('ZZ01','ZZ02','ZZ03')")"
check_eq "FR2 cron update_fret : un aéroport au-dessus du minimum garde son fret, plus 1 à 100 kg" "1" "$(sq "SELECT fret BETWEEN 500001 AND 500100 FROM _mp9.AEROPORTS WHERE ident='ZZ04'")"
check_eq "FR3 cron update_fret : aucun aéroport sous le minimum" "0" "$(sq "SELECT COUNT(*) FROM _mp9.AEROPORTS WHERE fret IS NULL OR fret<200000")"
check_in "FR4 cron update_fret : nombre d'aéroports remontés tracé" "19 aéroports remontés au minimum de 200000 kg" "$l"
o=$(cron_mail flaky-cron@example.invalid); MT_ALL="$MT_ALL$o"; l=$(cat _mail_logs/update_fret.log 2>/dev/null)
check_in "MP9b cron update_fret : mail parti au 2e essai (retour tableau) et journalisé" "Mail recapitulatif envoye a flaky-cron@example.invalid" "$l"
not_in "MP9c cron update_fret : aucune erreur de mail ni d'erreur PHP" "Erreur" "$l$o"
check_eq "MP9d cron update_fret : il a bien tourné sur la base jetable" "1" "$(sq "SELECT COUNT(*) FROM _mp9.VARIABLES_CONFIG WHERE nom='aeroports_last_admin_update'")"
# MP9e (testeur, 23/12/2026) : même cron, mais le SMTP répond « 550 5.7.0 quota » (ovhquota@) et le réglage est celui par défaut de la prod
# (transport absent = auto) : le cron doit journaliser l'envoi réussi, sans réessais de 2 minutes. mail() écrit dans scripts/logs/via_mail.eml
# (dossier jetable). timeout : sur l'ancien code (10 essais espacés), le test échoue en 40 s au lieu d'attendre la fin des réessais.
sed -e 's/^host = nulle-part$/host = db/' -e 's/^name = aucune$/name = _mp9/' -e 's/^user = aucun$/user = root/' -e 's/^password = aucun$/password = rootpw/' \
    -e "s/^admin_email = .*/admin_email = ovhquota@example.invalid/" -e '/^transport = /d' mailtest.ini > mailtest_cron.ini
docker rm -f simweb-cron-repli >/dev/null 2>&1; rm -f _mail_logs/update_fret.log _mail_logs/via_mail.eml
TC9=$(date +%s)
o=$(MSYS_NO_PATHCONV=1 timeout 40 docker run --rm --name simweb-cron-repli --network "$CNET" -v "$REPO:/var/www/html:ro" -v "$MAIL_UTILS:/var/www/html/includes/mail_utils.php:ro" \
    -v "$PWD/mailtest_cron.ini:/var/www/html/config.ini:ro" -v "$PWD/_mail_logs:/var/www/html/scripts/logs" "$WIMG" \
    php -d "sendmail_path=cat >> /var/www/html/scripts/logs/via_mail.eml" /var/www/html/scripts/update_fret.php 2>&1); DC9=$(( $(date +%s) - TC9 ))
docker rm -f simweb-cron-repli >/dev/null 2>&1; l=$(cat _mail_logs/update_fret.log 2>/dev/null); MT_ALL="$MT_ALL$o"
check_in "MP9e cron update_fret, SMTP en quota : mail récapitulatif journalisé comme envoyé" "Mail recapitulatif envoye a ovhquota@example.invalid" "$l"
check_in "MP9f ... parti par mail() (copie lue dans le dossier jetable)" "Subject: " "$(cat _mail_logs/via_mail.eml 2>/dev/null)"
check_eq "MP9g ... sans réessais : moins de 20 s" "oui" "$([ "$DC9" -lt 20 ] && echo oui || echo "non ($DC9 s)")"
not_in "MP9h ... aucune erreur de mail ni d'erreur PHP" "Erreur" "$l$o"
sq "DROP DATABASE _mp9"

echo "== 22. Rotation des logs : logs actifs découpés par mois, sans perte (cron rotate_logs.php) =="
# Le vrai scripts/rotate_logs.php (ou ROTATE=fichier pour rejouer une autre version) dans php:8.4-cli + extension zip
# (la prod l'a, l'image du site non), sur un dossier de logs jetable, mail vers le faux SMTP de la section 21.
# Incident du 05/12/2026 : seuls les fichiers non modifiés le mois écoulé étaient archivés (logs actifs jamais),
# et le script s'arrêtait en erreur au mail (t() sans lang.php) ; la tâche OVH a fini suspendue.
ROTATE=${ROTATE:-$REPO/scripts/rotate_logs.php}
RIMG=simweb-php84-zip
docker image inspect $RIMG >/dev/null 2>&1 || printf 'FROM php:8.4-cli\nRUN apt-get update && apt-get install -y --no-install-recommends libzip-dev && docker-php-ext-install zip && rm -rf /var/lib/apt/lists/*\n' | docker build -q -t $RIMG - >/dev/null
sed -e "s/^admin_email = .*/admin_email = rot@example.invalid/" mailtest.ini > mailtest_rot.ini
rm -rf _rot_logs; mkdir -p _rot_logs
rot(){ MSYS_NO_PATHCONV=1 docker run --rm --network "$CNET" -v "$REPO:/var/www/html:ro" -v "$ROTATE:/var/www/html/scripts/rotate_logs.php:ro" \
    -v "$PWD/mailtest_rot.ini:/var/www/html/config.ini:ro" -v "$PWD/_rot_logs:/var/www/html/scripts/logs" -v "$PWD/_rot_hold.php:/h.php:ro" \
    $RIMG sh -c "$1" 2>&1; }
# zent <zip> <entrée> : contenu d'une entrée d'archive (vide si absente)
zent(){ python -c "import zipfile,sys
try: sys.stdout.buffer.write(zipfile.ZipFile(sys.argv[1]).read(sys.argv[2]))
except Exception: pass" "$1" "$2"; }
M0=$(date +%Y-%m); M1=$(date -d "$M0-01 -1 month" +%Y-%m); M2=$(date -d "$M0-01 -2 month" +%Y-%m); M5=$(date -d "$M0-01 -5 month" +%Y-%m)
printf '%s\n' "$M2-10 08:00:00 R1 ancien" "$M2-28 23:59:59 R2 ancien fin" "$M1-01 00:00:00 R3 mois dernier" \
    "$M1-15 02:09:03 R4 bloc maintenance" "Appareils entrés en maintenance : 0" "------------------------" "" \
    "$M0-01 00:00:01 R5 ce mois" "$M0-01 04:14:00 [$M0-01 04:14:00] R6 crochets" > _rot_logs/actif.log
printf '%s\n' "$M1-03 10:00:00 C1 calme" > _rot_logs/calme.log
printf '%s\n' "$M5-07 09:00:00 V1 vieux fichier oublié" > _rot_logs/vieux.log
printf '%s\n' "$M0-02 10:00:00 N1 neuf seul" > _rot_logs/neuf.log
printf '%s\n' "$M2-02 02:14:02 [TRACE] ancienne rotation" > _rot_logs/rotate_logs.log
printf '%s\n' "sans date du tout" > _rot_logs/sansdate.log
python -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.writestr('actif.log','X0 deja archivee\n'); z.writestr('autre.log','A0 autre fichier\n'); z.close()" "_rot_logs/logs_$M1.zip"
cat > _rot_hold.php <<'PHPEOF'
<?php // tient le verrou d'écriture de logMsg() (LOCK_EX) sur actif.log 3 s, puis écrit une ligne, comme un vol reçu pendant la rotation
$f = fopen('/var/www/html/scripts/logs/actif.log', 'a'); flock($f, LOCK_EX); touch('/tmp/verrou');
sleep(3); fwrite($f, $argv[1] . "\n"); fflush($f); flock($f, LOCK_UN);
PHPEOF
o=$(rot "php /var/www/html/scripts/rotate_logs.php; echo rc=\$?")
check_in "LR1 rotation terminée sans erreur PHP (code 0)" "rc=0" "$o"
not_in "LR1b aucune erreur PHP ni « Erreur »" "rror" "$o"
check_eq "LR2 log actif : seules les lignes du mois en cours restent" "$(printf '%s\n' "$M0-01 00:00:01 R5 ce mois" "$M0-01 04:14:00 [$M0-01 04:14:00] R6 crochets")" "$(cat _rot_logs/actif.log)"
check_eq "LR3 lignes d'il y a 2 mois dans logs_$M2.zip" "$(printf '%s\n' "$M2-10 08:00:00 R1 ancien" "$M2-28 23:59:59 R2 ancien fin")" "$(zent _rot_logs/logs_$M2.zip actif.log)"
check_eq "LR4 archive du mois dernier complétée à la suite, bloc sans date gardé entier" \
    "$(printf '%s\n' "X0 deja archivee" "$M1-01 00:00:00 R3 mois dernier" "$M1-15 02:09:03 R4 bloc maintenance" "Appareils entrés en maintenance : 0" "------------------------")" \
    "$(zent _rot_logs/logs_$M1.zip actif.log)"
check_eq "LR4b autre entrée de l'archive existante intacte" "A0 autre fichier" "$(zent _rot_logs/logs_$M1.zip autre.log)"
check_eq "LR5 fichier calme archivé dans son mois" "$M1-03 10:00:00 C1 calme" "$(zent _rot_logs/logs_$M1.zip calme.log)"
check_eq "LR5b fichier calme vidé, pas supprimé (une écriture en attente n'est pas perdue)" "existe-0" "$([ -f _rot_logs/calme.log ] && echo existe)-$(wc -c < _rot_logs/calme.log 2>/dev/null | tr -d ' ')"
check_eq "LR5c vieux fichier oublié (5 mois) rattrapé dans logs_$M5.zip" "$M5-07 09:00:00 V1 vieux fichier oublié" "$(zent _rot_logs/logs_$M5.zip vieux.log)"
check_eq "LR6 log du mois en cours seul : inchangé" "$M0-02 10:00:00 N1 neuf seul" "$(cat _rot_logs/neuf.log)"
check_eq "LR6b log sans aucune date : inchangé" "sans date du tout" "$(cat _rot_logs/sansdate.log)"
l=$(cat _rot_logs/rotate_logs.log)
check_in "LR7 rotate_logs.log jamais archivé (ancienne ligne présente)" "ancienne rotation" "$l"
check_in "LR7b rotate_logs.log : fin de rotation tracée" "Fin de la rotation des logs" "$l"
check_in "LR8 mail récapitulatif parti et tracé" "Mail recapitulatif envoye a rot@example.invalid" "$l"
# 2e exécution : plus rien à archiver, archives identiques
sum(){ for z in _rot_logs/logs_*.zip; do for e in actif.log calme.log autre.log vieux.log; do zent "$z" "$e"; done; done | md5sum; }
S1=$(sum); A1=$(cat _rot_logs/actif.log)
o=$(rot "php /var/www/html/scripts/rotate_logs.php")
check_eq "LR9 2e exécution : log actif inchangé" "$A1" "$(cat _rot_logs/actif.log)"
check_eq "LR9b 2e exécution : archives inchangées (pas de doublon)" "$S1" "$(sum)"
check_in "LR9c 2e exécution : « rien à archiver » tracé" "Aucune ligne à archiver" "$(cat _rot_logs/rotate_logs.log)"
# verrou : une ligne écrite par le site (logMsg, LOCK_EX) pendant la rotation n'est pas perdue, la rotation attend
printf '%s\n' "$M1-20 10:00:00 R10 ancien avant verrou" "$A1" > _rot_logs/actif.log
o=$(rot "rm -f /tmp/verrou; php /h.php '$M0-05 12:00:00 R11 vol reçu pendant la rotation' & while [ ! -f /tmp/verrou ]; do sleep 0.1; done; t=\$(date +%s); php /var/www/html/scripts/rotate_logs.php >/dev/null; echo duree=\$(( \$(date +%s) - t )); wait")
check_in "LR10 ligne écrite pendant la rotation conservée" "R11 vol reçu pendant la rotation" "$(cat _rot_logs/actif.log)"
not_in "LR10b ligne ancienne bien sortie du log actif" "R10 ancien avant verrou" "$(cat _rot_logs/actif.log)"
check_in "LR10c ligne ancienne ajoutée à l'archive de son mois" "R10 ancien avant verrou" "$(zent _rot_logs/logs_$M1.zip actif.log)"
d=$(printf '%s' "$o" | sed -n 's/.*duree=\([0-9]*\).*/\1/p')
check_eq "LR10d la rotation a attendu le verrou d'écriture" "oui" "$([ "${d:-0}" -ge 2 ] && echo oui || echo non)"
# reprise : une exécution précédente a écrit l'archive puis s'est arrêtée avant de découper le log (coupure OVH, délai dépassé)
L12="$M1-25 03:00:00 R12 archivée mais pas découpée"
python -c "import zipfile,sys
z=zipfile.ZipFile(sys.argv[1]); d={n:z.read(n) for n in z.namelist()}; z.close()
d['actif.log']=d.get('actif.log',b'')+sys.argv[2].encode()+b'\n'
z=zipfile.ZipFile(sys.argv[1],'w')
for n,v in d.items(): z.writestr(n,v)
z.close()" "_rot_logs/logs_$M1.zip" "$L12"
A12=$(cat _rot_logs/actif.log); printf '%s\n' "$L12" "$A12" > _rot_logs/actif.log
rot "php /var/www/html/scripts/rotate_logs.php" >/dev/null
not_in "LR12 reprise après arrêt : la ligne déjà archivée sort du log actif" "R12 archivée" "$(cat _rot_logs/actif.log)"
check_eq "LR12b reprise après arrêt : la ligne n'est pas archivée deux fois" "1" "$(zent _rot_logs/logs_$M1.zip actif.log | grep -c 'R12 archivée')"
# archive illisible : le fichier n'est pas touché, l'erreur part dans le log et dans le mail (traduit), la tâche finit en code 0
M3=$(date -d "$M0-01 -3 month" +%Y-%m)
printf 'pas un zip\n' > "_rot_logs/logs_$M3.zip"
printf '%s\n' "$M3-12 08:00:00 R13 ligne d'un mois à l'archive abîmée" "$M1-12 08:00:00 R13 ligne du mois dernier" "$M0-01 01:00:00 R13 ce mois" > _rot_logs/abime.log
A13=$(md5sum < _rot_logs/abime.log)
cat > _rot_mail.php <<'PHPEOF'
<?php // remplace mail_utils.php : garde le mail récapitulatif dans un fichier au lieu de l'envoyer
function sendSummaryMail($subject, $body, $to = null, $maxRetries = 10, $options = []) { file_put_contents('/var/www/html/scripts/logs/_mail_rot.txt', "$subject\n$body"); return true; }
PHPEOF
o=$(MSYS_NO_PATHCONV=1 docker run --rm -v "$REPO:/var/www/html:ro" -v "$ROTATE:/var/www/html/scripts/rotate_logs.php:ro" -v "$PWD/mailtest_rot.ini:/var/www/html/config.ini:ro" \
    -v "$PWD/_rot_logs:/var/www/html/scripts/logs" -v "$PWD/_rot_mail.php:/var/www/html/includes/mail_utils.php:ro" $RIMG sh -c "php /var/www/html/scripts/rotate_logs.php; echo rc=\$?" 2>&1)
check_in "LR13 archive illisible : la tâche finit quand même en code 0" "rc=0" "$o"
check_eq "LR13b archive illisible : le log concerné n'est pas modifié" "$A13" "$(md5sum < _rot_logs/abime.log)"
check_in "LR13c archive illisible : erreur tracée dans rotate_logs.log" "Erreur: archive logs_$M3.zip pour abime.log" "$(cat _rot_logs/rotate_logs.log)"
m=$(cat _rot_logs/_mail_rot.txt 2>/dev/null)
check_in "LR13d archive illisible : le mail récapitulatif cite le fichier en erreur" "abime.log : archive logs_$M3.zip" "$m"
check_in "LR13e archive illisible : titre de la partie erreurs du mail traduit (clé script_rotate_mail_errors)" "Erreurs (fichiers laissés tels quels)" "$m"
# conservation (JF, 11/12/2026 : 30 jours) : l'archive faite à la rotation précédente part, même après février (28 jours) ; une archive plus récente reste
for a in "2001-01 28" "2001-02 31" "2001-03 200" "2001-04 20"; do set -- $a
  python -c "import zipfile,os,sys,time
z=zipfile.ZipFile(sys.argv[1],'w'); z.writestr('x.log','x'); z.close()
t=time.time()-int(sys.argv[2])*86400; os.utime(sys.argv[1],(t,t))" "_rot_logs/logs_$1.zip" "$2"; done
MSYS_NO_PATHCONV=1 docker run --rm -v "$REPO:/var/www/html:ro" -v "$ROTATE:/var/www/html/scripts/rotate_logs.php:ro" -v "$PWD/mailtest_rot.ini:/var/www/html/config.ini:ro" \
    -v "$PWD/_rot_logs:/var/www/html/scripts/logs" -v "$PWD/_rot_mail.php:/var/www/html/includes/mail_utils.php:ro" $RIMG php /var/www/html/scripts/rotate_logs.php >/dev/null 2>&1
check_eq "LR14 archives de la rotation précédente et plus anciennes supprimées, la récente gardée" "2001-04" "$(ls _rot_logs | sed -n 's/^logs_\(2001-..\)\.zip$/\1/p' | tr '\n' ' ' | sed 's/ $//')"
check_eq "LR14b archive du mois dernier (faite aujourd'hui) gardée" "oui" "$([ -f "_rot_logs/logs_$M1.zip" ] && echo oui || echo non)"
check_in "LR14c mail : archives supprimées citées avec la durée de conservation" "Archives supprimées (gardées 30 jours) :" "$(cat _rot_logs/_mail_rot.txt 2>/dev/null)"
rm -rf _rot_logs _rot_hold.php mailtest_rot.ini _rot_mail.php

docker network disconnect "$CNET" simweb-smtp-test >/dev/null 2>&1
rm -rf _mail_logs mailtest_cron.ini mailtest_authko.ini
docker rm -f simweb-smtp-test >/dev/null 2>&1; docker network rm $MNET >/dev/null 2>&1; rm -f mailtest_down.ini mailtest_mailsans.ini mailtest_auto.ini mailtest_mail.ini mailtest_autodown.ini mailtest_maildown.ini mailtest_inconnu.ini

echo "== 23. Mail de réservation en HTML (carte d'embarquement + version texte) =="
# Vraie réservation par la page (TEST01, F-TEST3), mail capté par le faux SMTP dans l'espace réseau du site (localhost:25)
# et écrit dans _mail_resa/dernier.eml, puis décodé par lire_mail.py. Premier mail HTML mis en page (JF, 06/12/2026).
# Nom du pilote piégé (balises, &, guillemets, accent) : échappé dans le HTML, tel quel dans la version texte.
docker rm -f simweb-smtp-resa >/dev/null 2>&1; rm -rf _mail_resa; mkdir -p _mail_resa; chmod 777 _mail_resa 2>/dev/null
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-resa --network container:simweb-web-test \
    -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" -v "$PWD/_mail_resa:/out" python:3.12-alpine python -u /s/fake_smtp.py 25 /out >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-resa python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done
H23_VA=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; echo VA_NAME;')
sq "UPDATE PILOTES SET prenom='<b>Zoé</b>', nom='O\\'Brien & \"Fils\"' WHERE id=$PID"
sq "DELETE FROM RESERVATIONS WHERE pilote_id=$PID OR ligne_id=99301; DELETE FROM LIGNES_REGULIERES WHERE id=99301"
sq "INSERT INTO LIGNES_REGULIERES (id,icao_dep,icao_arr) VALUES (99301,'ZTSA','ZTSB')"
# Mail au pilote coupé (case de « Mon Compte ») : dernier.eml est alors le mail admin ; le mail pilote est en section 25
sq "UPDATE PILOTES SET mails_actifs=0 WHERE id=$PID"
sq "UPDATE FLOTTE SET actif=1, status=0, controle_a_faire=0, reservee=0 WHERE immat='F-TEST3'"
CJ23=$(mktemp)
# Jeton CSRF du formulaire de réservation (lu sur la page, comme le ferait le navigateur) : resa_tok <cookies> <ligne_id>
resa_tok(){ curl -s -b "$1" "$BASE/pages/reserver_ligne.php?ligne_id=$2" | grep -o 'name="csrf_token" value="[0-9a-f]*"' | sed 's/.*value="//; s/"$//'; }
curl -s -c "$CJ23" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
code=$(curl -s -b "$CJ23" -o /dev/null -w '%{http_code}' -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99301" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$(resa_tok "$CJ23" 99301)")
check_eq "H1 réservation par la page : redirection vers la liste" "302" "$code"
check_eq "H1b réservation enregistrée" "reserved" "$(sq "SELECT statut FROM RESERVATIONS WHERE ligne_id=99301 AND pilote_id=$PID")"
EML=_mail_resa/dernier.eml
check_eq "H2 mail reçu par le faux SMTP" "oui" "$([ -s $EML ] && echo oui || echo non)"
lm(){ [ -s $EML ] && python -I lire_mail.py $EML "$1" 2>&1 | tr -d '\r'; }
H_HTML=$(lm html); H_TXT=$(lm texte)
check_eq "H3 mail HTML avec version texte (multipart/alternative)" "multipart/alternative" "$(lm type)"
check_eq "H4 objet en français avec accents" "[SimWeb] Nouvelle réservation : F-TEST3 (ZTSA → ZTSB)" "$(lm sujet)"
check_in "H5 HTML : carte d'embarquement (apostrophe échappée par le gabarit)" "CARTE D&#039;EMBARQUEMENT · RÉSERVATION" "$H_HTML"
check_in "H5b HTML : départ" ">ZTSA</td>" "$H_HTML"
check_in "H5c HTML : arrivée" ">ZTSB</td>" "$H_HTML"
check_in "H5d HTML : indicatif" "TEST01" "$H_HTML"
check_in "H5e HTML : type d'avion" "A320neo" "$H_HTML"
check_in "H5f HTML : numéro de ligne (espace insécable)" "n°&nbsp;99301" "$H_HTML"
check_in "H5g HTML : nom de la compagnie pris dans la config (VA_NAME), en capitales" ">$(printf '%s' "$H23_VA" | tr '[:lower:]' '[:upper:]')</td>" "$H_HTML"
not_in "H5h HTML : « Skywings » plus écrit en dur quand la config dit autre chose" "site Skywings ·" "$H_HTML"
check_in "H6 HTML : nom du pilote échappé" "&lt;b&gt;Zoé&lt;/b&gt; O&#039;Brien &amp; &quot;Fils&quot;" "$H_HTML"
not_in "H6b HTML : aucune balise venue du nom" "<b>Zoé" "$H_HTML"
check_in "H7 texte : pilote, nom tel quel, id" "Pilote : TEST01, <b>Zoé</b> O'Brien & \"Fils\" (id : $PID)" "$H_TXT"
check_in "H7b texte : ligne" "Ligne : ZTSA → ZTSB (id : 99301)" "$H_TXT"
check_in "H7c texte : appareil et type" "Appareil : F-TEST3 (A320neo)" "$H_TXT"
check_in "H7d texte : date en français" "Réservé le : $(date +%d/%m/%Y) à " "$H_TXT"
check_in "H7f texte : nom de la compagnie (VA_NAME)" "message automatique du site $H23_VA." "$H_TXT"
check_eq "H7e texte sur plusieurs lignes (pas tout sur une ligne)" "oui" "$([ $(printf '%s\n' "$H_TXT" | grep -c .) -ge 6 ] && echo oui || echo non)"
check_in "H8 envoi journalisé comme avant (reservations.log)" "Envoi mail reservation - Pilote: TEST01 - Ligne: ZTSA->ZTSB - Immat: F-TEST3" "$(tail -n 20 ../scripts/logs/reservations.log 2>/dev/null)"
not_in "H8b aucune erreur de mail journalisée" "Erreur mail reservation" "$(tail -n 20 ../scripts/logs/reservations.log 2>/dev/null)"
# Testeur (06/12/2026) : pilote sans prénom ni nom (champs vides) : pas de parenthèses vides, mail envoyé quand même
sq "DELETE FROM RESERVATIONS WHERE ligne_id=99301; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'; UPDATE PILOTES SET prenom='', nom='' WHERE id=$PID"
rm -f $EML
code=$(curl -s -b "$CJ23" -o /dev/null -w '%{http_code}' -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99301" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$(resa_tok "$CJ23" 99301)")
check_eq "H9 pilote sans nom : réservation par la page" "302" "$code"
H9_TXT=$(lm texte)
check_in "H9b texte sans nom : pas de parenthèses vides" "Pilote : TEST01 (id : $PID)" "$H9_TXT"
not_in "H9c texte sans nom : pas de ()" "()" "$H9_TXT"
check_eq "H9d mail HTML reçu" "multipart/alternative" "$(lm type)"
# Testeur : les autres mails HTML du site (sans altBody) gardent la version texte d'avant (une ligne, sans balises) ; texte brut inchangé
rm -f $EML
MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/mail_utils.php"; $r = sendSummaryMail("Test legacy", "<p>Bonjour</p>

<p>Monde   entier</p>"); echo $r === true ? "ok" : "ko";' >/dev/null 2>&1
check_eq "H10 autre mail HTML : multipart/alternative" "multipart/alternative" "$(lm type)"
check_eq "H10b autre mail HTML : texte d'avant (balises retirées, espaces fusionnés)" "Bonjour Monde entier" "$(lm texte | tr -d '
')"
rm -f $EML
MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/mail_utils.php"; sendSummaryMail("Test brut", "Ligne 1
Ligne 2");' >/dev/null 2>&1
check_eq "H10c mail texte brut : text/plain" "text/plain" "$(lm type)"
# Testeur (06/12/2026, 2e passage) : nom au UTF-8 invalide (octet isolé) : ENT_SUBSTITUTE remplace l'octet, la valeur n'est pas avalée
H11=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/mail_utils.php"; $r = mailReservationContenu(["callsign"=>"TEST01","pilote_id"=>1,"pilote_nom"=>"Jos\xe9 Martin","icao_dep"=>"ZTSA","icao_arr"=>"ZTSB","ligne_id"=>1,"immat"=>"F-TEST3","type_avion"=>"","date"=>time()]); echo $r["html"];' 2>&1)
check_in "H11 nom en UTF-8 invalide : valeur gardée (octet remplacé, pas de champ vide)" "Jos" "$H11"
check_in "H11b nom en UTF-8 invalide : Martin présent" "Martin" "$H11"
sq "DELETE FROM RESERVATIONS WHERE ligne_id=99301; DELETE FROM LIGNES_REGULIERES WHERE id=99301; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'"
sq "UPDATE PILOTES SET prenom='Jean', nom='Test', mails_actifs=1 WHERE id=$PID"
rm -f "$CJ23"; docker rm -f simweb-smtp-resa >/dev/null 2>&1; rm -rf _mail_resa

echo "== 24. Page de réservation : jeton CSRF (formulaire du site seulement) =="
# Accord de JF le 06/12/2026. Avant : un formulaire posté depuis un autre site réservait au nom du pilote connecté.
# Parcours vérifiés : réservation normale, jeton absent ou faux, déconnexion puis reconnexion (jeton de session perdu).
sq "DELETE FROM RESERVATIONS WHERE pilote_id=$PID OR ligne_id=99302; DELETE FROM LIGNES_REGULIERES WHERE id=99302"
sq "INSERT INTO LIGNES_REGULIERES (id,icao_dep,icao_arr) VALUES (99302,'ZTSC','ZTSD')"
sq "UPDATE FLOTTE SET actif=1, status=0, controle_a_faire=0, reservee=0 WHERE immat='F-TEST3'"
docker rm -f simweb-smtp-resa >/dev/null 2>&1
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-resa --network container:simweb-web-test     -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" python:3.12-alpine python -u /s/fake_smtp.py 25 >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-resa python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done
CJ24=$(mktemp)
curl -s -c "$CJ24" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
nres(){ sq "SELECT COUNT(*) FROM RESERVATIONS WHERE ligne_id=99302 AND pilote_id=$PID AND statut='reserved'"; }
T24=$(resa_tok "$CJ24" 99302)
check_eq "K1 la page porte un jeton (64 caractères hexadécimaux)" "64" "${#T24}"
r=$(curl -s -b "$CJ24" -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302" --data-urlencode "immat=F-TEST3")
check_eq "K2 sans jeton : aucune réservation" "0" "$(nres)"
check_in "K2b sans jeton : message affiché au pilote" "le formulaire a expiré ou ne vient pas de ce site" "$r"
check_eq "K2c sans jeton : l'avion reste libre" "0" "$(sq "SELECT reservee FROM FLOTTE WHERE immat='F-TEST3'")"
r=$(curl -s -b "$CJ24" -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$(printf '%064d' 0)")
check_eq "K3 jeton faux : aucune réservation" "0" "$(nres)"
check_in "K3b refus journalisé (reservations.log)" "Reservation refusee (jeton CSRF absent ou invalide) - pilote_id: $PID - ligne_id: 99302" "$(tail -n 5 ../scripts/logs/reservations.log 2>/dev/null)"
# déconnexion puis reconnexion : l'ancien jeton (formulaire resté ouvert) est refusé, le nouveau passe
curl -s -b "$CJ24" -c "$CJ24" -o /dev/null "$BASE/logout.php"
curl -s -c "$CJ24" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
curl -s -b "$CJ24" -o /dev/null -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$T24"
check_eq "K4 ancien jeton après déconnexion : refusé" "0" "$(nres)"
code=$(curl -s -b "$CJ24" -o /dev/null -w '%{http_code}' -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$(resa_tok "$CJ24" 99302)")
check_eq "K5 jeton de la page : réservation acceptée (redirection)" "302" "$code"
check_eq "K5b réservation enregistrée" "1" "$(nres)"
check_eq "K5c avion marqué réservé" "1" "$(sq "SELECT reservee FROM FLOTTE WHERE immat='F-TEST3'")"
# Testeur (06/12/2026) : parcours qui pourraient faire perdre ou changer le jeton en usage normal
reset24(){ sq "DELETE FROM RESERVATIONS WHERE ligne_id=99302 AND pilote_id=$PID; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'"; }
post24(){ curl -s -b "$1" -c "$1" -o /dev/null -w '%{http_code}' -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302$3" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$2"; }
reset24
# K6 : changement de langue (?lang=) pendant la navigation : même jeton, message d'erreur dans la langue choisie
T6=$(resa_tok "$CJ24" 99302)
check_eq "K6 jeton identique à chaque affichage de la page (2 onglets)" "$T6" "$(resa_tok "$CJ24" 99302)"
curl -s -b "$CJ24" -c "$CJ24" -o /dev/null "$BASE/pages/reserver_ligne.php?ligne_id=99302&lang=en"
check_eq "K6b jeton identique après passage en anglais" "$T6" "$(resa_tok "$CJ24" 99302)"
r=$(curl -s -b "$CJ24" -c "$CJ24" -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302&lang=en" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=bad")
check_in "K6c jeton faux en anglais : message anglais" "did not come from this site" "$r"
check_in "K6d jeton faux : le formulaire est réaffiché avec un jeton valable" "value=\"$T6\"" "$r"
not_in "K6e jeton faux : aucune alerte PHP dans la page" "Warning:" "$r"
r=$(curl -s -b "$CJ24" -c "$CJ24" -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302&lang=es" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token[]=x")
check_eq "K6f jeton en tableau : aucune réservation" "0" "$(nres)"
check_in "K6g jeton en tableau : message espagnol" "no procede de este sitio" "$r"
not_in "K6h jeton en tableau : aucune alerte PHP dans la page" "Warning" "$r"
curl -s -b "$CJ24" -c "$CJ24" -o /dev/null "$BASE/pages/reserver_ligne.php?ligne_id=99302&lang=fr"
check_eq "K6i réservation avec le jeton lu avant les changements de langue" "302" "$(post24 "$CJ24" "$T6" "&lang=fr")"
check_eq "K6j réservation enregistrée" "1" "$(nres)"
# K7 : le même pilote réserve, annule (réservation annulée), puis réserve à nouveau avec le même formulaire (jeton non à usage unique)
sq "UPDATE RESERVATIONS SET statut='cancelled' WHERE ligne_id=99302 AND pilote_id=$PID; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'"
check_eq "K7 deuxième réservation avec le même jeton" "302" "$(post24 "$CJ24" "$T6" "")"
check_eq "K7b réservation enregistrée" "1" "$(nres)"
reset24
# K8 : connexion depuis SimAddon dans le même navigateur (login avec jeton SimAddon, ID de session régénéré) pendant que le formulaire est ouvert
T8=$(resa_tok "$CJ24" 99302)
curl -s -b "$CJ24" -c "$CJ24" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw" --data-urlencode "token=tst-csrf-k8" --data-urlencode "redirect=http://127.0.0.1:54321/simaddon-callback/"
check_eq "K8 jeton conservé après une connexion SimAddon dans le navigateur" "$T8" "$(resa_tok "$CJ24" 99302)"
check_eq "K8b formulaire ouvert avant la connexion SimAddon : réservation acceptée" "302" "$(post24 "$CJ24" "$T8" "")"
reset24
# K9 : File > Logout de SimAddon (autre pot à cookies, User-Agent SimAddon, cookie du jeton seul) : la session du navigateur garde son jeton
T9=$(resa_tok "$CJ24" 99302)
curl -s -o /dev/null -A 'Mozilla/5.0 (Windows NT) SimAddon/1.0' --cookie "simaddon_token=tst-csrf-k8" "$BASE/logout.php"
check_eq "K9 logout SimAddon : jeton du navigateur inchangé" "$T9" "$(resa_tok "$CJ24" 99302)"
check_eq "K9b logout SimAddon : réservation du navigateur acceptée" "302" "$(post24 "$CJ24" "$T9" "")"
reset24
# K10 : session expirée (cookie de session inconnu du serveur) : redirection vers l'accueil, rien de réservé, aucune erreur 500
code=$(curl -s -o /dev/null -w '%{http_code}' -H 'Cookie: PHPSESSID=expiree0123456789abcdef0123456789' -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$T9")
check_eq "K10 session expirée : redirection (302)" "302" "$code"
check_eq "K10b session expirée : aucune réservation" "0" "$(nres)"
# K11 : jeton de la session d'un autre pilote refusé (jeton propre à chaque session)
CJ24b=$(mktemp)
curl -s -c "$CJ24b" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
T11=$(resa_tok "$CJ24b" 99302)
check_eq "K11 deux sessions du même pilote : jetons différents" "1" "$([ "$T11" != "$T9" ] && echo 1 || echo 0)"
check_eq "K11b jeton de l'autre session refusé" "0" "$(post24 "$CJ24b" "$T9" "" >/dev/null; nres)"
rm -f "$CJ24b"
# EV : avion en vol, inactif, en maintenance ou en attente de contrôle (JF, 11/12/2026 ; M-07) : absent de la liste, et refusé
# si son état a changé depuis l'affichage du formulaire. ev24 <colonne> <valeur> <valeur normale> <cas> <message>
ev24(){ reset24; sq "UPDATE FLOTTE SET actif=1, status=0, controle_a_faire=0, en_vol=0 WHERE immat='F-TEST3'"
  TEV=$(resa_tok "$CJ24" 99302); sq "UPDATE FLOTTE SET $1=$2 WHERE immat='F-TEST3'"
  not_in "$4 $1=$2 : avion absent de la liste" 'value="F-TEST3"' "$(curl -s -b "$CJ24" "$BASE/pages/reserver_ligne.php?ligne_id=99302")"
  r=$(curl -s -b "$CJ24" -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99302" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$TEV")
  check_eq "$4b $1=$2 : aucune réservation, avion non marqué réservé" "0 0" "$(nres) $(sq "SELECT COALESCE(reservee,0) FROM FLOTTE WHERE immat='F-TEST3'")"
  check_in "$4c $1=$2 : message affiché" "$5" "$r"
  sq "UPDATE FLOTTE SET $1=$3 WHERE immat='F-TEST3'"; }
curl -s -b "$CJ24" -c "$CJ24" -o /dev/null "$BASE/pages/reserver_ligne.php?ligne_id=99302&lang=fr"
ev24 en_vol 1 0 EV1 "Appareil en vol : réservez-le après son arrivée."
ev24 status 1 0 EV2 "Appareil indisponible (maintenance, contrôle à faire ou retiré de la flotte)."
ev24 controle_a_faire 1 0 EV3 "Appareil indisponible (maintenance, contrôle à faire ou retiré de la flotte)."
ev24 actif 0 1 EV4 "Appareil indisponible (maintenance, contrôle à faire ou retiré de la flotte)."
reset24
check_in "EV5 avion redevenu disponible : de nouveau dans la liste" 'value="F-TEST3"' "$(curl -s -b "$CJ24" "$BASE/pages/reserver_ligne.php?ligne_id=99302")"
check_eq "EV5b et réservable" "302 1" "$(post24 "$CJ24" "$(resa_tok "$CJ24" 99302)" "") $(nres)"
reset24
sq "DELETE FROM simaddon_tokens WHERE token='tst-csrf-k8'"
sq "DELETE FROM RESERVATIONS WHERE ligne_id=99302; DELETE FROM LIGNES_REGULIERES WHERE id=99302; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'"
rm -f "$CJ24"; docker rm -f simweb-smtp-resa >/dev/null 2>&1

echo "== 25. Langue du pilote, mail au pilote à la réservation, case « Mon Compte » (lot 2, 06/12/2026) =="
# Décisions de JF du 06/12 : langue des mails stockée (PILOTES.langue, migration 015), mail au pilote à la réservation
# dans sa langue, désabonnement par une case de « Mon Compte » seulement (pas de lien dans les mails).
VA25=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; echo VA_NAME;')
docker rm -f simweb-smtp-resa >/dev/null 2>&1; rm -rf _mail_resa; mkdir -p _mail_resa; chmod 777 _mail_resa 2>/dev/null
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-resa --network container:simweb-web-test \
    -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" -v "$PWD/_mail_resa:/out" python:3.12-alpine python -u /s/fake_smtp.py 25 /out >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-resa python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done
PEML=_mail_resa/rcpt_test.eml
pm(){ [ -s $PEML ] && python -I lire_mail.py $PEML "$1" 2>&1 | tr -d '\r'; }
langue(){ sq "SELECT langue FROM PILOTES WHERE id=$PID"; }
sq "DELETE FROM RESERVATIONS WHERE pilote_id=$PID OR ligne_id=99303; DELETE FROM LIGNES_REGULIERES WHERE id=99303"
sq "INSERT INTO LIGNES_REGULIERES (id,icao_dep,icao_arr) VALUES (99303,'ZTSE','ZTSF')"
sq "UPDATE PILOTES SET langue='fr', mails_actifs=1, email='test@localhost.local' WHERE id=$PID"
check_eq "PL1 migration 015 : pilote existant en français, mails actifs" "fr-1" "$(sq "SELECT CONCAT(langue,'-',mails_actifs) FROM PILOTES WHERE id=$PID")"
# langue : enregistrée quand le pilote connecté change de langue, reprise à la connexion suivante
CJ25=$(mktemp)
curl -s -c "$CJ25" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
check_eq "PL2 connexion sans choix de langue : langue enregistrée inchangée" "fr" "$(langue)"
curl -s -b "$CJ25" -c "$CJ25" -o /dev/null "$BASE/pages/mon_compte.php?lang=en"
check_eq "PL3 le pilote passe le site en anglais : langue enregistrée" "en" "$(langue)"
curl -s -b "$CJ25" -o /dev/null "$BASE/logout.php"; rm -f "$CJ25"; CJ25=$(mktemp)
curl -s -c "$CJ25" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
check_in "PL4 nouvelle connexion : le site reprend l'anglais enregistré" "My Account" "$(curl -s -b "$CJ25" "$BASE/pages/mon_compte.php")"
rm -f "$CJ25"; CJ25=$(mktemp)
curl -s -c "$CJ25" -o /dev/null "$BASE/index.php?lang=es"
curl -s -b "$CJ25" -c "$CJ25" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
check_eq "PL5 langue choisie avant la connexion : enregistrée à la connexion" "es" "$(langue)"
# mail au pilote à la réservation, dans sa langue
resa25(){ sq "DELETE FROM RESERVATIONS WHERE ligne_id=99303; UPDATE FLOTTE SET actif=1, status=0, controle_a_faire=0, reservee=0 WHERE immat='F-TEST3'"
  rm -f _mail_resa/*.eml
  curl -s -b "$CJ25" -o /dev/null -w '%{http_code}' -X POST "$BASE/pages/reserver_ligne.php?ligne_id=99303" --data-urlencode "immat=F-TEST3" --data-urlencode "csrf_token=$(resa_tok "$CJ25" 99303)"; }
sq "UPDATE PILOTES SET langue='en', prenom='<b>Zoé</b>' WHERE id=$PID"
check_eq "PL6 réservation (pilote en anglais) acceptée" "302" "$(resa25)"
P_HTML=$(pm html); P_TXT=$(pm texte)
check_eq "PL7 mail reçu par le pilote, HTML + texte" "multipart/alternative" "$(pm type)"
check_eq "PL7b objet en anglais" "$VA25 · Reservation confirmed: ZTSE → ZTSF" "$(pm sujet)"
check_in "PL7c carte d'embarquement en anglais" "BOARDING PASS" "$P_HTML"
check_in "PL7d document déclaré en anglais" '<html lang="en">' "$P_HTML"
check_in "PL7e salutation avec le prénom échappé" "Hello &lt;b&gt;Zoé&lt;/b&gt;," "$P_HTML"
not_in "PL7f aucune balise venue du prénom" "<b>Zoé" "$P_HTML"
check_in "PL7g trajet" ">ZTSE</td>" "$P_HTML"
check_in "PL7h type d'avion" "A320neo" "$P_HTML"
check_in "PL7i rappel : la case de « My Account » coupe ces mails" "You can turn these emails off in “My Account” on the website." "$P_HTML"
not_in "PL7j aucun lien dans le mail (décision de JF)" "<a " "$P_HTML"
not_in "PL7k pas de texte français dans le mail anglais" "Réservation" "$P_HTML$P_TXT"
check_in "PL7l version texte : pilote" "Pilot: TEST01" "$P_TXT"
check_in "PL7m version texte : ligne (numéro traduit)" "Route: ZTSE → ZTSF (No. 99303)" "$P_TXT"
not_in "PL7m2 pas de « n° » français dans le mail anglais" "n°" "$P_HTML$P_TXT"
check_in "PL7n version texte : délai d'expiration" "If the flight has not started within" "$P_TXT"
check_eq "PL8 le mail admin part toujours (2 destinataires)" "2" "$(ls _mail_resa/rcpt_*.eml 2>/dev/null | wc -l | tr -d ' ')"
check_in "PL8b mail pilote journalisé" "SUCCESS: Mail pilote envoye - pilote_id: $PID - langue: en" "$(tail -n 30 ../scripts/logs/reservations.log)"
sq "UPDATE PILOTES SET langue='es' WHERE id=$PID"
resa25 >/dev/null
check_in "PL9 pilote en espagnol : carte en espagnol" "TARJETA DE EMBARQUE" "$(pm html)"
check_eq "PL9b objet en espagnol" "$VA25 · Reserva confirmada: ZTSE → ZTSF" "$(pm sujet)"
# case de « Mon Compte » : coupe le mail pilote, pas le mail admin
sq "UPDATE PILOTES SET langue='fr', prenom='Jean' WHERE id=$PID"
check_in "PL10 « Mon Compte » : case cochée par défaut" 'name="mails_actifs" value="1" checked' "$(curl -s -b "$CJ25" "$BASE/pages/mon_compte.php")"
# Jeton CSRF de « Mon Compte » (case mails, annulation) : compte_tok <cookies>
compte_tok(){ curl -s -b "$1" "$BASE/pages/mon_compte.php" | grep -o 'name="csrf_token" value="[0-9a-f]*"' | head -1 | sed 's/.*value="//; s/"$//'; }
r=$(curl -s -b "$CJ25" -X POST "$BASE/pages/mon_compte.php" --data-urlencode "mails_pref=1")
check_eq "PL11a case décochée sans jeton : refusée, mails toujours actifs" "1" "$(sq "SELECT mails_actifs FROM PILOTES WHERE id=$PID")"
check_eq "PL11a2 sans jeton : message au pilote (FR, EN ou ES)" "1" "$(printf '%s' "$r" | grep -cE 'formulaire a expiré|form has expired|formulario ha caducado')"
r=$(curl -s -b "$CJ25" -X POST "$BASE/pages/mon_compte.php" --data-urlencode "mails_pref=1" --data-urlencode "csrf_token[]=x")
check_eq "PL11a3 jeton en tableau : refusé sans alerte PHP" "1-0" "$(sq "SELECT mails_actifs FROM PILOTES WHERE id=$PID")-$(printf '%s' "$r" | grep -c 'Warning')"
r=$(curl -s -b "$CJ25" -X POST "$BASE/pages/mon_compte.php" --data-urlencode "mails_pref=1" --data-urlencode "csrf_token=$(compte_tok "$CJ25")")
check_eq "PL11 case décochée : mails coupés en base" "0" "$(sq "SELECT mails_actifs FROM PILOTES WHERE id=$PID")"
not_in "PL11b case affichée décochée" 'name="mails_actifs" value="1" checked' "$r"
resa25 >/dev/null
check_eq "PL12 mails coupés : aucun mail au pilote" "non" "$([ -s $PEML ] && echo oui || echo non)"
check_eq "PL12b mails coupés : le mail admin part quand même" "oui" "$([ -s _mail_resa/dernier.eml ] && echo oui || echo non)"
check_in "PL12c choix journalisé" "Mail pilote non envoye (desabonne) - pilote_id: $PID" "$(tail -n 30 ../scripts/logs/reservations.log)"
curl -s -b "$CJ25" -o /dev/null -X POST "$BASE/pages/mon_compte.php" --data-urlencode "mails_pref=1" --data-urlencode "mails_actifs=1" --data-urlencode "csrf_token=$(compte_tok "$CJ25")"
# annulation de réservation dans « Mon Compte » : protégée par le même jeton (lot 2, 06/12/2026)
sq "DELETE FROM RESERVATIONS WHERE ligne_id=99303; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'"
resa25 >/dev/null
RID25=$(sq "SELECT id FROM RESERVATIONS WHERE ligne_id=99303 AND statut='reserved'")
curl -s -b "$CJ25" -o /dev/null -X POST "$BASE/pages/mon_compte.php" --data-urlencode "cancel_reservation_id=$RID25"
check_eq "PL13b annulation sans jeton : réservation intacte" "reserved" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID25")"
check_in "PL13c le bouton d'annulation porte le jeton" 'name="csrf_token"' "$(curl -s -b "$CJ25" "$BASE/pages/mon_compte.php" | grep -A1 'form-cancel-reservation')"
curl -s -b "$CJ25" -o /dev/null -X POST "$BASE/pages/mon_compte.php" --data-urlencode "cancel_reservation_id=$RID25" --data-urlencode "csrf_token=$(compte_tok "$CJ25")"
check_eq "PL13d annulation avec le jeton de la page : réservation annulée" "cancelled" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID25")"
check_eq "PL13e annulation : l'avion est libéré" "0" "$(sq "SELECT reservee FROM FLOTTE WHERE immat='F-TEST3'")"
check_eq "PL13 case recochée : mails actifs" "1" "$(sq "SELECT mails_actifs FROM PILOTES WHERE id=$PID")"
# (testeur, 06/12/2026, 2e passage) « Mon Compte » : la page chargée AVANT une autre action du pilote garde un jeton valable
# PL22 : page ouverte, le pilote change son mot de passe (session_regenerate_id) puis annule avec le formulaire déjà affiché
resa25 >/dev/null
RID22=$(sq "SELECT id FROM RESERVATIONS WHERE ligne_id=99303 AND statut='reserved'")
T22=$(compte_tok "$CJ25")
HASH22=$(sq "SELECT password FROM PILOTES WHERE id=$PID")
check_eq "PL22 jeton lu sur la page" "1" "$([ -n "$T22" ] && echo 1 || echo 0)"
r=$(curl -s -b "$CJ25" -c "$CJ25" -X POST "$BASE/pages/mon_compte.php?lang=fr" --data-urlencode "old_password=testpw" --data-urlencode "new_password=tmppw12345" --data-urlencode "new_password_confirm=tmppw12345" --data-urlencode "csrf_token=$T22")
check_in "PL22b changement de mot de passe accepté avec le jeton de la page" "Mot de passe modifié avec succès." "$r"
curl -s -b "$CJ25" -c "$CJ25" -o /dev/null -X POST "$BASE/pages/mon_compte.php" --data-urlencode "cancel_reservation_id=$RID22" --data-urlencode "csrf_token=$T22"
check_eq "PL22c annulation avec la page ouverte avant le changement de mot de passe" "cancelled" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID22")"
sq "UPDATE PILOTES SET password='$HASH22' WHERE id=$PID"
check_eq "PL22d mot de passe d'origine remis (connexion avec testpw)" "$BASE/index.php" "$(curl -s -o /dev/null -w '%{redirect_url}' -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw")"
# PL23 : page ouverte, connexion SimAddon dans le même navigateur (même session), puis annulation avec l'ancien formulaire
resa25 >/dev/null
RID23=$(sq "SELECT id FROM RESERVATIONS WHERE ligne_id=99303 AND statut='reserved'")
T23=$(compte_tok "$CJ25")
sq "DELETE FROM simaddon_tokens WHERE token='tst-cpt-23'"
curl -s -b "$CJ25" -c "$CJ25" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw" --data-urlencode "token=tst-cpt-23" --data-urlencode "redirect=http://127.0.0.1:54321/simaddon-callback/"
curl -s -b "$CJ25" -c "$CJ25" -o /dev/null -X POST "$BASE/pages/mon_compte.php" --data-urlencode "cancel_reservation_id=$RID23" --data-urlencode "csrf_token=$T23"
check_eq "PL23 annulation après une connexion SimAddon dans le même navigateur" "cancelled" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID23")"
# PL24 : déconnexion puis nouvelle connexion : l'ancien formulaire est refusé avec un message, la réservation reste, le nouveau formulaire marche
resa25 >/dev/null
RID24=$(sq "SELECT id FROM RESERVATIONS WHERE ligne_id=99303 AND statut='reserved'")
T24=$(compte_tok "$CJ25")
curl -s -b "$CJ25" -o /dev/null "$BASE/logout.php"; rm -f "$CJ25"; CJ25=$(mktemp)
curl -s -c "$CJ25" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
r=$(curl -s -b "$CJ25" -c "$CJ25" -X POST "$BASE/pages/mon_compte.php?lang=fr" --data-urlencode "cancel_reservation_id=$RID24" --data-urlencode "csrf_token=$T24")
check_eq "PL24 ancien formulaire après reconnexion : réservation intacte" "reserved" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID24")"
check_in "PL24b ... avec le message d'expiration, sans erreur" "formulaire a expiré" "$r"
check_in "PL24c ... et la réservation reste affichée avec un nouveau bouton" "cancel_reservation_id" "$r"
curl -s -b "$CJ25" -c "$CJ25" -o /dev/null -X POST "$BASE/pages/mon_compte.php" --data-urlencode "cancel_reservation_id=$RID24" --data-urlencode "csrf_token=$(compte_tok "$CJ25")"
check_eq "PL24d nouveau formulaire : annulation acceptée" "cancelled" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID24")"
# PL25 : jeton valable mais réservation d'un autre pilote : toujours refusée (le jeton ne remplace pas le contrôle du propriétaire)
sq "DELETE FROM RESERVATIONS WHERE ligne_id=99303; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'"
resa25 >/dev/null
RID25b=$(sq "SELECT id FROM RESERVATIONS WHERE ligne_id=99303 AND statut='reserved'")
sq "UPDATE RESERVATIONS SET pilote_id=pilote_id+1000000 WHERE id=$RID25b"
curl -s -b "$CJ25" -c "$CJ25" -o /dev/null -X POST "$BASE/pages/mon_compte.php" --data-urlencode "cancel_reservation_id=$RID25b" --data-urlencode "csrf_token=$(compte_tok "$CJ25")"
check_eq "PL25 réservation d'un autre pilote : intacte malgré un jeton valable" "reserved" "$(sq "SELECT statut FROM RESERVATIONS WHERE id=$RID25b")"
sq "DELETE FROM RESERVATIONS WHERE ligne_id=99303; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'; DELETE FROM simaddon_tokens WHERE token='tst-cpt-23'"
# (testeur, 06/12/2026) enchaînements réels non couverts plus haut
# PL17 : langue enregistrée inconnue (valeur écrite à la main) : le mail part en français, pas de page blanche
sq "UPDATE PILOTES SET langue='de' WHERE id=$PID"
check_eq "PL17 langue inconnue en base : réservation acceptée" "302" "$(resa25)"
check_eq "PL17b langue inconnue : mail pilote en français" "$VA25 · Réservation confirmée : ZTSE → ZTSF" "$(pm sujet)"
# PL18 : adresse du pilote invalide : réservation et mail admin intacts, mail pilote tracé comme non envoyé
sq "UPDATE PILOTES SET langue='fr', email='pas-un-mail' WHERE id=$PID"
check_eq "PL18 adresse invalide : réservation acceptée" "302" "$(resa25)"
check_eq "PL18b adresse invalide : aucun mail pilote" "non" "$([ -s $PEML ] && echo oui || echo non)"
check_eq "PL18c adresse invalide : le mail admin part" "oui" "$([ -s _mail_resa/dernier.eml ] && echo oui || echo non)"
check_in "PL18d adresse invalide : tracé" "Mail pilote non envoye (adresse invalide) - pilote_id: $PID" "$(tail -n 30 ../scripts/logs/reservations.log)"
sq "UPDATE PILOTES SET email='test@localhost.local' WHERE id=$PID"
# PL19 : le pilote change la langue avec le sélecteur du site (GET ?lang=), puis réserve : le mail suit sa nouvelle langue
curl -s -b "$CJ25" -c "$CJ25" -o /dev/null "$BASE/pages/lignes_regulieres.php?lang=en"
check_eq "PL19 sélecteur de langue sur une page : langue enregistrée" "en" "$(langue)"
check_eq "PL19b réservation juste après : acceptée" "302" "$(resa25)"
check_eq "PL19c le mail suit la langue choisie à l'instant" "$VA25 · Reservation confirmed: ZTSE → ZTSF" "$(pm sujet)"
# PL20 : connexion depuis SimAddon (jeton), page de connexion ouverte d'abord comme le fait le navigateur ; langue enregistrée reprise
sq "DELETE FROM simaddon_tokens WHERE token='tst-lang-1'"
sq "UPDATE PILOTES SET langue='es' WHERE id=$PID"
CJ25S=$(mktemp)
curl -s -b "$CJ25S" -c "$CJ25S" -o /dev/null "$BASE/login.php?token=tst-lang-1&redirect=http://127.0.0.1:54321/simaddon-callback/"
LOC25=$(curl -s -b "$CJ25S" -c "$CJ25S" -o /dev/null -w '%{redirect_url}' -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw" --data-urlencode "token=tst-lang-1" --data-urlencode "redirect=http://127.0.0.1:54321/simaddon-callback/")
check_in "PL20 connexion SimAddon : retour vers SimAddon inchangé" "127.0.0.1:54321/simaddon-callback/" "$LOC25"
check_eq "PL20b connexion SimAddon : jeton valide" "200" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/api_check_session.php?token=tst-lang-1")"
check_in "PL20c connexion SimAddon : le site reprend l'espagnol enregistré" "Mi Cuenta" "$(curl -s -b "$CJ25S" "$BASE/pages/mon_compte.php")"
check_eq "PL20d connexion SimAddon : langue enregistrée intacte" "es" "$(langue)"
sq "DELETE FROM simaddon_tokens WHERE token='tst-lang-1'"; rm -f "$CJ25S"
# PL21 : « Mon Compte » dans les trois langues, sans clé de traduction brute ni avertissement PHP
for l in fr en es; do
  MC=$(curl -s -b "$CJ25" -c "$CJ25" "$BASE/pages/mon_compte.php?lang=$l")
  not_in "PL21 Mon Compte ($l) : aucune clé account_mails_ brute" "account_mails_" "$MC"
  not_in "PL21b Mon Compte ($l) : aucun avertissement PHP" "Warning:" "$MC"
done
sq "UPDATE PILOTES SET langue='fr' WHERE id=$PID"
# code livré avant la migration (colonnes absentes) : réservation et mail admin intacts, mail pilote seulement tracé
# (ALGORITHM=COPY : voir la section 28, « Row size too large » après plusieurs batteries)
sq "ALTER TABLE PILOTES DROP COLUMN mails_actifs, DROP COLUMN langue, ALGORITHM=COPY"
check_eq "PL14 sans la migration : réservation acceptée" "302" "$(resa25)"
check_eq "PL14b sans la migration : mail admin parti" "oui" "$([ -s _mail_resa/dernier.eml ] && echo oui || echo non)"
check_in "PL14c sans la migration : erreur du mail pilote tracée" "EXCEPTION: Erreur mail pilote" "$(tail -n 30 ../scripts/logs/reservations.log)"
check_eq "PL14d sans la migration : « Mon Compte » s'affiche sans la case" "200-0" "$(curl -s -b "$CJ25" -o /tmp/_mc25.html -w '%{http_code}' "$BASE/pages/mon_compte.php")-$(grep -c 'mails_actifs' /tmp/_mc25.html)"
curl -s -c "$CJ25" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
check_eq "PL14e sans la migration : connexion possible" "200" "$(curl -s -b "$CJ25" -o /dev/null -w '%{http_code}' "$BASE/pages/mon_compte.php?lang=en")"
docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database < ../install/sql_database/migrations/015_pilotes_langue_mails.sql
check_eq "PL15 migration rejouée sur la base sans colonnes" "fr-1" "$(sq "SELECT CONCAT(langue,'-',mails_actifs) FROM PILOTES WHERE id=$PID")"
# rollback écrit dans la migration, sur une copie de la table
sq "DROP TABLE IF EXISTS _m15_PILOTES; CREATE TABLE _m15_PILOTES AS SELECT id, callsign FROM PILOTES"
sed 's/`PILOTES`/`_m15_PILOTES`/' ../install/sql_database/migrations/015_pilotes_langue_mails.sql | docker exec -i simweb-db-test mariadb -uroot -prootpw VA_Database
check_eq "PL16 migration sur une copie : valeurs par défaut pour toutes les lignes" "0" "$(sq "SELECT COUNT(*) FROM _m15_PILOTES WHERE langue<>'fr' OR mails_actifs<>1")"
RB=$(grep -o 'ALTER TABLE `PILOTES` DROP COLUMN.*;' ../install/sql_database/migrations/015_pilotes_langue_mails.sql | sed 's/`PILOTES`/`_m15_PILOTES`/')
sq "$RB"
check_eq "PL16b rollback de la migration : colonnes retirées" "0" "$(sq "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='VA_Database' AND TABLE_NAME='_m15_PILOTES' AND COLUMN_NAME IN ('langue','mails_actifs')")"
sq "DROP TABLE IF EXISTS _m15_PILOTES"
sq "DELETE FROM RESERVATIONS WHERE ligne_id=99303; DELETE FROM LIGNES_REGULIERES WHERE id=99303; UPDATE FLOTTE SET reservee=0 WHERE immat='F-TEST3'"
sq "UPDATE PILOTES SET prenom='Jean', nom='Test', langue='fr', mails_actifs=1 WHERE id=$PID"
rm -f "$CJ25" /tmp/_mc25.html; docker rm -f simweb-smtp-resa >/dev/null 2>&1; rm -rf _mail_resa

echo "== 26. Adresses mail exposées sur le site (06/12/2026) =="
MEL26=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; echo VA_CONTACT_EMAIL;')
check_eq "AD0 adresse de contact de test lue" "oui" "$([ -n "$MEL26" ] && echo oui || echo non)"
# « À propos » est publique : aucune adresse (ni l'adresse de contact, ni admin@ supprimée), renvoi vers la page Contact
for L in fr en es; do
  r=$(curl -s "$BASE/pages/about.php?lang=$L")
  not_in "AD1 À propos ($L) : pas de lien mailto" "mailto:" "$r"
  not_in "AD1b À propos ($L) : pas d'adresse de contact" "$MEL26" "$r"
  not_in "AD1c À propos ($L) : pas d'adresse admin@" "admin@" "$r"
  check_in "AD1d À propos ($L) : lien vers la page Contact" 'href="/pages/contact.php"' "$r"
done
# documentation des scripts (pilotes connectés) : exemples de logs sans l'adresse de contact
CJ26=$(mktemp)
curl -s -c "$CJ26" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
for D in doc_maintenance doc_paiement_salaires_pilotes doc_promotion_grades_pilotes doc_update_fret doc_importer_vol; do
  r=$(curl -s -b "$CJ26" "$BASE/pages/doc_scripts/$D.php?lang=fr")
  check_in "AD2 $D : page affichée jusqu'au pied" "</footer>" "$r"
  not_in "AD2b $D : pas d'adresse de contact dans l'exemple de log" "$MEL26" "$r"
done
rm -f "$CJ26"

echo "== 28. Mails d'un vol au pilote (enregistré, rejeté), envoyés après la réponse (lot 3, 07/12/2026) =="
# Décisions de JF du 06-07/12 : mail au pilote à chaque vol, vol rejeté avec la raison, pas de mail au pilote pour un doublon,
# mail admin « vol rejeté » en HTML, mails APRÈS la réponse, saisie manuelle limitée à son indicatif sauf admin.
# Section courte (JF, 07/12 : « beaucoup trop long ») : budget 30 s, jamais d'attente des réessais d'un SMTP bloqué.
NB28=$(printf '\302\240')  # espace insécable (UTF-8)
VA28=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; echo VA_NAME;')
smtp28(){ docker rm -f simweb-smtp-vols >/dev/null 2>&1; rm -rf _mail_vols; mkdir -p _mail_vols; chmod 777 _mail_vols 2>/dev/null
  MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-vols --network container:simweb-web-test \
    -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" -v "$PWD/_mail_vols:/out" python:3.12-alpine python -u /s/fake_smtp.py 25 "$@" >/dev/null
  for i in $(seq 1 30); do docker exec simweb-smtp-vols python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done; }
# relance de la section moins de 40 s après la précédente : les réessais de son SMTP bloqué (30 s au plus) arriveraient ici
[ -f _fin28 ] && { d=$(( $(date +%s) - $(cat _fin28) )); [ "$d" -ge 0 ] && [ "$d" -lt 40 ] && sleep $((40 - d)); }
smtp28 /out
L28=../scripts/logs/importer_vol_direct.log; LM28=../scripts/logs/importer_vol_manual.log
# attendre_log <fichier> <texte> : trace écrite depuis la dernière requête (marque dans un fichier : $(...) est un sous-shell), 10 s au plus
marque(){ wc -l < "$1" > _mk28 2>/dev/null || echo 0 > _mk28; }
attendre_log(){ local mk; mk=$(cat _mk28 2>/dev/null || echo 0); for i in $(seq 1 20); do tail -n +$((mk+1)) "$1" 2>/dev/null | grep -qF -- "$2" && return 0; sleep 0.5; done; return 1; }
ml(){ [ -s "_mail_vols/rcpt_$1.eml" ] && python -I lire_mail.py "_mail_vols/rcpt_$1.eml" "$2" 2>&1 | tr -d '\r'; }
# Mails de TEST28 seulement : un mail tardif d'une autre section (vols de la section 20, réessayés en arrière-plan ~30 s)
# peut arriver sur ce serveur et faussait VR3, VR4 et VL1 (09/12/2026).
# recus28 : destinataires des mails de TEST28 ; adm28 <partie> : dernier mail admin qui parle de TEST28
recus28(){ local f d; for f in $(ls _mail_vols/tous_*.eml 2>/dev/null); do
  d=${f##*/tous_????_}; d=${d%.eml}; if [ "$d" = pilote28 ] || python -I lire_mail.py "$f" sujet 2>&1 | grep -qF TEST28; then echo "$d"; fi; done; }
adm28(){ local f; for f in $(ls -r _mail_vols/tous_*_admin.eml 2>/dev/null); do
  python -I lire_mail.py "$f" sujet 2>&1 | grep -qF TEST28 && { python -I lire_mail.py "$f" "$1" 2>&1 | tr -d '\r'; return; }; done; }
rapide(){ awk -v t="$1" 'BEGIN{ exit !(t+0 < 5) }' && echo oui || echo "non ($1 s)"; }
# Pilote non admin TEST28 (jeton tok-28), grades de test au-dessus des grades existants
sq "DELETE FROM simaddon_tokens WHERE token='tok-28'; DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=(SELECT id FROM PILOTES WHERE callsign='TEST28'); DELETE FROM VOLS_REJETES WHERE callsign='TEST28'; DELETE FROM PILOTES WHERE callsign='TEST28'; DELETE FROM GRADES WHERE id IN (99281,99282)"
sq "INSERT INTO GRADES (id,nom,niveau,seuil_heures) VALUES (99281,'Junior28',9001,0),(99282,'Confirmé28',9002,50)"
sq "INSERT INTO PILOTES (callsign, grade_id, password, prenom, nom, email, admin, actif, langue, mails_actifs) VALUES ('TEST28',99281,'$HASH','<b>Zoé</b>','Test','pilote28@localhost.local',0,1,'fr',1)"
PID28=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST28'")
sq "INSERT INTO simaddon_tokens (user_id, token, expires_at) VALUES ($PID28,'tok-28',NULL)"
sq "UPDATE FLOTTE SET actif=1, status=0, controle_a_faire=0, reservee=0, en_vol=0 WHERE immat='F-TEST1'"
# vol28 <payload> <note> [options curl] : vol de TEST28 comme SimAddon 6.1.3 ; affiche "code_http durée corps"
vol28(){ local p="$1" n="$2"; shift 2; marque $L28
  curl -s -o _vol28.json -w '%{http_code} %{time_total}' --max-time 12 -X POST "$BASE/api/api_import_vol_direct.php" \
    --data "callsign=TEST28" --data "immatriculation=F-TEST1" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" \
    --data "departure_fuel=1500" --data "arrival_fuel=900" --data "departure_time=10:00" --data "arrival_time=11:00" \
    --data "payload=$p" --data "note_du_vol=$n" --data "mission=Vol%20Libre" --data "session_token=tok-28" "$@"
  printf ' %s' "$(cat _vol28.json 2>/dev/null)"; }

# --- vol enregistré : réponse inchangée, mail au pilote dans sa langue, après la réponse
r=$(vol28 1234 8)
check_eq "VM1 vol accepté : HTTP 200 (SimAddon 6.1.1 à 6.1.3)" "200" "${r%% *}"
check_in "VM1b message de succès inchangé" '"status":"success","message":"Thank you for flying with' "$r"
attendre_log $L28 "SUCCESS: Mail pilote envoye (vol enregistre) - pilote_id: $PID28 - langue: fr"; check_eq "VM2 mail pilote envoyé, tracé" "0" "$?"
H=$(ml pilote28 html)
check_eq "VM2b objet en français" "$VA28 · Vol enregistré : $DEP1 → $ARR1" "$(ml pilote28 sujet)"
check_in "VM2c prénom échappé" "Bonjour &lt;b&gt;Zoé&lt;/b&gt;," "$H"
check_in "VM2d charge au format français" "1${NB28}234${NB28}kg" "$H"
check_in "VM2e barre vers le grade suivant (version texte)" "Grade suivant : Confirmé28 (1 h 00 sur 50 h, encore 49 h 00)." "$(ml pilote28 texte)"
sq "UPDATE PILOTES SET langue='en' WHERE id=$PID28"; rm -f _mail_vols/*.eml
vol28 1300 7 >/dev/null; attendre_log $L28 "SUCCESS: Mail pilote envoye (vol enregistre) - pilote_id: $PID28 - langue: en"
check_eq "VM3 pilote anglais : objet en anglais" "$VA28 · Flight logged: $DEP1 → $ARR1" "$(ml pilote28 sujet)"
sq "UPDATE PILOTES SET langue='fr' WHERE id=$PID28"

# --- vol rejeté : 422 inchangé, raison au pilote, mail admin en HTML
rm -f _mail_vols/*.eml
r=$(vol28 1900 0)
check_in "VR1 vol rejeté : HTTP 422, message inchangé" '422' "${r%% *}"
check_in "VR1b message du rejet inchangé" '"status":"error","message":"Note du vol invalide (0) pour le vol' "$r"
attendre_log $L28 "SUCCESS: Mail pilote envoye (vol rejete) - pilote_id: $PID28"
check_in "VR2 mail pilote : raison telle quelle" "Note du vol invalide (0) pour le vol" "$(ml pilote28 html)"
check_eq "VR3 mail admin en HTML, nouvel objet" "multipart/alternative|[SimWeb] Vol rejeté : TEST28 $DEP1 → $ARR1" "$(adm28 type)|$(adm28 sujet)"
# --- doublon (renvoi après un faux échec) : seul l'admin est prévenu
rm -f _mail_vols/*.eml
r=$(vol28 1234 8)
attendre_log $L28 "Mail pilote non envoye (doublon) - callsign: TEST28"
check_eq "VR4 doublon : pas de mail au pilote, seul l'admin en reçoit un" "admin" "$(recus28 | tr '\n' ' ' | sed 's/ $//')"
# --- limite : plus de 5 rejets dans l'heure, plus aucun mail pour ce pilote (5 rejets posés en base, puis un 6e)
sq "DELETE FROM VOLS_REJETES WHERE callsign='TEST28'; INSERT INTO VOLS_REJETES (acars_id, callsign, date_rejet) VALUES (0,'TEST28',NOW()),(0,'TEST28',NOW()),(0,'TEST28',NOW()),(0,'TEST28',NOW()),(0,'TEST28',NOW())"
rm -f _mail_vols/*.eml
r=$(vol28 3106 0)
attendre_log $L28 "Mails du vol rejete non envoyes (plus de 5 rejets en une heure) - callsign: TEST28"
check_eq "VL1 6e rejet de l'heure : 422 renvoyé, aucun mail, tracé" "422-0-0" "${r%% *}-$?-$(recus28 | wc -l | tr -d ' ')"
sq "DELETE FROM VOLS_REJETES WHERE callsign='TEST28'"

# --- saisie manuelle : un pilote ne saisit que ses propres vols ; un admin, ceux de tous
CJ28=$(mktemp); CJ28A=$(mktemp)
curl -s -c "$CJ28" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST28" --data-urlencode "password=testpw"
curl -s -c "$CJ28A" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
page=$(curl -s -b "$CJ28" "$BASE/pages/saisie_manuelle.php?lang=fr")
check_eq "SM1 pilote : seul son indicatif est proposé" "1-0" "$(grep -c '<option value="TEST28" selected' <<<"$page")-$(grep -c '<option value="TEST01"' <<<"$page")"
D28=$(date -d '-1 day' +%Y-%m-%d)
sm28(){ local cj="$1" cs="$2" p="$3" h="$4"; shift 4; marque $LM28; curl -s -b "$cj" -X POST "$BASE/pages/saisie_manuelle.php?lang=fr" \
  --data-urlencode "callsign=$cs" --data-urlencode "immatriculation=F-TEST1" --data-urlencode "departure_icao=$DEP2" --data-urlencode "arrival_icao=$ARR2" \
  --data-urlencode "departure_fuel=500" --data-urlencode "arrival_fuel=400" --data-urlencode "departure_datetime=${D28}T$h:00" --data-urlencode "arrival_datetime=${D28}T$h:59" \
  --data-urlencode "payload=$p" --data-urlencode "note_du_vol=8" --data-urlencode "mission=Vol Libre" "$@"; }
N01=$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID")
r=$(sm28 "$CJ28" TEST01 2100 10)
check_in "SM2 pilote : vol au nom d'un autre refusé" "Vous ne pouvez saisir un vol que pour votre propre indicatif." "$r"
check_eq "SM2b rien d'enregistré ni de rejeté pour l'autre pilote" "$N01-0" "$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID")-$(sq "SELECT COUNT(*) FROM VOLS_REJETES WHERE callsign='TEST01' AND payload=2100")"
check_in "SM3 admin : peut saisir le vol d'un autre pilote" "Vol ajouté avec succès" "$(sm28 "$CJ28A" TEST28 2300 11)"
attendre_log $LM28 "SUCCESS: Mail pilote envoye (vol enregistre) - pilote_id: $PID28"  # parti avant le SMTP bloqué

# --- SMTP bloqué (connexion acceptée, aucune réponse) : la réponse n'attend pas les mails
smtp28 - muet
r=$(vol28 2400 0); check_eq "VT1 vol rejeté, SMTP bloqué : 422 en moins de 5 s" "422 oui" "${r%% *} $(rapide "$(cut -d' ' -f2 <<<"$r")")"
r=$(vol28 2500 7); check_eq "VT2 vol accepté, SMTP bloqué : 200 en moins de 5 s" "200 oui" "${r%% *} $(rapide "$(cut -d' ' -f2 <<<"$r")")"
t=$(sm28 "$CJ28" TEST28 2600 12 -o /dev/null -w '%{time_total}' --max-time 15)
check_eq "VT3 saisie manuelle, SMTP bloqué : page en moins de 5 s" "oui" "$(rapide "$t")"
t=$(curl -s -o /dev/null -w '%{time_total}' --max-time 15 -b "$CJ28" "$BASE/pages/saisie_manuelle.php")
check_eq "VT4 page suivante du même pilote pendant les mails : moins de 5 s (session libérée)" "oui" "$(rapide "$t")"
# ménage sans attendre : SMTP arrêté, les envois en cours échouent vite (connexion refusée) et sont tracés en échec
docker rm -f simweb-smtp-vols >/dev/null 2>&1
rm -rf _mail_vols _vol28.json _mk28; rm -f "$CJ28" "$CJ28A"
date +%s > _fin28
sq "DELETE FROM simaddon_tokens WHERE token='tok-28'; DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$PID28; DELETE FROM VOLS_REJETES WHERE callsign='TEST28'; DELETE FROM PILOTES WHERE callsign='TEST28'; DELETE FROM GRADES WHERE id IN (99281,99282)"
sq "UPDATE FLOTTE SET reservee=0, en_vol=0 WHERE immat='F-TEST1'"

echo "== 29. Mails du lot 4 : habillage admin, salaire, promotion + certificat PDF, bienvenue, mot de passe (08/12/2026) =="
# Choix de JF du 08/12 : habillage commun pour les mails admin (contenu inchangé), salaire A, promotion B avec certificat
# PDF joint, bienvenue A (release SimAddon, connexion, doc du site + wiki), vouvoiement partout, mot de passe sans erreur SMTP à l'écran.
# Section courte (budget 30 s) : contenus vérifiés en PHP direct, un seul envoi réel par sorte de mail, aucune attente de réessai.
NB29=$(printf '\302\240')  # espace insécable (UTF-8)
VA29=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; echo VA_NAME;')
smtp29(){ docker rm -f simweb-smtp-lot4 >/dev/null 2>&1; rm -rf _mail_lot4; mkdir -p _mail_lot4; chmod 777 _mail_lot4 2>/dev/null
  MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-lot4 --network container:simweb-web-test \
    -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" -v "$PWD/_mail_lot4:/out" python:3.12-alpine python -u /s/fake_smtp.py 25 "$@" >/dev/null
  for i in $(seq 1 30); do docker exec simweb-smtp-lot4 python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done; }
smtp29 /out
ml29(){ [ -s "_mail_lot4/rcpt_$1.eml" ] && python -I lire_mail.py "_mail_lot4/rcpt_$1.eml" "$2" 2>&1 | tr -d '\r'; }
# adm29 <objet exact> <partie> : mail admin reçu avec cet objet (le plus récent). Pas le dernier mail admin :
# les réessais tardifs de la section 28 (SMTP bloqué) peuvent arriver sur ce serveur pendant la section 29.
adm29(){ local f; for f in $(ls -r _mail_lot4/tous_*_admin.eml 2>/dev/null); do
  [ "$(python -I lire_mail.py "$f" sujet 2>&1 | tr -d '\r')" = "$1" ] && { python -I lire_mail.py "$f" "$2" 2>&1 | tr -d '\r'; return; }; done; }
# php29 '<code>' : code PHP dans le conteneur, avec config, langues et fonctions de mail chargées
php29(){ MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; require "/var/www/html/lang.php"; require "/var/www/html/includes/mail_utils.php"; '"$1" 2>&1; }
LI29=../scripts/logs/inscriptions.log
# attendre29 <fichier> <texte> : trace écrite depuis le repère (marque29 avant la requête), 10 s au plus
marque29(){ wc -l < "$1" > _mk29 2>/dev/null || echo 0 > _mk29; }
attendre29(){ local mk; mk=$(cat _mk29 2>/dev/null || echo 0); for i in $(seq 1 20); do tail -n +$((mk+1)) "$1" 2>/dev/null | grep -qF -- "$2" && return 0; sleep 0.5; done; return 1; }

# --- habillage des mails admin : contenu inchangé, dans le gabarit
php29 'sendSummaryMail("Test habillage", "Ligne 1\nA <b> & B", null, 1, ["habillage" => "CRON · TEST", "enableLock" => false]);' >/dev/null
H=$(adm29 "Test habillage" html)
check_eq "HA1 mail admin en texte : HTML + texte" "multipart/alternative" "$(adm29 "Test habillage" type)"
check_in "HA1b bandeau du gabarit" "CRON · TEST" "$H"
check_in "HA1c contenu échappé, retours à la ligne gardés" "Ligne 1<br>" "$H"
check_in "HA1d caractères spéciaux échappés" "A &lt;b&gt; &amp; B" "$H"
check_in "HA1e version texte = corps d'origine" "A <b> & B" "$(adm29 "Test habillage" texte)"
php29 'sendSummaryMail("Test habillage html", "<h3>Flotte</h3><ul><li>F-TEST1</li></ul>", null, 1, ["habillage" => "ADMIN · FLOTTE", "corpsHtml" => true, "enableLock" => false]);' >/dev/null
check_in "HA2 mail admin construit en HTML (corpsHtml) : inséré tel quel" "<li>F-TEST1</li>" "$(adm29 "Test habillage html" html)"
check_eq "HA2b version texte sans balises" "Flotte|F-TEST1" "$(adm29 "Test habillage html" texte | grep -v '^$' | head -2 | tr '\n' '|' | sed 's/|$//')"

# --- salaire (présentation A), contenu en PHP direct
SAL='["callsign"=>"TEST29","prenom"=>"<b>Zoé</b>","mois_ts"=>strtotime("2026-11-15"),"date_paiement"=>"2026-12-01","heures"=>18.5,"taux_horaire"=>45,"bonus_fret"=>1250,"fret_kg"=>12400,"prime_risque"=>0,"nb_controles"=>0,"montant"=>2082.5,"pdf"=>true]'
r=$(php29 '$c = mailSalaireContenu('"$SAL"', "fr"); echo $c["subject"], "\n", $c["html"], "\n@@TEXTE@@\n", $c["text"];')
check_eq "SA1 objet du salaire, mois en toutes lettres" "$VA29 · Votre salaire de novembre 2026" "$(head -1 <<<"$r")"
check_in "SA2 total au format français" "2${NB29}082,50${NB29}€" "$r"
check_in "SA2b heures et taux horaire" "18 h 30" "$r"
check_in "SA2c taux horaire" "à 45,00${NB29}€/h" "$r"
check_in "SA3 prénom échappé, vouvoiement" "Bonjour &lt;b&gt;Zoé&lt;/b&gt;,<br>votre salaire de novembre 2026 a été versé le 01/12/2026." "$r"
not_in "SA3b pas de prime de risque à 0" "PRIME DE RISQUE" "$r"
check_in "SA3c fiche de paie annoncée" "Votre fiche de paie est jointe à ce mail (PDF)." "$r"
check_in "SA3d toujours envoyé : pied le dit" "même si vous avez désactivé les autres" "$r"
r=$(php29 '$d='"$SAL"'; $d["prime_risque"]=120; $d["nb_controles"]=2; $c = mailSalaireContenu($d, "en"); echo $c["subject"], "\n", $c["html"];')
check_eq "SA4 pilote anglais : objet en anglais" "$VA29 · Your salary for November 2026" "$(head -1 <<<"$r")"
check_in "SA4b prime de risque affichée si > 0" "2 check flight(s)" "$r"

# --- promotion (présentation B) : vrai cron, pilote TEST29 promu, certificat PDF joint puis supprimé
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id IN (SELECT id FROM PILOTES WHERE callsign IN ('TEST29','SKY9929')); DELETE FROM PILOTES WHERE callsign IN ('TEST29','SKY9929'); DELETE FROM GRADES WHERE id IN (99291,99292,99293)"
# seuils au-dessus des heures des autres pilotes de test (aucun autre n'est promu vers ces grades)
sq "INSERT INTO GRADES (id,nom,niveau,seuil_heures) VALUES (99291,'Junior29',9101,700),(99292,'Capitaine29',9102,800),(99293,'Légende29',9103,2000)"
sq "INSERT INTO PILOTES (callsign, grade_id, password, prenom, nom, email, admin, actif, langue, mails_actifs) VALUES ('TEST29',99291,'$HASH','<b>Zoé</b>','Test','pilote29@localhost.local',0,1,'fr',0)"
PID29=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST29'")
sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule) VALUES (CURDATE() - INTERVAL 2 DAY,$PID29,(SELECT id FROM FLOTTE WHERE immat='F-TEST1'),'$DEP1','$ARR1',500,400,'10:00','12:00','830:00:00',0)"
CERT0=$(docker exec simweb-web-test sh -c 'ls /tmp/certif_* 2>/dev/null | wc -l')
MSYS_NO_PATHCONV=1 docker exec simweb-web-test php /var/www/html/scripts/promotion_grades_pilotes.php >/dev/null 2>&1
check_eq "PR1 pilote promu (Capitaine29)" "99292" "$(sq "SELECT grade_id FROM PILOTES WHERE id=$PID29")"
check_eq "PR2 objet en français, vouvoiement" "$VA29 · Félicitations : vous êtes Capitaine29" "$(ml29 pilote29 sujet)"
H=$(ml29 pilote29 html)
check_in "PR3 nouveau grade en grand" "NOUVEAU GRADE" "$H"
check_in "PR3b prénom échappé" "Bonjour &lt;b&gt;Zoé&lt;/b&gt;," "$H"
check_in "PR4 barre vers le grade suivant (version texte)" "Grade suivant : Légende29 (830 h 00 sur 2${NB29}000 h, encore 1170 h 00)." "$(ml29 pilote29 texte)"
check_eq "PR5 certificat PDF joint" "certificat_TEST29.pdf application/pdf %PDF" "$(ml29 pilote29 pj)"
check_eq "PR5b promotion envoyée même avec les mails coupés (mails_actifs=0)" "oui" "$([ -s _mail_lot4/rcpt_pilote29.eml ] && echo oui || echo non)"
check_eq "PR6 certificat temporaire supprimé après l'envoi" "$CERT0" "$(docker exec simweb-web-test sh -c 'ls /tmp/certif_* 2>/dev/null | wc -l')"
RP29=$(php29 'echo t_mail("script_promotion_recap_subject");')
check_in "PR7 récapitulatif admin habillé" "CRON · PROMOTIONS" "$(adm29 "$RP29" html)"
check_in "PR7b récapitulatif : contenu inchangé" "TEST29" "$(adm29 "$RP29" html)"
r=$(php29 'require "/var/www/html/includes/generer_certificat.php"; $p = genererCertificatPromotionPDF(["prenom"=>"Zoé","nom"=>"Test","callsign"=>"TEST29","grade"=>"Ascenso","heures"=>3,"date"=>0], "es"); echo substr(file_get_contents($p),0,4), filesize($p) > 1000 ? " ok" : " vide"; unlink($p);')
check_eq "PR8 certificat en espagnol généré (PDF non vide)" "%PDF ok" "$r"

# --- inscription : mail de confirmation à l'inscription ; mail admin habillé et mail de bienvenue seulement après le clic (G-17, 22/12/2026)
rm -f _mail_lot4/*.eml; marque29 $LI29
r=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 15 -X POST "$BASE/pages/register.php?lang=en" --data-urlencode "t_form=$REGTOK" --data-urlencode "callsign=SKY9929" --data-urlencode "prenom=Ana" --data-urlencode "nom=Bienvenue" \
  --data-urlencode "email=bienvenue29@localhost.local" --data-urlencode "motdepasse=motdepasse29" --data-urlencode "motdepasse2=motdepasse29")
check_eq "IN1 inscription : page 200" "200" "${r%% *}"
attendre29 $LI29 "SUCCESS: Mail de confirmation envoye - callsign: SKY9929"; check_eq "IN2 mail de confirmation envoyé, tracé" "0" "$?"
check_eq "IN3 langue du site enregistrée pour le pilote" "en" "$(sq "SELECT langue FROM PILOTES WHERE callsign='SKY9929'")"
check_eq "IN3b compte inactif tant que l'adresse n'est pas confirmée" "0" "$(sq "SELECT actif FROM PILOTES WHERE callsign='SKY9929'")"
check_eq "IN3c ni mail admin ni mail de bienvenue avant la confirmation" "" "$(adm29 "Nouvelle inscription pilote" html)"
check_eq "IN4 objet de la confirmation en anglais" "$VA29 · Confirm your email address" "$(ml29 bienvenue29 sujet)"
LIEN29=$(ml29 bienvenue29 texte | grep -o 'http[^ ]*verifier_email.php?token=[0-9a-f]*' | head -1)
check_in "IN4b lien de confirmation dans le mail" "/pages/verifier_email.php?token=" "$LIEN29"
rm -f _mail_lot4/*.eml; marque29 $LI29
curl -s -o /dev/null -X POST "$BASE/pages/verifier_email.php?lang=en" --data-urlencode "token=${LIEN29##*token=}"
attendre29 $LI29 "SUCCESS: Mail de bienvenue envoye - callsign: SKY9929 - langue: en"; check_eq "IN2b après le clic : mail de bienvenue envoyé, tracé" "0" "$?"
check_eq "IN2c après le clic : compte actif" "1" "$(sq "SELECT actif FROM PILOTES WHERE callsign='SKY9929'")"
check_eq "IN4c objet de bienvenue en anglais" "Welcome to $VA29, SKY9929" "$(ml29 bienvenue29 sujet)"
H=$(ml29 bienvenue29 html)
LA29=$(sq "SELECT valeur FROM VARIABLES_CONFIG WHERE nom='lien_acars'")
case "$LA29" in http*) ;; *) LA29="http://localhost:8080/$LA29" ;; esac
check_in "IN5 étape 1 : lien de SimAddon (le même que la page d'accueil)" "href=\"$LA29\"" "$H"
check_in "IN5b étape 2 : connexion au site" 'href="http://localhost:8080/login.php"' "$H"
check_in "IN5c étape 3 : documentation du site" 'href="http://localhost:8080/pages/documentation.php"' "$H"
check_in "IN5d étape 3 : wiki de SimAddon" 'href="https://github.com/Skall34/SimAddon/wiki"' "$H"
for i in $(seq 1 10); do [ -n "$(adm29 "Nouvelle inscription pilote" html)" ] && break; sleep 0.5; done
check_in "IN6 mail admin habillé, contenu inchangé (envoyé après la confirmation)" "Callsign : SKY9929" "$(adm29 "Nouvelle inscription pilote" html)"
check_in "IN6b bandeau NOUVEAU PILOTE" "NOUVEAU PILOTE" "$(adm29 "Nouvelle inscription pilote" html)"

# --- mot de passe oublié : mail dans la langue du visiteur ; en cas d'échec, aucune erreur SMTP à l'écran
sq "DELETE FROM rate_limits WHERE action IN ('forgot_password','forgot_global')"
rm -f _mail_lot4/*.eml
CJ29=$(mktemp)
curl -s -c "$CJ29" -o /dev/null "$BASE/pages/forgot_password.php?lang=es"
r=$(curl -s -b "$CJ29" -X POST "$BASE/pages/forgot_password.php" --data-urlencode "email=pilote29@localhost.local")
check_in "MP1 message de succès (espagnol)" "$(php29 'echo t_mail("forgot_success_mail", [], "es");')" "$r"
check_eq "MP2 objet en espagnol" "$VA29 · Nueva contraseña" "$(ml29 pilote29 sujet)"
check_in "MP2b lien de réinitialisation dans le bouton" 'http://localhost:8080/pages/reset_password.php?token=' "$(ml29 pilote29 html)"
check_in "MP2c lien en clair dans la version texte" 'http://localhost:8080/pages/reset_password.php?token=' "$(ml29 pilote29 texte)"
# 2e demande aussitôt (double clic, page rechargée) : même message de succès, mais aucun 2e mail ni 2e lien (un mail par adresse et par 2 minutes, 23/12/2026)
rm -f _mail_lot4/rcpt_pilote29.eml
r=$(curl -s -b "$CJ29" -X POST "$BASE/pages/forgot_password.php" --data-urlencode "email=pilote29@localhost.local")
check_in "MP2d 2e demande aussitôt : même message de succès (espagnol)" "$(php29 'echo t_mail("forgot_success_mail", [], "es");')" "$r"
check_eq "MP2e ... aucun 2e mail envoyé" "non" "$([ -s _mail_lot4/rcpt_pilote29.eml ] && echo oui || echo non)"
check_eq "MP2f ... un seul lien en base" "1" "$(sq "SELECT COUNT(*) FROM password_resets WHERE email='pilote29@localhost.local'")"
# SMTP arrêté : connexion refusée, 2 essais (une attente de 3 à 6 s), message sans détail technique
docker rm -f simweb-smtp-lot4 >/dev/null 2>&1
# la 2e demande vient plus tard (un mail par adresse et par 2 minutes, 23/12/2026) : le lien du premier envoi est effacé
sq "DELETE FROM password_resets WHERE email='pilote29@localhost.local'"
r=$(curl -s -b "$CJ29" -X POST "$BASE/pages/forgot_password.php" --data-urlencode "email=pilote29@localhost.local")
check_in "MP3 échec d'envoi : message clair" "Vuelva a intentarlo dentro de unos minutos." "$r"
not_in "MP3b échec d'envoi : aucune erreur SMTP à l'écran" "SMTP" "$r"

rm -rf _mail_lot4 _mk29; rm -f "$CJ29"
sq "DELETE FROM rate_limits WHERE action IN ('forgot_password','forgot_global'); DELETE FROM password_resets WHERE email='pilote29@localhost.local'"
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id IN (SELECT id FROM PILOTES WHERE callsign IN ('TEST29','SKY9929')); DELETE FROM PILOTES WHERE callsign IN ('TEST29','SKY9929'); DELETE FROM GRADES WHERE id IN (99291,99292,99293)"

echo "== 30. Inscriptions limitées : 5 envois par heure et par IP, 10 inscriptions par heure pour le site (09/12/2026) =="
LI30=../scripts/logs/inscriptions.log
# ins30 <email> <mot de passe> [langue] : envoie le formulaire d'inscription, rend la page
ins30(){ curl -s --max-time 15 -X POST "$BASE/pages/register.php?lang=${3:-fr}" --data-urlencode "t_form=$REGTOK" --data-urlencode "callsign=" --data-urlencode "prenom=Lim" --data-urlencode "nom=Trente" \
  --data-urlencode "email=$1" --data-urlencode "motdepasse=$2" --data-urlencode "motdepasse2=$2"; }
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global'); DELETE FROM PILOTES WHERE email LIKE 'lim30%@example.invalid'"
# --- par IP : 5 envois ratés, le 6e (valide) est refusé sans créer de compte
n=0; for i in 1 2 3 4 5; do ins30 "lim30a@example.invalid" "court" | grep -qF "au moins 8 caractères" && n=$((n+1)); done
check_eq "RL1 5 premiers envois traités normalement (mot de passe court)" "5" "$n"
r=$(ins30 "lim30b@example.invalid" "motdepasse30")
check_in "RL2 6e envoi dans l'heure refusé (apostrophe échappée)" "Trop de tentatives d&#039;inscription. Réessayez dans 60 minute(s)." "$r"
check_eq "RL2b aucun compte créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='lim30b@example.invalid'")"
check_in "RL2c refus tracé" "Inscription refusee : trop de tentatives (5 par heure)" "$(tail -n 5 $LI30 2>/dev/null)"
check_in "RL2d message en anglais" "Too many registration attempts." "$(ins30 "lim30b@example.invalid" "motdepasse30" en)"
check_in "RL2e message en espagnol" "Demasiados intentos de registro." "$(ins30 "lim30b@example.invalid" "motdepasse30" es)"
# --- plafond du site : 10 inscriptions déjà faites dans l'heure, depuis d'autres IP
sq "DELETE FROM rate_limits WHERE action='register'; INSERT INTO rate_limits (ip,action,attempts,first_attempt,last_attempt) VALUES ('*','register_global',10,NOW(),NOW())"
r=$(ins30 "lim30c@example.invalid" "motdepasse30")
check_in "RL3 plafond du site atteint : inscription refusée" "Les inscriptions sont momentanément suspendues." "$r"
check_eq "RL3b aucun compte créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='lim30c@example.invalid'")"
check_in "RL3c refus tracé" "Inscription refusee : plafond du site atteint (10 par heure)" "$(tail -n 5 $LI30 2>/dev/null)"
r=$(ins30 "lim30c@example.invalid" "court")
check_in "RL3d formulaire invalide : erreur du formulaire, pas le plafond" "au moins 8 caractères" "$r"
# --- une heure plus tard : les deux compteurs repartent, l'inscription passe
sq "UPDATE rate_limits SET first_attempt = NOW() - INTERVAL 61 MINUTE WHERE action IN ('register','register_global')"
r=$(ins30 "lim30d@example.invalid" "motdepasse30")
check_in "RL4 une heure plus tard : inscription acceptée" "Inscription enregistrée !" "$r"
check_eq "RL4b compte créé" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='lim30d@example.invalid'")"
check_eq "RL4c plafond du site : 1 inscription comptée" "1" "$(sq "SELECT attempts FROM rate_limits WHERE ip='*' AND action='register_global'")"
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global'); DELETE FROM PILOTES WHERE email LIKE 'lim30%@example.invalid'"
# --- même limiteur pour la connexion (5 en 5 min) et « mot de passe oublié » (3 en 5 min) : durée lue par la base,
# la fenêtre ne dépend plus du fuseau de PHP (Docker : PHP en Europe/Paris, MariaDB en UTC ; la limite ne jouait jamais)
sq "DELETE FROM rate_limits WHERE action IN ('login','forgot_password','forgot_global')"
for i in 1 2 3 4 5; do curl -s -o /dev/null -X POST "$BASE/login.php?lang=fr" --data-urlencode "callsign=TEST01" --data-urlencode "password=mauvais30"; done
r=$(curl -s -X POST "$BASE/login.php?lang=fr" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw")
check_in "RL5 connexion : 6e essai en 5 min refusé, même avec le bon mot de passe" "Trop de tentatives. Réessayez dans 5 minute(s)." "$r"
sq "UPDATE rate_limits SET first_attempt = NOW() - INTERVAL 6 MINUTE WHERE action='login'"
check_eq "RL5b connexion : 5 min plus tard, acceptée (redirection)" "302" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw")"
check_eq "RL5c connexion réussie : compteur effacé" "0" "$(sq "SELECT COUNT(*) FROM rate_limits WHERE action='login'")"
for i in 1 2 3; do curl -s -o /dev/null -X POST "$BASE/pages/forgot_password.php?lang=fr" --data-urlencode "email=inconnu30@example.invalid"; done
check_in "RL6 mot de passe oublié : 4e demande en 5 min refusée" "Trop de tentatives. Réessayez dans 5 minute(s)." "$(curl -s -X POST "$BASE/pages/forgot_password.php?lang=fr" --data-urlencode "email=inconnu30@example.invalid")"
sq "DELETE FROM rate_limits WHERE action IN ('login','forgot_password','forgot_global')"

echo "== 31. Parcours réels avec le limiteur (testeur, 09/12/2026) : essais ratés puis réussite =="
sq "DELETE FROM rate_limits WHERE action IN ('login','forgot_password','forgot_global','register','register_global'); DELETE FROM simaddon_tokens WHERE token='tok-rl31'; DELETE FROM PILOTES WHERE email LIKE 'rl31%@example.invalid' OR callsign='SKY9931'"
# P2 : connexion SimAddon (token + redirect 127.0.0.1), 2 saisies ratées puis la bonne
CJ31=$(mktemp); RD31="http://127.0.0.1:54321/simaddon-callback/?token=tok-rl31"
for i in 1 2; do curl -s -b "$CJ31" -c "$CJ31" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=faux31" --data-urlencode "token=tok-rl31" --data-urlencode "redirect=$RD31"; done
check_eq "RP1a 2 essais ratés : compteur login = 2" "2" "$(sq "SELECT attempts FROM rate_limits WHERE action='login'")"
LOC31=$(MSYS_NO_PATHCONV=1 curl -s -b "$CJ31" -c "$CJ31" -o /dev/null -w '%{redirect_url}' -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw" --data-urlencode "token=tok-rl31" --data-urlencode "redirect=$RD31")
check_eq "RP1b bonne saisie : redirection vers SimAddon" "$RD31" "$LOC31"
check_eq "RP1c jeton enregistré dans simaddon_tokens" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-rl31'")"
check_eq "RP1d compteur login effacé" "0" "$(sq "SELECT COUNT(*) FROM rate_limits WHERE action='login'")"
check_eq "RP1e LED SimAddon : session valide" "200" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/api_check_session.php?token=tok-rl31")"
rm -f "$CJ31"; sq "DELETE FROM simaddon_tokens WHERE token='tok-rl31'"
# W1 : 4 essais ratés puis le bon mot de passe (5e envoi = dernier autorisé)
for i in 1 2 3 4; do curl -s -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=faux31"; done
check_eq "RP2 4 ratés puis le bon mot de passe : accepté (302)" "302" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw")"
check_eq "RP2b compteur effacé" "0" "$(sq "SELECT COUNT(*) FROM rate_limits WHERE action='login'")"
# W4 : 2 demandes de mot de passe oublié à la suite
for i in 1 2; do r=$(curl -s -X POST "$BASE/pages/forgot_password.php?lang=fr" --data-urlencode "email=inconnu31@example.invalid"); not_in "RP3.$i demande $i : pas de limite" "Trop de tentatives" "$r"; done
check_eq "RP3c compteur forgot_password = 2" "2" "$(sq "SELECT attempts FROM rate_limits WHERE action='forgot_password'")"
# W5 : callsign pris refusé, puis corrigé
sq "INSERT INTO PILOTES (callsign,password,prenom,nom,email,admin,grade_id,revenus,actif) VALUES ('SKY9931','x','Pris','Trente1','rl31pris@example.invalid',0,1,0,1)"
r=$(curl -s --max-time 15 -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=$REGTOK" --data-urlencode "callsign=SKY9931" --data-urlencode "prenom=Rl" --data-urlencode "nom=Trente1" --data-urlencode "email=rl31ok@example.invalid" --data-urlencode "motdepasse=motdepasse31" --data-urlencode "motdepasse2=motdepasse31")
check_in "RP4a callsign pris : refusé" "déjà" "$r"
not_in "RP4a2 pas de succès" "Inscription enregistrée !" "$r"
check_eq "RP4a3 refus du callsign : plafond du site non compté" "0" "$(sq "SELECT COUNT(*) FROM rate_limits WHERE action='register_global'")"
r=$(curl -s --max-time 15 -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=$REGTOK" --data-urlencode "callsign=" --data-urlencode "prenom=Rl" --data-urlencode "nom=Trente1" --data-urlencode "email=rl31ok@example.invalid" --data-urlencode "motdepasse=motdepasse31" --data-urlencode "motdepasse2=motdepasse31")
check_in "RP4b formulaire corrigé : inscription acceptée" "Inscription enregistrée !" "$r"
check_eq "RP4c compte créé" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='rl31ok@example.invalid'")"
check_eq "RP4d compteur register (IP) : 2 envois (refusé + réussi)" "2" "$(sq "SELECT attempts FROM rate_limits WHERE action='register' AND ip<>'*'")"
check_eq "RP4e compteur register_global : 1 inscription" "1" "$(sq "SELECT attempts FROM rate_limits WHERE action='register_global' AND ip='*'")"
sq "DELETE FROM rate_limits WHERE action IN ('login','forgot_password','forgot_global','register','register_global'); DELETE FROM PILOTES WHERE email LIKE 'rl31%@example.invalid' OR callsign='SKY9931'"

echo "== 32. Avions restés « en vol » : libérés à l'arrivée du vol (09/12/2026) =="
# Cas réel : F-HGCO, F-GNEO, F-GZCN libérés à la main le 06/12 (flying=0 de SimAddon perdu ; leurs vols étaient arrivés).
# Autonome : TEST02 et les jetons recréés s'ils manquent. Avions F-TEST1 à F-TEST3.
sq "INSERT INTO PILOTES (callsign, grade_id, password, prenom, nom, email, admin, actif) SELECT 'TEST02',1,'x','Paul','Test','test2@localhost.local',0,1 FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM PILOTES WHERE callsign='TEST02')"
P32A=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST01'"); P32B=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST02'")
sq "DELETE FROM simaddon_tokens WHERE token IN ('token-32a','token-32b'); INSERT INTO simaddon_tokens (user_id, token, expires_at) VALUES ($P32A,'token-32a',NULL), ($P32B,'token-32b',NULL)"
sq "DELETE FROM Live_FLIGHTS; UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0, reservee=0, actif=1 WHERE immat IN ('F-TEST1','F-TEST2','F-TEST3')"
st32(){ curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_update_status.php" --data "callsign=$1" --data "plane=$2" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" --data "flying=$3" --data "latitude=45.5" --data "longitude=4.5" --data "session_token=$4"; }
vol32(){ curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" --data "callsign=$1" --data "immatriculation=$2" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" --data "departure_fuel=$5" --data "arrival_fuel=400" --data "departure_time=$4T10:00" --data "arrival_time=$4T11:00" --data "payload=0" --data "note_du_vol=8" --data "mission=Vol%20Libre" --data "session_token=$3"; }
ev32(){ sq "SELECT en_vol FROM FLOTTE WHERE immat='$1'"; }
lv32(){ sq "SELECT COUNT(*) FROM Live_FLIGHTS WHERE Callsign='$1'"; }
# nl32 <immat> : nombre de traces « libéré » de cet avion pour TEST01 (avant/après une requête, pas les dernières lignes)
nl32(){ grep -cF "Avion $1 libere (en_vol = 0) a l'arrivee du vol de TEST01" ../scripts/logs/importer_vol_direct.log 2>/dev/null; }
# Arrivée du vol (SimAddon) : l'avion est libéré même si le flying=0 de fin de vol s'est perdu
st32 TEST01 F-TEST1 1 token-32a >/dev/null
check_eq "AV1a avant l'arrivée : F-TEST1 en vol" "1" "$(ev32 F-TEST1)"
N32=$(nl32 F-TEST1)
r=$(vol32 TEST01 F-TEST1 token-32a 2026-06-21 521); check_in "AV1 vol reçu sans flying=0 avant -> succès" '"status":"success"' "$r"
check_eq "AV1b F-TEST1 libéré (en_vol = 0)" "0" "$(ev32 F-TEST1)"
check_eq "AV1c vol en cours de TEST01 retiré de la carte" "0" "$(lv32 TEST01)"
check_eq "AV1d libération tracée (une ligne de plus)" "$((N32+1))" "$(nl32 F-TEST1)"
# Cas normal : flying=0 bien reçu avant le vol, rien à libérer, pas de trace
st32 TEST01 F-TEST1 1 token-32a >/dev/null; st32 TEST01 F-TEST1 0 token-32a >/dev/null
N32=$(nl32 F-TEST1)
r=$(vol32 TEST01 F-TEST1 token-32a 2026-06-25 525); check_in "AV2 flying=0 reçu avant : vol accepté" '"status":"success"' "$r"
check_eq "AV2b F-TEST1 au sol" "0" "$(ev32 F-TEST1)"
check_eq "AV2c rien à libérer : pas de nouvelle trace" "$N32" "$(nl32 F-TEST1)"
# Renvoi d'un ancien vol pendant qu'un autre pilote vole cet avion : on n'y touche pas
st32 TEST02 F-TEST2 1 token-32b >/dev/null
r=$(vol32 TEST01 F-TEST2 token-32a 2026-06-22 522); check_in "AV3 TEST01 renvoie un ancien vol sur F-TEST2 que TEST02 vole -> succès" '"status":"success"' "$r"
check_eq "AV3b F-TEST2 reste en vol (TEST02)" "1" "$(ev32 F-TEST2)"
check_eq "AV3c vol en cours de TEST02 gardé" "1" "$(lv32 TEST02)"
# Le pilote vole un autre avion pendant que son ancien vol arrive (Flightbook) : son vol en cours est gardé
st32 TEST01 F-TEST3 1 token-32a >/dev/null
r=$(vol32 TEST01 F-TEST1 token-32a 2026-06-23 523); check_in "AV4 TEST01 en vol sur F-TEST3 renvoie un vol de F-TEST1 -> succès" '"status":"success"' "$r"
check_eq "AV4b F-TEST3 reste en vol" "1" "$(ev32 F-TEST3)"
check_eq "AV4c vol en cours de TEST01 (F-TEST3) gardé" "1" "$(lv32 TEST01)"
# Doublon renvoyé depuis le Flightbook alors que le pilote revole le même avion : vol refusé, avion pas libéré
sq "DELETE FROM Live_FLIGHTS; UPDATE FLOTTE SET en_vol=0 WHERE immat IN ('F-TEST1','F-TEST2','F-TEST3')"
r=$(vol32 TEST01 F-TEST1 token-32a 2026-06-24 524); check_in "AV5 premier envoi accepté" '"status":"success"' "$r"
st32 TEST01 F-TEST1 1 token-32a >/dev/null
r=$(vol32 TEST01 F-TEST1 token-32a 2026-06-24 524); not_in "AV5b doublon : pas de succès" '"status":"success"' "$r"
check_eq "AV5c doublon refusé : avion toujours en vol" "1" "$(ev32 F-TEST1)"
check_eq "AV5d doublon refusé : vol en cours gardé" "1" "$(lv32 TEST01)"
# Saisie manuelle sur le site (vraie page) : l'avion est libéré aussi
CJ32=$(mktemp)
curl -s -c "$CJ32" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
D32=$(date -d '-1 day' +%Y-%m-%d)
r=$(curl -s -b "$CJ32" -X POST "$BASE/pages/saisie_manuelle.php" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1" \
  --data-urlencode "departure_icao=$DEP1" --data-urlencode "arrival_icao=$ARR2" --data-urlencode "departure_fuel=500" --data-urlencode "arrival_fuel=400" \
  --data-urlencode "departure_datetime=${D32}T13:00" --data-urlencode "arrival_datetime=${D32}T14:00" --data-urlencode "payload=0" \
  --data-urlencode "note_du_vol=8" --data-urlencode "mission=Vol Libre")
check_in "AV6 saisie manuelle : vol accepté" "Vol ajouté avec succès" "$r"
check_eq "AV6b saisie manuelle : F-TEST1 libéré" "0" "$(ev32 F-TEST1)"
check_eq "AV6c saisie manuelle : vol en cours retiré" "0" "$(lv32 TEST01)"
# (testeur) Admin TEST01 saisit le vol de TEST02, resté « en vol » sur F-TEST2, pendant que lui-même vole F-TEST3
# même aéroport de départ que les statuts (st32 : DEP1), sinon le vol saisi n'est pas le vol en cours
sm32(){ curl -s -b "$CJ32" -X POST "$BASE/pages/saisie_manuelle.php" --data-urlencode "callsign=$1" --data-urlencode "immatriculation=$2" \
  --data-urlencode "departure_icao=$DEP1" --data-urlencode "arrival_icao=$ARR2" --data-urlencode "departure_fuel=$4" --data-urlencode "arrival_fuel=400" \
  --data-urlencode "departure_datetime=${D32}T$3" --data-urlencode "arrival_datetime=${D32}T23:00" --data-urlencode "payload=0" \
  --data-urlencode "note_du_vol=8" --data-urlencode "mission=Vol Libre"; }
st32 TEST02 F-TEST2 1 token-32b >/dev/null; st32 TEST01 F-TEST3 1 token-32a >/dev/null
r=$(sm32 TEST02 F-TEST2 15:00 530); check_in "AV7 admin saisit le vol de TEST02 : accepté" "Vol ajouté avec succès" "$r"
check_eq "AV7b F-TEST2 (TEST02) libéré" "0" "$(ev32 F-TEST2)"
check_eq "AV7c vol en cours de TEST02 retiré" "0" "$(lv32 TEST02)"
check_eq "AV7d vol en cours de l'admin (F-TEST3) gardé" "1" "$(lv32 TEST01)"
check_eq "AV7e F-TEST3 de l'admin reste en vol" "1" "$(ev32 F-TEST3)"
# (testeur) Vols rejetés (pas un doublon : consommation nulle) : l'avion reste en vol, comme avant
st32 TEST02 F-TEST2 1 token-32b >/dev/null
r=$(sm32 TEST02 F-TEST2 16:00 400); not_in "AV8 saisie manuelle rejetée (conso 0)" "Vol ajouté avec succès" "$r"
check_eq "AV8b saisie rejetée : F-TEST2 toujours en vol" "1" "$(ev32 F-TEST2)"
check_eq "AV8c saisie rejetée : vol en cours de TEST02 gardé" "1" "$(lv32 TEST02)"
r=$(vol32 TEST02 F-TEST2 token-32b 2026-06-27 400); check_in "AV8d SimAddon : vol rejeté en HTTP 422" "HTTP422" "$r"
check_eq "AV8e SimAddon rejeté : F-TEST2 toujours en vol" "1" "$(ev32 F-TEST2)"
check_eq "AV8f SimAddon rejeté : vol en cours gardé" "1" "$(lv32 TEST02)"
# (testeur) Erreur pendant la libération (table Live_FLIGHTS absente) : le vol reste accepté et SimAddon reçoit un succès
sq "DELETE FROM Live_FLIGHTS; UPDATE FLOTTE SET en_vol=1 WHERE immat='F-TEST1'; RENAME TABLE Live_FLIGHTS TO Live_FLIGHTS_av9"
r=$(vol32 TEST01 F-TEST1 token-32a 2026-06-28 528)
sq "RENAME TABLE Live_FLIGHTS_av9 TO Live_FLIGHTS"
check_in "AV9 erreur de libération : vol accepté (succès)" '"status":"success"' "$r"
check_in "AV9b erreur de libération : HTTP 200" "HTTP200" "$r"
check_eq "AV9c vol bien enregistré au carnet" "1" "$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P32A AND fuel_depart=528")"
check_in "AV9d erreur tracée" "[libererAvionArrive] ERREUR liberation de F-TEST1" "$(tail -n 30 ../scripts/logs/importer_vol_direct.log)"
# Ancien vol (autre départ) renvoyé pendant que le pilote revole le MÊME avion (testeur, 09/12/2026) : vol en cours gardé.
# En 6.1.x, SimAddon ne renverrait pas son statut avant la fin du vol : l'avion paraîtrait libre tout le vol.
sq "DELETE FROM Live_FLIGHTS; UPDATE FLOTTE SET en_vol=0 WHERE immat IN ('F-TEST1','F-TEST2','F-TEST3')"
st32 TEST01 F-TEST1 1 token-32a >/dev/null
r=$(curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" --data "callsign=TEST01" --data "immatriculation=F-TEST1" --data "departure_icao=$DEP2" --data "arrival_icao=$ARR2" \
  --data "departure_fuel=529" --data "arrival_fuel=400" --data "departure_time=2026-06-29T10:00" --data "arrival_time=2026-06-29T11:00" --data "payload=0" --data "note_du_vol=8" --data "mission=Vol%20Libre" --data "session_token=token-32a")
check_in "AV10 ancien vol (départ $DEP2) renvoyé pendant le vol en cours (départ $DEP1) : accepté" '"status":"success"' "$r"
check_eq "AV10b F-TEST1 reste en vol" "1" "$(ev32 F-TEST1)"
check_eq "AV10c vol en cours de TEST01 gardé sur la carte" "1" "$(lv32 TEST01)"
rm -f "$CJ32"
sq "DELETE FROM Live_FLIGHTS; UPDATE FLOTTE SET en_vol=0 WHERE immat IN ('F-TEST1','F-TEST2','F-TEST3'); DELETE FROM simaddon_tokens WHERE token IN ('token-32a','token-32b')"

echo "== 33. Saisie manuelle : messages du formulaire dans la langue du site (09/12/2026) =="
CJ33=$(mktemp)
curl -s -c "$CJ33" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
D33=$(date -d '-1 day' +%Y-%m-%d); F33=$(date -d '+2 day' +%Y-%m-%d)
# sm33 <langue> <départ> <arrivée> <fuel départ> <date départ> <heure départ> <date arrivée> <mission>
sm33(){ curl -s -b "$CJ33" -c "$CJ33" -o /dev/null "$BASE/pages/saisie_manuelle.php?lang=$1"
  curl -s -b "$CJ33" -X POST "$BASE/pages/saisie_manuelle.php" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1" \
  --data-urlencode "departure_icao=$2" --data-urlencode "arrival_icao=$3" --data-urlencode "departure_fuel=$4" --data-urlencode "arrival_fuel=400" \
  --data-urlencode "departure_datetime=${5}T$6" --data-urlencode "arrival_datetime=${7}T12:00" --data-urlencode "payload=0" \
  --data-urlencode "note_du_vol=8" --data-urlencode "mission=$8"; }
r=$(sm33 en "$DEP1" "$ARR1" 500 "$D33" 13:00 "$D33" "Vol Libre")
check_in "SM33a anglais : départ après l'arrivée" "Departure must be before arrival." "$r"
not_in "SM33a2 anglais : pas de texte français" "antérieure" "$r"
r=$(sm33 en "$DEP1" "$ARR1" 300 "$D33" 10:00 "$D33" "Vol Libre")
check_in "SM33b anglais : carburant au départ inférieur à l'arrivée" "Departure fuel cannot be lower than arrival fuel." "$r"
r=$(sm33 es XQ9Z "$ARR1" 500 "$D33" 10:00 "$D33" "Vol Libre")
check_in "SM33c espagnol : aéroport de départ inconnu" "Aeropuerto de salida desconocido." "$r"
r=$(sm33 en "$DEP1" "$ARR1" 500 "$D33" 10:00 "$D33" "")
check_in "SM33d anglais : mission manquante" "The mission is required." "$r"
r=$(sm33 fr "$DEP1" "$ARR1" 500 "$F33" 10:00 "$F33" "Vol Libre")
check_in "SM33e français : départ dans le futur" "Le départ ne peut pas être dans le futur." "$r"
# motifs de rejet du traitement (JF, 11/12/2026) : traduits à l'écran, en français dans VOLS_REJETES (et dans le mail)
# rj33 <langue> <immat> <fuel départ> <fuel arrivée> <mission encodée pour une URL> <commentaire> [champ=valeur]
rj33(){ curl -s -b "$CJ33" -c "$CJ33" -o /dev/null "$BASE/pages/saisie_manuelle.php?lang=$1"
  curl -s -b "$CJ33" -X POST "$BASE/pages/saisie_manuelle.php" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=$2" \
  --data-urlencode "departure_icao=$DEP1" --data-urlencode "arrival_icao=$ARR1" --data-urlencode "departure_fuel=$3" --data-urlencode "arrival_fuel=$4" \
  --data-urlencode "departure_datetime=${D33}T10:00" --data-urlencode "arrival_datetime=${D33}T12:00" --data-urlencode "payload=0" \
  --data-urlencode "note_du_vol=8" --data "mission=$5" --data-urlencode "commentaire=$6" --data-urlencode "${7:-x=}"; }
CTL33=$(sq "SELECT HEX(libelle) FROM MISSIONS WHERE est_controle=1 AND active<>0 LIMIT 1" | sed 's/../%&/g')
r=$(rj33 en F-TEST1 0 0 Vol%20Libre SM33REJ)
check_in "SM33f anglais : carburant à 0" "Flight rejected: departure fuel or fuel used is 0." "$r"
not_in "SM33f2 anglais : motif français absent de l'écran" "Vol rejeté" "$r"
r=$(rj33 es F-TEST1 0 0 Vol%20Libre SM33REJ)
check_in "SM33g espagnol : carburant à 0" "Vuelo rechazado: combustible de salida o consumo a 0." "$r"
r=$(rj33 fr F-TEST1 0 0 Vol%20Libre SM33REJ)
check_in "SM33h français : motif à l'écran" "Vol rejeté : carburant au départ ou consommation à 0" "$r"
r=$(rj33 en F-ZZZZ 500 400 Vol%20Libre SM33REJ)
check_in "SM33i anglais : avion introuvable" "Aircraft &#039;F-ZZZZ&#039; not found or inactive." "$r"
r=$(rj33 en F-TEST1 500 400 "$CTL33" SM33REJ)
check_in "SM33j anglais : mission de contrôle sur un avion qui n'en attend pas" "Check flight not allowed: the aircraft is not waiting for a check flight after maintenance." "$r"
sq "UPDATE FLOTTE SET controle_a_faire=1 WHERE immat='F-TEST1'"
r=$(rj33 en F-TEST1 500 400 Vol%20Libre SM33REJ)
check_in "SM33k anglais : avion en attente de vol de contrôle" "Aircraft unavailable: after maintenance, only a flight with the check mission is allowed." "$r"
r=$(rj33 es F-TEST1 500 400 "$CTL33" SM33REJ)
check_in "SM33l espagnol : vol de contrôle sans décrochage" "Vuelo de control no válido: se requiere al menos una aproximación a la pérdida (stall)." "$r"
sq "UPDATE FLOTTE SET controle_a_faire=1 WHERE immat='F-TEST2'"
r=$(rj33 en F-TEST2 500 400 "$CTL33" SM33REJ stall_ok=1)
check_in "SM33m anglais : bimoteur sans arrêt moteur" "Invalid check flight: an engine shutdown is required for a twin-engine aircraft." "$r"
sq "UPDATE FLOTTE SET controle_a_faire=0 WHERE immat IN ('F-TEST1','F-TEST2')"
MI33=$(sq "SELECT HEX(libelle) FROM MISSIONS WHERE active<>0 AND est_controle=0 AND types_autorises IS NOT NULL AND types_autorises<>'*' AND FIND_IN_SET('Monomoteur',types_autorises)=0 LIMIT 1" | sed 's/../%&/g')
r=$(rj33 en F-TEST1 500 400 "$MI33" SM33REJ)
check_in "SM33n anglais : mission incompatible avec le type d'avion" "cannot be flown with this type of aircraft" "$r"
check_eq "SM33o motifs en base toujours en français (aucun en anglais ou en espagnol)" "0" "$(sq "SELECT COUNT(*) FROM VOLS_REJETES WHERE commentaire='SM33REJ' AND motif_rejet REGEXP 'Flight rejected|Aircraft|Check flight|Vuelo'")"
check_eq "SM33p les rejets sont bien en base" "oui" "$([ "$(sq "SELECT COUNT(*) FROM VOLS_REJETES WHERE commentaire='SM33REJ'")" -ge 9 ] && echo oui || echo non)"
sq "DELETE FROM VOLS_REJETES WHERE commentaire='SM33REJ'"
rm -f "$CJ33"

echo "== 34. Annulation d'un vol (admin) : champs envoyés en tableau, refus propre (09/12/2026) =="
# page réservée aux super-admins (config.ini de test : SKY0707) ; pilote créé s'il manque
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) SELECT 'SKY0707',1,'$HASH','Super','Admin','sup@example.invalid',1,1 FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM PILOTES WHERE callsign='SKY0707')"
sq "UPDATE PILOTES SET password='$HASH', actif=1, admin=1 WHERE callsign='SKY0707'"
CJ34=$(mktemp)
curl -s -c "$CJ34" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=SKY0707" --data-urlencode "password=testpw"
NV34=$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE annule=1")
r=$(curl -s -b "$CJ34" -w ' HTTP%{http_code}' -X POST "$BASE/admin/admin_annulation_vol.php?lang=fr" --data "vol_id=1" --data "motif=test34" --data "action=cancel" --data "confirm_cancel=1" --data "csrf_token[]=x")
check_in "AN1 jeton en tableau : page affichée" "HTTP200" "$r"; not_in "AN1c jeton en tableau : pas d'erreur PHP (TypeError)" "Uncaught" "$r"
check_in "AN1b jeton en tableau : refus de la confirmation" "La confirmation est invalide." "$r"
r=$(curl -s -b "$CJ34" -w ' HTTP%{http_code}' -X POST "$BASE/admin/admin_annulation_vol.php?lang=fr" --data "vol_id=1" --data "motif[]=x" --data "action=simulate")
check_in "AN2 motif en tableau : page affichée" "HTTP200" "$r"; not_in "AN2b motif en tableau : pas d'erreur PHP (TypeError)" "Uncaught" "$r"
check_eq "AN3 aucun vol annulé" "$NV34" "$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE annule=1")"
rm -f "$CJ34"

echo "== 35. Traductions : paramètres remplacés en une seule passe (strtr, 09/12/2026) =="
# php35 '<code>' : config et langues chargées
php35(){ MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; require "/var/www/html/lang.php"; '"$1" 2>&1; }
VA35=$(php35 'echo VA_NAME;')
r=$(php35 'echo t_mail("password_too_short", ["min" => "{VA_NAME}"], "fr");')
check_eq "TR1 une valeur insérée n'est pas remplacée à nouveau ({VA_NAME} gardé tel quel)" "Le mot de passe doit contenir au moins {VA_NAME} caractères." "$r"
r=$(php35 'echo t_mail("password_too_short", ["min" => 8], "en");')
check_in "TR2 paramètre numérique remplacé (anglais)" " 8 " "$r"
not_in "TR2b plus de {min} dans le texte" "{min}" "$r"
r=$(php35 'echo lang_remplacer(":n / :nom / {VA_NAME} / {year}", ["n" => "A", "nom" => "B"]);')
check_eq "TR3 :nom n'est pas coupé par :n ; constantes et année remplacées" "A / B / $VA35 / $(date +%Y)" "$r"

echo "== 36. Mot de passe oublié : même réponse que l'adresse ait un compte ou non (09/12/2026) =="
php36(){ MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; require "/var/www/html/lang.php"; echo htmlspecialchars(t_mail("forgot_success_mail", [], "'"$1"'"));' 2>&1; }
sq "DELETE FROM rate_limits WHERE action IN ('forgot_password','forgot_global'); DELETE FROM password_resets WHERE email='inconnu36@example.invalid'"
r=$(curl -s -X POST "$BASE/pages/forgot_password.php?lang=fr" --data-urlencode "email=inconnu36@example.invalid")
check_in "MO1 adresse inconnue : message neutre (français)" "$(php36 fr)" "$r"
not_in "MO1b la page ne dit pas que l'adresse est inconnue" "inconnue" "$r"
check_in "MO1c le message neutre ne promet pas d'envoi à un compte certain" "Si un compte existe" "$r"
CJ36=$(mktemp)
curl -s -c "$CJ36" -o /dev/null "$BASE/pages/forgot_password.php?lang=en"
r=$(curl -s -b "$CJ36" -X POST "$BASE/pages/forgot_password.php" --data-urlencode "email=inconnu36@example.invalid")
check_in "MO2 adresse inconnue : message neutre (anglais)" "$(php36 en)" "$r"
not_in "MO2b pas de « Unknown email »" "Unknown email" "$r"
check_eq "MO3 aucun lien de réinitialisation créé pour une adresse inconnue" "0" "$(sq "SELECT COUNT(*) FROM password_resets WHERE email='inconnu36@example.invalid'")"
check_in "MO4 message neutre affiché en vert" 'class="alert success"' "$r"
curl -s -b "$CJ36" -o /dev/null -X POST "$BASE/pages/forgot_password.php" --data-urlencode "email=inconnu36@example.invalid"
r=$(curl -s -b "$CJ36" -X POST "$BASE/pages/forgot_password.php" --data-urlencode "email=inconnu36@example.invalid")
check_in "MO5 refus du limiteur (anglais) affiché en rouge, plus en vert" 'class="alert error"' "$r"
sq "DELETE FROM rate_limits WHERE action IN ('forgot_password','forgot_global')"
rm -f "$CJ36"

echo "== 37. Pages publiques (connexion, inscription, mot de passe oublié) : formulaire d'un autre site refusé (09/12/2026) =="
sq "DELETE FROM rate_limits WHERE action IN ('login','register','register_global','forgot_password','forgot_global'); DELETE FROM simaddon_tokens WHERE token='tok-ga37'; DELETE FROM PILOTES WHERE callsign='SKY9937' OR email='ga37@example.invalid'"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('SKY9937',1,'$HASH','Ga','Trente','ga37b@example.invalid',0,1)"
NP37=$(sq "SELECT COUNT(*) FROM PILOTES")
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Origin: https://evil.example" -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9937" --data-urlencode "password=mauvais37")
check_eq "GA1 connexion depuis un autre site : 403" "403" "$code"
check_eq "GA1b le refus n'use pas le quota de connexion" "0" "$(sq "SELECT COUNT(*) FROM rate_limits WHERE action='login'")"
LOGGA=$(docker exec simweb-web-test sh -c "tail -n 1 /var/www/html/scripts/logs/garde_origine.log 2>/dev/null")
check_in "GA1c refus écrit dans garde_origine.log (page, origine, hôte)" "Formulaire refuse : page=/login.php origine=https://evil.example hote=localhost:8080" "$LOGGA"
# en-têtes forgés (curl n'envoie pas un retour à la ligne dans un en-tête) : appel direct de la fonction, deux refus
NLGA=$(docker exec simweb-web-test sh -c "wc -l < /var/www/html/scripts/logs/garde_origine.log")
docker exec -u www-data simweb-web-test php -r 'require "/var/www/html/includes/garde_origine.php"; $_SERVER["SCRIPT_NAME"] = "/login.php";
garde_origine_journaliser(null, "https://evil.example/p?mdp=secret" . chr(10) . "FAUX1", "localhost:8080");
garde_origine_journaliser("https://evil.example" . chr(13) . chr(10) . "FAUX2", "", "localhost:8080" . chr(10) . "FAUX3");'
LOGGA=$(docker exec simweb-web-test sh -c "tail -n 2 /var/www/html/scripts/logs/garde_origine.log")
not_in "GA1d ni chemin ni paramètres du Referer dans le log" "mdp=secret" "$LOGGA"
check_eq "GA1e deux refus = deux lignes (pas de ligne injectée)" "$((NLGA + 2))" "$(docker exec simweb-web-test sh -c "wc -l < /var/www/html/scripts/logs/garde_origine.log")"
check_eq "GA1f aucune ligne ne commence par le texte injecté" "0" "$(docker exec simweb-web-test sh -c "grep -c '^FAUX' /var/www/html/scripts/logs/garde_origine.log")"
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Referer: https://evil.example/page" -X POST "$BASE/pages/register.php" --data-urlencode "t_form=$REGTOK" --data-urlencode "prenom=Ga" --data-urlencode "nom=Trente" --data-urlencode "email=ga37@example.invalid" --data-urlencode "motdepasse=Motdepasse37!" --data-urlencode "motdepasse2=Motdepasse37!")
check_eq "GA2 inscription depuis un autre site : 403" "403" "$code"
check_eq "GA2b aucun pilote créé" "$NP37" "$(sq "SELECT COUNT(*) FROM PILOTES")"
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Origin: null" -X POST "$BASE/pages/forgot_password.php" --data-urlencode "email=ga37b@example.invalid")
check_eq "GA3 mot de passe oublié avec Origin null : 403" "403" "$code"
check_eq "GA3b aucun lien de réinitialisation créé" "0" "$(sq "SELECT COUNT(*) FROM password_resets WHERE email='ga37b@example.invalid'")"
# Parcours réel de SimAddon : le navigateur ouvre login.php?token=...&redirect=http://127.0.0.1:port/simaddon-callback/, le pilote envoie le formulaire du site
CB37="http://127.0.0.1:50999/simaddon-callback/?token=tok-ga37"
CJ37=$(mktemp)
pg=$(curl -s -c "$CJ37" -G "$BASE/login.php" --data-urlencode "token=tok-ga37" --data-urlencode "redirect=$CB37")
check_in "GA4 page de connexion : jeton de SimAddon repris dans le formulaire" 'name="token" value="tok-ga37"' "$pg"
loc=$(curl -s -b "$CJ37" -o /dev/null -w '%{http_code} %{redirect_url}' -H "Origin: $BASE" -H "Referer: $BASE/login.php?token=tok-ga37" -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9937" --data-urlencode "password=testpw" --data-urlencode "token=tok-ga37" --data-urlencode "redirect=$CB37")
check_eq "GA4b connexion SimAddon depuis le site : renvoi vers SimAddon" "302 $CB37" "$loc"
check_eq "GA4c jeton de SimAddon enregistré" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-ga37'")"
loc=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9937" --data-urlencode "password=testpw")
check_eq "GA5 sans Origin ni Referer (navigateur ancien) : connexion acceptée" "302" "$loc"
r=$(curl -s -H "Origin: $BASE" -X POST "$BASE/pages/forgot_password.php?lang=fr" --data-urlencode "email=inconnu37@example.invalid")
check_in "GA6 mot de passe oublié depuis le site : traité (message neutre)" "Si un compte existe" "$r"
r=$(curl -s -H "Origin: $BASE" -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=$REGTOK" --data-urlencode "prenom=Ga" --data-urlencode "nom=Trente" --data-urlencode "email=ga37@example.invalid" --data-urlencode "motdepasse=Motdepasse37!" --data-urlencode "motdepasse2=Motdepasse37!")
check_eq "GA7 inscription depuis le site : pilote créé" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='ga37@example.invalid'")"
sq "DELETE FROM rate_limits WHERE action IN ('login','register','register_global','forgot_password','forgot_global'); DELETE FROM simaddon_tokens WHERE token='tok-ga37'; DELETE FROM password_resets WHERE email='ga37b@example.invalid'; DELETE FROM PILOTES WHERE callsign='SKY9937' OR email='ga37@example.invalid'"
rm -f "$CJ37"

echo "== 38. Prénom et nom des pilotes : 50 caractères au plus, une seule ligne (09/12/2026) =="
sq "DELETE FROM rate_limits WHERE action IN ('login','register','register_global'); DELETE FROM PILOTES WHERE callsign IN ('SKY9938','SKY9939') OR email LIKE 'np38%@example.invalid'"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('SKY9938',1,'$HASH','Admin','Trente','np38a@example.invalid',1,1),('SKY9939',1,'$HASH','Cible','Trente','np38c@example.invalid',0,1)"
L51=$(printf 'a%.0s' $(seq 1 51))
reg38(){ curl -s -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=$REGTOK" --data-urlencode "prenom=$1" --data-urlencode "nom=$2" --data-urlencode "email=$3" --data-urlencode "motdepasse=Motdepasse38!" --data-urlencode "motdepasse2=Motdepasse38!"; }
r=$(reg38 "$L51" "Dupont" np38a1@example.invalid)
check_in "NP1 inscription : prénom de 51 caractères refusé" "Le prénom et le nom font au plus 50 caractères" "$r"
check_eq "NP1b aucun pilote créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='np38a1@example.invalid'")"
r=$(reg38 "Jean" "$(printf 'Dupont\nBcc: x@example.invalid')" np38a2@example.invalid)
check_in "NP2 inscription : nom sur deux lignes refusé" "sur une seule ligne" "$r"
check_eq "NP2b aucun pilote créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='np38a2@example.invalid'")"
r=$(curl -s -w ' HTTP%{http_code}' -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=$REGTOK" --data "prenom[]=x" --data "nom=Dupont" --data "email=np38a3@example.invalid" --data "motdepasse=Motdepasse38!" --data "motdepasse2=Motdepasse38!")
check_in "NP3 inscription : prénom envoyé en tableau, page affichée" "HTTP200" "$r"; not_in "NP3b pas d'erreur PHP" "Uncaught" "$r"
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global')"
# é déjà encodé (%C3%A9) : curl sous Windows transmet mal un argument accentué
curl -s -o /dev/null -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=$REGTOK" --data "prenom=$(printf '%%C3%%A9%.0s' $(seq 1 50))" --data "nom=Dupont" --data "email=np38a4@example.invalid" --data "motdepasse=Motdepasse38!" --data "motdepasse2=Motdepasse38!"
check_eq "NP4 inscription : 50 lettres accentuées acceptées (caractères, pas octets)" "50 $(printf 'C3A9%.0s' $(seq 1 50))" "$(sq "SELECT CONCAT(CHAR_LENGTH(prenom),' ',HEX(prenom)) FROM PILOTES WHERE email='np38a4@example.invalid'")"
CJ38=$(mktemp)
curl -s -c "$CJ38" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9938" --data-urlencode "password=testpw"
CIB38=$(sq "SELECT id FROM PILOTES WHERE callsign='SKY9939'")
adm38(){ curl -s -b "$CJ38" -w ' HTTP%{http_code}' -X POST "$BASE/admin/admin_gestion_pilotes.php?lang=fr" --data-urlencode "pilote_id=$CIB38" --data-urlencode "update=1" --data-urlencode "prenom=$1" --data-urlencode "nom=$2" --data-urlencode "email=np38c@example.invalid" --data-urlencode "actif=1" --data-urlencode "grade_id=1"; }
r=$(adm38 "Cible" "$L51")
check_in "NP5 admin : nom de 51 caractères refusé" "Prénom ou nom refusé" "$r"; not_in "NP5b pas d'erreur PHP" "Uncaught" "$r"
check_eq "NP5c nom inchangé en base" "Trente" "$(sq "SELECT nom FROM PILOTES WHERE id=$CIB38")"
r=$(adm38 "$(printf 'Ci\rble')" "Trente")
check_in "NP6 admin : retour chariot refusé" "Prénom ou nom refusé" "$r"
r=$(adm38 "Cibleok" "Trente")
check_eq "NP7 admin : nom correct enregistré" "Cibleok" "$(sq "SELECT prenom FROM PILOTES WHERE id=$CIB38")"
# nom déjà en base avec une tabulation (ancien code) : renvoyé tel quel, il ne bloque pas la désactivation du pilote (testeur, 09/12/2026)
sq "UPDATE PILOTES SET nom=CONCAT('Tren',CHAR(9),'te'), actif=1 WHERE id=$CIB38"
r=$(curl -s -b "$CJ38" -X POST "$BASE/admin/admin_gestion_pilotes.php?lang=fr" --data "pilote_id=$CIB38" --data "update=1" --data "prenom=Cibleok" --data "nom=Tren%09te" --data "email=np38c@example.invalid" --data "grade_id=1")
check_eq "NP8 nom ancien non modifié (tabulation) : pilote désactivé quand même" "0" "$(sq "SELECT actif FROM PILOTES WHERE id=$CIB38")"
sq "DELETE FROM rate_limits WHERE action IN ('login','register','register_global'); DELETE FROM PILOTES WHERE callsign IN ('SKY9938','SKY9939') OR email LIKE 'np38%@example.invalid'"
rm -f "$CJ38"

echo "== 39. Crash : assurance 90 % sur la maintenance crash, note 2 à ×5, coût du crash sur le bon avion (11/12/2026) =="
# Cas réel : crash de SKY2802 sur F-ONCR le 09/12, maintenance crash de 78 000 payée à 100 %. Autonome : jeton et avions remis à zéro ici.
P39=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST01'")
sq "DELETE FROM simaddon_tokens WHERE token='token-39'; INSERT INTO simaddon_tokens (user_id, token, expires_at) VALUES ($P39,'token-39',NULL)"
sq "DELETE FROM VARIABLES_CONFIG WHERE nom='multiplicateur_crash'; INSERT INTO VARIABLES_CONFIG (nom, valeur) VALUES ('multiplicateur_crash','3')"
sq "DELETE FROM Live_FLIGHTS; UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0, reservee=0, compteur_immo=0, actif=1 WHERE immat IN ('F-TEST1','F-TEST2')"
A39_1=$(sq "SELECT id FROM FLOTTE WHERE immat='F-TEST1'"); A39_2=$(sq "SELECT id FROM FLOTTE WHERE immat='F-TEST2'")
# repart de zéro pour ces deux avions : dépenses de maintenance par id d'avion ou par vol de l'avion
sq "DELETE FROM finances_depenses WHERE type IN ('maintenance','maintenance_crash','maintenance_retro') AND (reference_id IN ($A39_1,$A39_2) OR reference_id IN (SELECT id FROM CARNET_DE_VOL_GENERAL WHERE appareil_id IN ($A39_1,$A39_2)))"
# Crash envoyé par SimAddon (F-TEST1, Cessna 172, cout_maintenance 500) : 500 × 3 × 10 % = 150,00
r=$(curl -s -X POST "$BASE/api/api_import_vol_direct.php" --data "callsign=TEST01" --data "immatriculation=F-TEST1" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" \
  --data "departure_fuel=539" --data "arrival_fuel=400" --data "departure_time=2026-07-01T10:00" --data "arrival_time=2026-07-01T11:00" --data "payload=0" --data "note_du_vol=1" --data "mission=Vol%20Libre" --data "session_token=token-39")
check_in "CR1 crash envoyé par SimAddon : vol accepté" '"status":"success"' "$r"
V39=$(sq "SELECT id FROM CARNET_DE_VOL_GENERAL WHERE appareil_id=$A39_1 AND fuel_depart=539 AND note_du_vol=1 ORDER BY id DESC LIMIT 1")
check_eq "CR2 maintenance crash à 10 % (assurance 90 %) : 500 × 3 × 0,1" "150.00" "$(sq "SELECT montant FROM finances_depenses WHERE type='maintenance_crash' AND reference_id=$V39")"
check_in "CR3 libellé de la dépense : assurance indiquée" "assurance 90 %" "$(sq "SELECT commentaire FROM finances_depenses WHERE type='maintenance_crash' AND reference_id=$V39")"
check_eq "CR3b même coût dans l'historique de maintenance de l'avion" "150.00" "$(sq "SELECT cout FROM MAINTENANCES_LOG WHERE appareil_id=$A39_1 AND type_maintenance='crash' ORDER BY id DESC LIMIT 1")"
# Crash enregistré autrement (saisie manuelle) : le cron de nuit facture la maintenance crash (F-TEST2, PA-44, 1500) : 1500 × 3 × 10 % = 450,00
sq "UPDATE FLOTTE SET status=2, compteur_immo=0, etat=0 WHERE id=$A39_2"
timeout 60 docker exec -e SIMWEB_MAIL_SUMMARY=0 simweb-web-test sh -c 'cd /var/www/html && php scripts/maintenance.php' >/dev/null 2>&1
check_eq "CR4 cron maintenance : crash à 10 % (assurance 90 %) : 1500 × 3 × 0,1" "450.00" "$(sq "SELECT montant FROM finances_depenses WHERE type='maintenance_crash' AND reference_id=$A39_2 ORDER BY id DESC LIMIT 1")"
check_in "CR4b libellé du cron : assurance indiquée" "assurance 90 %" "$(sq "SELECT commentaire FROM finances_depenses WHERE type='maintenance_crash' AND reference_id=$A39_2 ORDER BY id DESC LIMIT 1")"
# Note 2 : coût appareil ×5 (au lieu de ×50, plus cher qu'un crash à ×10)
php39(){ docker exec -i simweb-web-test sh -c 'cd /var/www/html && php'; }
check_eq "CR5 coef_note(2) = 5, crash (note 1) toujours ×10" "5 10" "$(printf '%s' '<?php require "includes/calcul_cout.php"; $d2 = calculerDetailRevenuVol(0, "01:00:00", 100, 1, 0, 2, 100); $d1 = calculerDetailRevenuVol(0, "01:00:00", 100, 1, 0, 1, 100); echo $d2["coef_cout_appareil"], " ", $d1["coef_cout_appareil"];' | php39 2>&1)"
# Trésorier : coût de maintenance par avion. Le crash de SimAddon est rangé par id de vol, celui du cron par id d'avion
cm39(){ printf '%s' "<?php require 'includes/db_connect.php'; require 'includes/log_func.php'; require 'includes/fonctions_maintenance.php'; echo \$pdo->query(\"SELECT \" . sqlCoutMaintenanceAvion('f') . \" FROM FLOTTE f WHERE f.immat='$1'\")->fetchColumn();" | php39 2>&1; }
check_eq "CR6 Trésorier : crash envoyé par SimAddon compté sur son avion (F-TEST1)" "150.00" "$(cm39 F-TEST1)"
check_eq "CR6b Trésorier : crash facturé par le cron compté sur son avion (F-TEST2)" "450.00" "$(cm39 F-TEST2)"
# Vol annulé par un admin : sa maintenance crash est remboursée (annulation_vol), elle ne compte plus sur l'avion
sq "UPDATE CARNET_DE_VOL_GENERAL SET annule=1 WHERE id=$V39"
check_eq "CR7 Trésorier : crash d'un vol annulé plus compté" "0.00" "$(cm39 F-TEST1)"
sq "UPDATE CARNET_DE_VOL_GENERAL SET annule=0 WHERE id=$V39"
CJ39=$(mktemp)
curl -s -c "$CJ39" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
r=$(curl -s -b "$CJ39" -w ' HTTP%{http_code}' "$BASE/pages/tresorier.php?lang=fr")
check_in "CR8 page du Trésorier affichée" "HTTP200" "$r"; not_in "CR8b pas d'erreur PHP" "Fatal error" "$r"; not_in "CR8c pas d'erreur SQL" "SQLSTATE" "$r"
# Données réelles : lignes du même avion ou d'un autre, anciens libellés (100 %), avion et vol aux ids qui se croisent
sq "INSERT INTO finances_depenses (date,type,montant,reference_id,reference_type,commentaire) VALUES (NOW(),'maintenance_crash',999,$V39,'maintenance_crash','Immat: F-AUTRE, Pilote: SYSTEM, Type: maintenance_crash | autre avion dont l id vaut l id du vol'), (NOW(),'maintenance_crash',300,$V39,'maintenance_crash','Immat: F-TEST1, Pilote: TEST01, Type: maintenance_crash | Maintenance crash (×3) — F-TEST1 (Cessna 172)'), (NOW(),'maintenance',40,$A39_1,'maintenance','Immat: F-TEST1, Pilote: SYSTEM, Type: maintenance | usure'), (NOW(),'maintenance',77,$V39,'maintenance','Immat: F-AUTRE, Pilote: SYSTEM, Type: maintenance | usure d un autre avion dont l id vaut l id du vol')"
check_eq "CR9 Trésorier : 150 (crash du vol) + 300 (ancien libellé, 100 %) + 40 (usure) ; 999 et 77 (autre avion à l'id égal à l'id du vol) ignorés" "490.00" "$(cm39 F-TEST1)"
check_eq "CR9b Trésorier : le crash du vol de F-TEST1 ne se reporte pas sur F-TEST2" "450.00" "$(cm39 F-TEST2)"
# La page elle-même (pas seulement la fonction) : un crash énorme sur F-TEST1 le place en tête des « gouffres »
sq "INSERT INTO finances_depenses (date,type,montant,reference_id,reference_type,commentaire) VALUES (NOW(),'maintenance_crash',8765000,$V39,'maintenance_crash','Immat: F-TEST1, Pilote: TEST01, Type: maintenance_crash | test39 page')"
CP39=$(mktemp)
curl -s -c "$CP39" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
r=$(curl -s -b "$CP39" "$BASE/pages/tresorier.php?lang=fr" | tr -d '\n' | sed 's/&nbsp;/ /g; s/\xc2\xa0/ /g')
check_in "CR9c page Trésorier : le crash du vol (8 765 000 + 150 + 300 + 40) est dans les dépenses de F-TEST1" "8 765 490 €" "$r"
rm -f "$CP39"
sq "DELETE FROM finances_depenses WHERE montant=8765000 AND reference_id=$V39"
# Annulation réelle par le super-admin : le remboursement reprend le montant à 10 %, l'avion n'est plus chargé du crash
sq "DELETE FROM finances_depenses WHERE montant IN (999,300,77) AND reference_id=$V39 AND type IN ('maintenance_crash','maintenance'); DELETE FROM finances_depenses WHERE type='maintenance' AND montant=40 AND reference_id=$A39_1"
# super-admin du config.ini de test, créé s'il manque (section 34 pas forcément jouée avant)
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) SELECT 'SKY0707',1,'$HASH','Super','Admin','sup@example.invalid',1,1 FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM PILOTES WHERE callsign='SKY0707')"
sq "UPDATE PILOTES SET password='$HASH', actif=1, admin=1 WHERE callsign='SKY0707'; DELETE FROM rate_limits WHERE action='login'"
CK39=$(mktemp)
curl -s -c "$CK39" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=SKY0707" --data-urlencode "password=testpw"
TOK39=$(curl -s -b "$CK39" -c "$CK39" -X POST "$BASE/admin/admin_annulation_vol.php?lang=fr" --data "vol_id=$V39" --data "motif=test39" --data "action=simulate" | grep -o 'name="csrf_token" value="[0-9a-f]*"' | head -1 | sed 's/.*value="//;s/"//')
curl -s -b "$CK39" -o /dev/null -X POST "$BASE/admin/admin_annulation_vol.php?lang=fr" --data "vol_id=$V39" --data "motif=test39" --data "action=cancel" --data "confirm_cancel=1" --data "csrf_token=$TOK39"
check_eq "CR10 annulation du vol crashé : vol annulé" "1" "$(sq "SELECT annule FROM CARNET_DE_VOL_GENERAL WHERE id=$V39")"
check_eq "CR10b remboursement = -150 (10 % payé, pas 100 %)" "-150.00" "$(sq "SELECT montant FROM finances_depenses WHERE type='annulation_vol' AND reference_id=$V39 ORDER BY id DESC LIMIT 1")"
check_eq "CR10c Trésorier : plus de crash sur F-TEST1 après annulation" "0.00" "$(cm39 F-TEST1)"
rm -f "$CK39"
rm -f "$CJ39"
sq "DELETE FROM simaddon_tokens WHERE token='token-39'; UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, compteur_immo=0 WHERE id IN ($A39_1,$A39_2)"

echo "== 40. .htaccess : copies de config.ini et sauvegardes d'éditeur refusées (13/12/2026) =="
# Quota mail de noreply@ dépassé (11-12/12) sans envoi du site : une copie de config.ini lisible par le web
# (config.ini.old, config.ini~) n'était pas bloquée, la règle ne visait que les noms finissant par .ini.
# Le conteneur simweb-web-test a AllowOverride None (le .htaccess n'y est pas appliqué) : un Apache à part,
# réglé comme la prod (AllowOverride All, HTTPS vu comme actif), sert une copie du .htaccess et des fichiers de test.
W40=$(docker inspect simweb-web-test -f '{{.Config.Image}}')
D40=$(mktemp -d); mkdir -p "$D40/pages" "$D40/includes" "$D40/css"
cp ../.htaccess "$D40/.htaccess"; cp ../css/styles.css "$D40/css/styles.css"
printf '<?php echo "ok40";\n' > "$D40/pages/page40.php"
F40="config.ini config.ini.old config.ini~ config_old.ini.txt pages/config.ini.save includes/mail_utils.php~ pages/about.php.swp pages/x.orig pages/x.tmp"
for f in $F40; do printf 'password = secret40\n' > "$D40/$f"; done
docker rm -f simweb-htaccess-test >/dev/null 2>&1
MSYS_NO_PATHCONV=1 docker run -d --name simweb-htaccess-test -p 8089:80 -v "$(cd "$D40" && pwd -W 2>/dev/null || pwd):/var/www/html:ro" "$W40" \
  sh -c "sed -i 's/AllowOverride None/AllowOverride All/' /etc/apache2/apache2.conf && echo 'SetEnvIf Request_URI .* HTTPS=on' > /etc/apache2/conf-enabled/https40.conf && apache2-foreground" >/dev/null
for i in $(seq 1 20); do curl -s -o /dev/null "http://localhost:8089/css/styles.css" && break; sleep 0.5; done
for f in $F40; do
  code=$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:8089/$f")
  check_eq "HT1 $f : 403" "403" "$code"
done
# non-régression : page PHP et feuille de style toujours servies, pas de redirection en boucle
check_eq "HT2 page PHP toujours servie" "ok40" "$(curl -s "http://localhost:8089/pages/page40.php")"
check_eq "HT2 css/styles.css toujours servi (200)" "200" "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:8089/css/styles.css")"
docker rm -f simweb-htaccess-test >/dev/null 2>&1; rm -rf "$D40"

echo "== 41. Admin → Flotte : colonne État, bandeau « À traiter », recherche et menu d'actions (13/12/2026) =="
# JF : page mal faite, lien « Contrôle effectué » coupé même sur un écran de 32 pouces.
sq "DELETE FROM PILOTES WHERE callsign='TSTFLT'"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('TSTFLT',1,'$HASH','Flotte','Admin','flt@example.invalid',1,1)"
C41=$(mktemp)
curl -s -c "$C41" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTFLT" --data-urlencode "password=testpw"
id41(){ sq "SELECT id FROM FLOTTE WHERE immat='$1'"; }
# F-TEST1 crash (1re nuit passée), F-TEST2 contrôle à faire, F-TEST3 réservé, F-TEST4 en vol
sq "UPDATE FLOTTE SET status=2, compteur_immo=1, controle_a_faire=0, en_vol=0, reservee=0 WHERE immat='F-TEST1'"
sq "UPDATE FLOTTE SET status=0, compteur_immo=0, controle_a_faire=1, en_vol=0, reservee=0 WHERE immat='F-TEST2'"
sq "UPDATE FLOTTE SET status=0, compteur_immo=0, controle_a_faire=0, en_vol=0, reservee=1 WHERE immat='F-TEST3'"
sq "UPDATE FLOTTE SET status=0, compteur_immo=0, controle_a_faire=0, en_vol=1, reservee=0 WHERE immat='F-TEST4'"
r=$(curl -s -b "$C41" "$BASE/admin/admin_flotte.php?lang=fr")
etat41(){ printf '%s' "$r" | tr -d '\r\n' | grep -o "data-immat=\"$1\"[^>]*data-etat=\"[a-z]*\"" | grep -o 'data-etat="[a-z]*"' | head -1; }
check_eq "FL1 F-TEST1 crash : état maintenance" 'data-etat="maint"' "$(etat41 F-TEST1)"
check_eq "FL2 F-TEST2 : état contrôle à faire" 'data-etat="controle"' "$(etat41 F-TEST2)"
check_eq "FL3 F-TEST3 : état réservé" 'data-etat="reserve"' "$(etat41 F-TEST3)"
check_eq "FL4 F-TEST4 : état en vol" 'data-etat="vol"' "$(etat41 F-TEST4)"
check_in "FL5 libellés des états" "Réservé</span>" "$r"
check_in "FL5b colonne État" ">État</button>" "$r"
traiter=$(printf '%s' "$r" | sed -n '/id="flotteATraiter"/,/<\/section>/p')
check_in "FL6 bandeau : F-TEST2 avec le bouton Contrôle effectué" "data-action=\"controle_ok\" data-id=\"$(id41 F-TEST2)\"" "$traiter"
check_in "FL6b bandeau : F-TEST1 en maintenance, sortie dans 3 nuits" "Sortie de maintenance prévue dans 3 nuits" "$traiter"
not_in "FL6c bandeau : pas l'appareil réservé" ">F-TEST3<" "$traiter"
check_in "FL7 menu : vente de F-TEST1 (POST par le formulaire caché)" "data-action=\"vendre\" data-id=\"$(id41 F-TEST1)\"" "$r"
check_in "FL7b menu : lien vers le carnet de l'avion" "../pages/carnet_avion.php?id=$(id41 F-TEST4)" "$r"
check_in "FL7c formulaire caché de vente toujours là" 'id="venteForm"' "$r"
check_in "FL8 recherche et filtres" 'id="flotteRecherche"' "$r"
not_in "FL9 plus de tableau à colonnes égales (table-skywings) sur la page" 'class="table-skywings"' "$r"
check_in "FL10 achat replié par défaut" '<details class="flotte-adm-achat">' "$r"
r=$(curl -s -b "$C41" -H "Origin: $BASE" -X POST "$BASE/admin/admin_flotte.php" --data-urlencode "action=acheter" --data-urlencode "immat=")
check_in "FL10b achat refusé : formulaire ouvert pour voir l'erreur" '<details class="flotte-adm-achat" open>' "$r"
r=$(curl -s -b "$C41" "$BASE/admin/admin_flotte.php?lang=en")
check_in "FL11 anglais : état en vol" "In flight</span>" "$r"
r=$(curl -s -b "$C41" "$BASE/admin/admin_flotte.php?lang=es")
check_in "FL11b espagnol : état réservé" "Reservado</span>" "$r"
curl -s -b "$C41" -o /dev/null "$BASE/admin/admin_flotte.php?lang=fr"
sq "UPDATE FLOTTE SET status=0, etat=100, compteur_immo=0, controle_a_faire=0, en_vol=0, reservee=0 WHERE immat IN ('F-TEST1','F-TEST2','F-TEST3','F-TEST4')"
sq "DELETE FROM PILOTES WHERE callsign='TSTFLT'"; rm -f "$C41"

echo "== 42. Crédit d'un appareil : durée en années et mensualités restantes sur le total (13/12/2026) =="
# JF : « 14 mensualités » (Trésorier) contre « Années crédit 19 » (Flotte) pour F-OMYR, pris pour une incohérence.
sq "DELETE FROM PILOTES WHERE callsign='TSTCRD'"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('TSTCRD',1,'$HASH','Credit','Test','crd@example.invalid',0,1)"
C42=$(mktemp)
curl -s -c "$C42" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TSTCRD" --data-urlencode "password=testpw"
sq "UPDATE FLOTTE SET mode_achat='credit', nb_annees_credit=19, nb_mois_restants=14, remboursement=14602.31, reste_a_payer=203160.38 WHERE immat='F-TEST1'"
r=$(curl -s -b "$C42" "$BASE/pages/tresorier.php?lang=fr")
check_in "CD1 trésorier : 14 mensualités sur 228" "<td>14 / 228</td>" "$r"
r=$(curl -s -b "$C42" "$BASE/pages/fleet.php?lang=fr")
check_in "CD2 flotte : durée du crédit en années" 'Dur\u00e9e du cr\u00e9dit&quot;:&quot;19 ans&quot;' "$r"
check_in "CD3 flotte : mensualités restantes sur le total" "14 \/ 228" "$r"
r=$(curl -s -b "$C42" "$BASE/pages/fleet.php?lang=en")
check_in "CD4 anglais : 19 years" "19 years" "$r"
curl -s -b "$C42" -o /dev/null "$BASE/pages/fleet.php?lang=fr"
sq "UPDATE FLOTTE SET mode_achat='comptant', nb_annees_credit=0, nb_mois_restants=0, remboursement=0, reste_a_payer=0 WHERE immat='F-TEST1'"
sq "DELETE FROM PILOTES WHERE callsign='TSTCRD'"; rm -f "$C42"

echo
echo "== 43. Carburant à l'arrivée à 0 (crash, panne sèche) accepté ; départ ou consommation à 0 refusés (16/12/2026) =="
# Cas réel (JF, 16/12/2026) : crash, SimAddon envoie arrival_fuel=0 ; refusé (« carburant départ, arrivée et consommation à 0 »)
# alors qu'un seul chiffre valait 0. Requête au format de SimAddon 6.1.3 (décimales, note 1 = crash).
P43=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST01'")
sq "DELETE FROM simaddon_tokens WHERE token='token-43'; INSERT INTO simaddon_tokens (user_id, token, expires_at) VALUES ($P43,'token-43',NULL)"
sq "DELETE FROM Live_FLIGHTS; UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0, reservee=0, compteur_immo=0, actif=1 WHERE immat='F-TEST1'"
# vol43 <fuel départ> <fuel arrivée> <jour> <note>
vol43(){ curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" --data "callsign=TEST01" --data "immatriculation=F-TEST1" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" \
  --data "departure_fuel=$1" --data "arrival_fuel=$2" --data "departure_time=$3T20:48:57" --data "arrival_time=$3T21:41:46" --data "payload=360.00" --data "note_du_vol=$4" \
  --data "mission=Vol%20Libre" --data-urlencode "commentaire=CF43 Landing speed : 0,00 Knts (F.R. V6.1.3)" --data "stall_ok=0" --data "engine_cut_ok=0" --data "session_token=token-43"; }
sq "UPDATE FLOTTE SET localisation='$DEP1', fuel_restant=400, dernier_utilisateur=NULL WHERE immat='F-TEST1'"
r=$(vol43 57.00 0.00 2026-07-02 1.00)
check_in "CF1 crash, carburant à l'arrivée à 0 : vol accepté" '"status":"success"' "$r"
check_eq "CF1b vol enregistré avec 57 → 0" "57.00 0.00" "$(sq "SELECT CONCAT(fuel_depart,' ',fuel_arrivee) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P43 AND fuel_depart=57 ORDER BY id DESC LIMIT 1")"
# testeur (16/12/2026) : suite du parcours après le crash (flotte, maintenance crash, pas de rejet)
check_eq "CF1c flotte : carburant restant de l'avion à 0" "0" "$(sq "SELECT fuel_restant FROM FLOTTE WHERE immat='F-TEST1'")"
check_eq "CF1f flotte : avion posé à l'aéroport d'arrivée du crash" "$ARR1" "$(sq "SELECT localisation FROM FLOTTE WHERE immat='F-TEST1'")"
check_eq "CF1g flotte : dernier utilisateur = le pilote du crash" "$P43" "$(sq "SELECT IFNULL(dernier_utilisateur,'NULL') FROM FLOTTE WHERE immat='F-TEST1'")"
check_eq "CF1d note 1 avec arrivée à 0 : avion en maintenance crash (status=2)" "2" "$(sq "SELECT status FROM FLOTTE WHERE immat='F-TEST1'")"
check_eq "CF1e aucun rejet enregistré pour le vol du crash" "0" "$(sq "SELECT COUNT(*) FROM VOLS_REJETES WHERE commentaire LIKE 'CF43%' AND departure_fuel=57")"
sq "UPDATE FLOTTE SET status=0, etat=100, compteur_immo=0 WHERE immat='F-TEST1'"
N43=$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P43")
r=$(vol43 0.00 0.00 2026-07-03 8.00)
check_in "CF2 carburant au départ à 0 : refusé (JSON : accents échappés)" "ou consommation" "$r"
r=$(vol43 500.00 500.00 2026-07-04 8.00)
check_in "CF3 consommation à 0 (départ = arrivée) : refusé" "ou consommation" "$r"
check_in "CF3b refus en HTTP 422 (SimAddon garde le vol)" "HTTP422" "$r"
check_eq "CF3c aucun vol ajouté au carnet par CF2 et CF3" "$N43" "$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P43")"
r=$(vol43 520.00 410.00 2026-07-05 8.00)
check_in "CF4 vol normal : toujours accepté" '"status":"success"' "$r"
# testeur : même crash envoyé par SimAddon 6.1.1 / 6.1.2 sous Windows FR (heure ToShortTimeString « 20:48 », note « 1,00 »)
sq "UPDATE FLOTTE SET status=0, etat=100, compteur_immo=0 WHERE immat='F-TEST1'"
r=$(curl -s -w ' HTTP%{http_code}' -X POST "$BASE/api/api_import_vol_direct.php" --data "callsign=TEST01" --data "immatriculation=F-TEST1" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" \
  --data "departure_fuel=58.00" --data "arrival_fuel=0.00" --data "departure_time=20:48" --data "arrival_time=21:41" --data "payload=360.00" --data-urlencode "note_du_vol=1,00" \
  --data "mission=Vol%20Libre" --data-urlencode "commentaire=CF43 Landing speed : 0,00 Knts (F.R. V6.1.2)" --data "stall_ok=0" --data "engine_cut_ok=0" --data "tracegps=" --data "session_token=token-43")
check_in "CF7 crash en 6.1.2 (Windows FR), arrivée 0.00 : vol accepté" '"status":"success"' "$r"
check_eq "CF7b note 1 enregistrée (crash), carburant 58 → 0" "58.00 0.00 1" "$(sq "SELECT CONCAT(fuel_depart,' ',fuel_arrivee,' ',note_du_vol) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P43 AND fuel_depart=58 ORDER BY id DESC LIMIT 1")"
sq "UPDATE FLOTTE SET status=0, etat=100, compteur_immo=0 WHERE immat='F-TEST1'"
# valeur illisible : floatval donne 0 ; refusée avant le 16/12 (arrivée à 0), elle doit le rester
N43=$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P43")
r=$(vol43 530.00 abc 2026-07-06 8.00)
check_in "CF8 carburant à l'arrivée illisible (« abc ») : refusé" "illisible" "$r"
check_eq "CF8b aucun vol ajouté au carnet" "$N43" "$(sq "SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P43")"
sq "UPDATE FLOTTE SET localisation='$DEP1', fuel_restant=400 WHERE immat='F-TEST1'"
r=$(vol43 531.00 "0,00" 2026-07-07 8.00)
check_in "CF8c « 0,00 » (virgule) : lu comme 0, accepté" '"status":"success"' "$r"
# testeur : panne sèche sans crash (note 8) : l'avion est bien posé à l'arrivée, 0 kg, et reste disponible
check_eq "CF8d panne sèche (note 8) : flotte à l'arrivée, 0 kg, status 0" "0 $ARR1 0" "$(sq "SELECT CONCAT(fuel_restant,' ',localisation,' ',status) FROM FLOTTE WHERE immat='F-TEST1'")"
sq "UPDATE FLOTTE SET status=0, etat=100, compteur_immo=0 WHERE immat='F-TEST1'"
# saisie manuelle : même règle
CJ43=$(mktemp)
curl -s -c "$CJ43" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
D43=$(date -d '-1 day' +%Y-%m-%d)
sm43(){ curl -s -b "$CJ43" -c "$CJ43" -o /dev/null "$BASE/pages/saisie_manuelle.php?lang=fr"
  curl -s -b "$CJ43" -X POST "$BASE/pages/saisie_manuelle.php" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1" \
  --data-urlencode "departure_icao=$DEP1" --data-urlencode "arrival_icao=$ARR1" --data-urlencode "departure_fuel=$1" --data-urlencode "arrival_fuel=$2" \
  --data-urlencode "departure_datetime=${D43}T$3" --data-urlencode "arrival_datetime=${D43}T$4" --data-urlencode "payload=0" \
  --data-urlencode "note_du_vol=8" --data-urlencode "mission=Vol Libre" --data-urlencode "commentaire=CF43SM"; }
sq "UPDATE FLOTTE SET localisation='$DEP1', fuel_restant=400 WHERE immat='F-TEST1'"
r=$(sm43 61 0 06:00 07:00)
check_in "CF5 saisie manuelle, arrivée à 0 : vol ajouté" "Vol ajouté avec succès" "$r"
not_in "CF5b saisie manuelle, arrivée à 0 : pas de rejet carburant" "consommation à 0" "$r"
check_eq "CF5c saisie manuelle, arrivée à 0 : flotte mise à jour (0 kg, à l'arrivée)" "0 $ARR1" "$(sq "SELECT CONCAT(fuel_restant,' ',localisation) FROM FLOTTE WHERE immat='F-TEST1'")"
r=$(sm43 470 abc 10:00 11:00)
check_in "CF9 saisie manuelle, carburant à l'arrivée illisible : refusé par le formulaire" "Carburant à l&#039;arrivée invalide." "$r"
r=$(sm43 450 450 08:00 09:00)
check_in "CF6 saisie manuelle, consommation à 0 : refusé" "Vol rejeté : carburant au départ ou consommation à 0" "$r"
rm -f "$CJ43"
sq "DELETE FROM VOLS_REJETES WHERE commentaire LIKE 'CF43%'; DELETE FROM simaddon_tokens WHERE token='token-43'; UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, en_vol=0, compteur_immo=0 WHERE immat='F-TEST1'"

echo "== 44. Détails d'un vol : commentaire (Pirep) en bloc pleine largeur, événements du vol en tableau heure / événement (22/12/2026) =="
# SimAddon écrit le texte du pilote, puis « Événements du vol : » et un événement par ligne (CRLF) ; le HTML écrasait les retours à la ligne
# JSON envoyé par fichier : curl.exe (Windows) enverrait les accents en page de code locale, JSON invalide
fd44(){ printf '%s' "$1" > _fd44.json; curl -s -X POST "$BASE/includes/flight_details_table.php" --data-urlencode "details@_fd44.json"; rm -f _fd44.json; }
r=$(fd44 '{"Date vol":"21-12-2026","Pirep":"Landing speed : 74,81 Knts\r\nTakeoff weight : 3601,59 Kg\r\nÉvénements du vol :\r\n21/12/2026 22:06 — Coupure moteur 2\r\n21/12/2026 22:14 — Redémarrage moteur 2\r\n21/12/2026 22:28 — Décrochage — Vs 132 kt (volets sortis)\r\n21/12/2026 22:29 — Arrêt moteurs <b>x</b>"}')
check_in "FD0 la réponse est bien le tableau des détails" 'class="fd-table"' "$r"
check_eq "FD1 un tableau de 4 événements (une ligne par événement)" "4" "$(printf '%s' "$r" | grep -c 'class="fd-event-time"')"
check_in "FD2 heure de l'événement : JJ/MM HH:mm" '<td class="fd-event-time">21/12 22:06</td><td>Coupure moteur 2</td>' "$r"
check_in "FD3 le tiret long du texte de l'événement est conservé" "Décrochage — Vs 132 kt (volets sortis)" "$r"
check_in "FD4 le titre « Événements du vol » est affiché (sans les deux-points)" '<p class="fd-events-title">Événements du vol</p>' "$r"
check_in "FD5 le texte du pilote reste dans le bloc commentaires, une ligne par retour" 'Landing speed : 74,81 Knts<br />' "$r"
not_in "FD6 la ligne de titre n'est pas répétée dans le texte du pilote" "Événements du vol :" "$r"
check_in "FD7 le HTML saisi reste échappé" "&lt;b&gt;x&lt;/b&gt;" "$r"
not_in "FD8 pas de balise <b> réelle" "<b>x</b>" "$r"
check_in "FD9 le bloc fd-comments est présent (déplacé sous la fenêtre par le script de la page)" '<div class="fd-comments">' "$r"
# commentaire du pilote seul, sur plusieurs lignes
r=$(fd44 '{"Pirep":"Beau vol\r\nAtterrissage doux <i>1</i>"}')
check_in "FD10 commentaire seul : lignes séparées par <br />" 'Beau vol<br />' "$r"
check_in "FD11 commentaire seul : HTML échappé" "&lt;i&gt;1&lt;/i&gt;" "$r"
not_in "FD12 commentaire seul : pas de tableau d'événements" 'class="fd-events"' "$r"
# ligne d'événement mal formée : affichée telle quelle, jamais perdue
r=$(fd44 '{"Pirep":"Événements du vol :\r\n21/12/2026 22:06 — Coupure moteur 2\r\nligne inattendue"}')
check_in "FD13 ligne qui n'a pas le format d'un événement : conservée dans le texte" 'ligne inattendue' "$r"
check_eq "FD14 l'événement bien formé est quand même en tableau" "1" "$(printf '%s' "$r" | grep -c 'class="fd-event-time"')"
# aucun commentaire
r=$(fd44 '{"Pirep":""}')
check_in "FD15 sans commentaire : tableau renvoyé" 'class="fd-table"' "$r"
not_in "FD16 sans commentaire : pas de bloc commentaires" 'fd-comments"' "$r"
r=$(fd44 '{"Date vol":"21-12-2026"}')
not_in "FD17 Pirep absent des données : pas de bloc commentaires" 'fd-comments"' "$r"

# pages qui ouvrent la fenêtre : conteneur du bloc commentaires et script qui y déplace fd-comments
# flights.php n'affiche la fenêtre que si le pilote a un vol : on en pose un (retiré en fin de section)
P44=$(sq "SELECT id FROM PILOTES WHERE callsign='TEST01'")
sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule,pirep_maintenance) VALUES (CURDATE(),$P44,(SELECT id FROM FLOTTE WHERE immat='F-TEST1'),'$DEP1','$ARR1',500,400,'10:00','11:00','01:00:00',0,'FD44')"
CJ44=$(mktemp)
curl -s -c "$CJ44" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
for pg44 in flights tableau_vols; do
  r=$(curl -s -b "$CJ44" "$BASE/pages/$pg44.php?lang=fr")
  check_in "FD18 $pg44.php : conteneur #vol-modal-comments dans la fenêtre" 'id="vol-modal-comments"' "$r"
  check_in "FD19 $pg44.php : le script déplace .fd-comments dans ce conteneur" "querySelector('.fd-comments')" "$r"
done
rm -f "$CJ44"
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pirep_maintenance='FD44'"

echo "== 45. Validation du compte par mail : compte inactif jusqu'au clic, lien de 48 h, renvoi, nettoyage, admin (G-17, 22/12/2026) =="
LI45=../scripts/logs/inscriptions.log
VA45=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; echo VA_NAME;')
docker rm -f simweb-smtp-verif >/dev/null 2>&1; rm -rf _mail_verif; mkdir -p _mail_verif; chmod 777 _mail_verif 2>/dev/null
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-verif --network container:simweb-web-test \
  -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" -v "$PWD/_mail_verif:/out" python:3.12-alpine python -u /s/fake_smtp.py 25 /out >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-verif python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done
ml45(){ [ -s "_mail_verif/rcpt_$1.eml" ] && python -I lire_mail.py "_mail_verif/rcpt_$1.eml" "$2" 2>&1 | tr -d '\r'; }
jeton45(){ ml45 "$1" texte | grep -o '[0-9a-f]\{64\}' | head -1; }
php45(){ MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; require "/var/www/html/includes/verification_email.php"; '"$1" 2>&1; }
CJ45=$(mktemp)
# reg45 <callsign> <prénom> <nom> <email> [piège] [jeton du formulaire] [langue] : formulaire d'inscription ; compteurs de limite remis à zéro avant
reg45(){ sq "DELETE FROM rate_limits WHERE action IN ('register','register_global')"
  curl -s --max-time 20 -b "$CJ45" -c "$CJ45" -X POST "$BASE/pages/register.php?lang=${7:-fr}" --data-urlencode "t_form=${6-$REGTOK}" --data-urlencode "ref_interne=${5:-}" --data-urlencode "callsign=$1" \
    --data-urlencode "prenom=$2" --data-urlencode "nom=$3" --data-urlencode "email=$4" --data-urlencode "motdepasse=${PW45:-Motdepasse45!}" --data-urlencode "motdepasse2=${PW45:-Motdepasse45!}"; }
conf45(){ curl -s --max-time 20 -X POST "$BASE/pages/verifier_email.php?lang=fr" --data-urlencode "token=$1"; }
lg45(){ sq "DELETE FROM rate_limits WHERE action='login'"; curl -s -X POST "$BASE/login.php?lang=fr" --data-urlencode "callsign=$1" --data-urlencode "password=$2"; }
rn45(){ curl -s -X POST "$BASE/pages/renvoyer_verification.php?lang=fr" --data-urlencode "email=$1"; }
mk45(){ wc -l < "$LI45" > _mk45 2>/dev/null || echo 0 > _mk45; }
att45(){ local mk; mk=$(cat _mk45 2>/dev/null || echo 0); for i in $(seq 1 20); do tail -n +$((mk+1)) "$LI45" 2>/dev/null | grep -qF -- "$1" && return 0; sleep 0.5; done; return 1; }
pid45(){ sq "SELECT id FROM PILOTES WHERE callsign='$1'"; }
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global','verif_renvoi','verif_renvoi_global','login'); DELETE FROM PILOTES WHERE email LIKE 've45%@example.invalid' OR callsign LIKE 'SKY945%' OR callsign LIKE 'SKY946%'; DELETE FROM verifications_email WHERE pilote_id NOT IN (SELECT id FROM PILOTES)"

# --- jeton signé du formulaire (PHP direct)
r=$(php45 '$t = inscription_jeton_creer(time() - 5); [$a, $b] = explode(".", $t);
echo inscription_jeton_controler($t), " ", inscription_jeton_controler(inscription_jeton_creer(time())), " ", inscription_jeton_controler(inscription_jeton_creer(time() - 50000)), " ",
 inscription_jeton_controler("1.abc"), " ", inscription_jeton_controler(null), " ", inscription_jeton_controler($t . "0"), " ",
 inscription_jeton_controler(($a - 1000) . "." . $b), " ", inscription_jeton_controler(inscription_jeton_creer(time() + 100));')
check_eq "VE1 jeton du formulaire : ok / trop vite / expiré / invalides (absent, altéré, heure changée) / futur" "ok trop_vite expire invalide invalide invalide invalide trop_vite" "$r"

# --- formulaire refusé : sans jeton, piège rempli, envoi trop rapide
r=$(reg45 SKY9451 Ana Quarante ve45a@example.invalid "" "")
check_in "VE2 sans jeton de formulaire : refusé" "pas pu être validé" "$r"
check_eq "VE2b aucun compte créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='ve45a@example.invalid'")"
rm -f _mail_verif/*.eml
r=$(reg45 "" Rob Ot ve45b@example.invalid "http://spam.example")
check_in "VE3 champ piège rempli : même page qu'un succès" "Inscription enregistrée !" "$r"
check_eq "VE3b ... mais aucun compte créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='ve45b@example.invalid'")"
check_eq "VE3c ... et aucun mail envoyé" "non" "$([ -s _mail_verif/rcpt_ve45b.eml ] && echo oui || echo non)"
check_in "VE3d robot tracé avec l'IP" "Inscription refusee : champ piege rempli (robot probable) - ip=" "$(tail -n 5 $LI45)"
TF45=$(regtok)
r=$(reg45 SKY9451 Ana Quarante ve45a@example.invalid "" "$TF45")
check_in "VE4 formulaire envoyé tout de suite : refusé" "pas pu être validé" "$r"
check_eq "VE4b aucun compte créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='ve45a@example.invalid'")"
check_in "VE4c refus tracé" "Inscription refusee : formulaire trop_vite" "$(tail -n 5 $LI45)"

# --- inscription valable : compte inactif, jeton en base (empreinte seulement), mail de confirmation
r=$(reg45 SKY9451 Ana Quarante ve45a@example.invalid)
check_in "VE5 inscription : message avec l'indicatif et « regardez vos mails »" "SKY9451" "$r"
check_in "VE5b message de confirmation par mail" "mail de confirmation" "$r"
check_eq "VE5c compte créé inactif" "0" "$(sq "SELECT actif FROM PILOTES WHERE callsign='SKY9451'")"
check_eq "VE5d une ligne de jeton, valable 47 à 48 h" "1 1" "$(sq "SELECT COUNT(*), TIMESTAMPDIFF(HOUR,NOW(),MAX(expires_at)) BETWEEN 47 AND 48 FROM verifications_email WHERE pilote_id=$(pid45 SKY9451)" | tr '\t' ' ')"
check_eq "VE5e mail de confirmation reçu en français" "$VA45 · Confirmez votre adresse" "$(ml45 ve45a sujet)"
J45A=$(jeton45 ve45a)
check_in "VE5f lien du bouton vers la page de confirmation" "/pages/verifier_email.php?token=$J45A" "$(ml45 ve45a html)"
check_eq "VE5g jeton jamais stocké en clair, seule l'empreinte SHA-256" "0 1" "$(sq "SELECT SUM(token_hash='$J45A'), SUM(token_hash=SHA2('$J45A',256)) FROM verifications_email" | tr '\t' ' ')"
check_in "VE5h inscription tracée avec l'IP" "Inscription enregistree (en attente de confirmation) - callsign: SKY9451" "$(tail -n 5 $LI45)"
check_eq "VE5i aucune session ouverte par l'inscription (page du compte : redirection)" "302" "$(curl -s -b "$CJ45" -o /dev/null -w '%{http_code}' "$BASE/pages/mon_compte.php")"

# --- tant que l'adresse n'est pas confirmée
r=$(lg45 SKY9451 'Motdepasse45!')
check_in "VE6 connexion avant confirmation : message précis" "pas encore confirmée" "$r"
check_in "VE6b ... avec le lien de renvoi" "renvoyer_verification.php" "$r"
r=$(lg45 SKY9451 'faux')
check_in "VE6c mauvais mot de passe : erreur générale" "Login ou mot de passe incorrect" "$r"; not_in "VE6d ... sans révéler le compte en attente" "pas encore confirmée" "$r"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('SKY9452',1,'$HASH','Desac','Quarante','ve45d0@example.invalid',0,0)"
r=$(lg45 SKY9452 testpw)
check_in "VE6e pilote désactivé par l'admin (sans jeton) : erreur générale" "Login ou mot de passe incorrect" "$r"; not_in "VE6f ... pas de message de confirmation" "pas encore confirmée" "$r"
curl -s -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9451" --data-urlencode "password=Motdepasse45!" --data-urlencode "token=tok-ve45"
check_eq "VE6g aucun jeton SimAddon pour un compte non confirmé" "0" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-ve45'")"
check_not=$(curl -s "$BASE/api/api_getCallsigns.php")
not_in "VE7 absent de la liste publique des indicatifs" "SKY9451" "$check_not"; check_in "VE7b ... les pilotes actifs y sont" "TEST01" "$check_not"
not_in "VE7c absent de la liste des pilotes du site" "SKY9451" "$(curl -s "$BASE/pages/pilotes.php?lang=fr")"

# --- le lien : GET ne confirme pas (scanner de liens), POST confirme
r=$(curl -s "$BASE/pages/verifier_email.php?token=$J45A&lang=fr")
check_in "VE8 ouvrir le lien : bouton « Confirmer mon adresse »" "Confirmer mon adresse" "$r"
check_eq "VE8b ... le compte reste inactif" "0" "$(sq "SELECT actif FROM PILOTES WHERE callsign='SKY9451'")"
mk45; r=$(conf45 "$J45A")
check_in "VE9 clic sur le bouton : adresse confirmée" "Adresse confirmée" "$r"
check_eq "VE9b compte actif, jeton supprimé" "1 0" "$(sq "SELECT actif, (SELECT COUNT(*) FROM verifications_email WHERE pilote_id=$(pid45 SKY9451)) FROM PILOTES WHERE callsign='SKY9451'" | tr '\t' ' ')"
att45 "SUCCESS: Mail de bienvenue envoye - callsign: SKY9451"; check_eq "VE9c mail de bienvenue après la confirmation" "0" "$?"
att45 "SUCCESS: Mail admin envoye (inscription) - callsign: SKY9451"; check_eq "VE9d mail à l'admin après la confirmation" "0" "$?"
check_in "VE9e confirmation tracée" "Compte confirme - callsign: SKY9451 - ip=" "$(grep 'Compte confirme' $LI45 | tail -n 1)"
r=$(conf45 "$J45A")
check_in "VE10 deuxième clic avec le même lien : refusé" "pas valable" "$r"
check_eq "VE11 connexion acceptée après confirmation" "302" "$(sq "DELETE FROM rate_limits WHERE action='login'"; curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9451" --data-urlencode "password=Motdepasse45!")"
CB45="http://127.0.0.1:50945/simaddon-callback/?token=tok-ve45"
sq "DELETE FROM rate_limits WHERE action='login'"
check_eq "VE11b connexion SimAddon d'un pilote confirmé (contrat inchangé)" "302 $CB45" "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9451" --data-urlencode "password=Motdepasse45!" --data-urlencode "token=tok-ve45" --data-urlencode "redirect=$CB45")"
check_eq "VE11c ... jeton SimAddon enregistré" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='tok-ve45'")"
sq "DELETE FROM simaddon_tokens WHERE token='tok-ve45'"
# pilote existant (avant la migration) : actif = 1, aucune ligne de jeton, se connecte comme avant
check_eq "VE11d pilote existant sans jeton : connexion inchangée" "302" "$(sq "DELETE FROM rate_limits WHERE action='login'"; curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw")"

# --- lien expiré, inventé, mal formé
reg45 SKY9453 Bob Quarante ve45c@example.invalid >/dev/null
J45C=$(jeton45 ve45c); ID45C=$(pid45 SKY9453)
sq "UPDATE verifications_email SET expires_at = NOW() - INTERVAL 1 HOUR WHERE pilote_id=$ID45C"
check_in "VE12 lien expiré : page de refus" "pas valable" "$(curl -s "$BASE/pages/verifier_email.php?token=$J45C&lang=fr")"
check_in "VE12b lien expiré : clic refusé" "pas valable" "$(conf45 "$J45C")"
check_eq "VE12c compte toujours inactif" "0" "$(sq "SELECT actif FROM PILOTES WHERE id=$ID45C")"
check_in "VE13 jeton inventé (64 caractères hexadécimaux)" "pas valable" "$(conf45 "$(printf 'ab%.0s' $(seq 1 32))")"
check_in "VE13b empreinte stockée utilisée comme jeton : refusée" "pas valable" "$(conf45 "$(sq "SELECT token_hash FROM verifications_email WHERE pilote_id=$ID45C")")"
r=$(curl -s -w ' HTTP%{http_code}' -X POST "$BASE/pages/verifier_email.php?lang=fr" --data "token[]=x")
check_in "VE13c jeton envoyé en tableau : page affichée" "HTTP200" "$r"; not_in "VE13d pas d'erreur PHP" "Uncaught" "$r"
check_in "VE13e sans jeton : refus" "pas valable" "$(curl -s "$BASE/pages/verifier_email.php?lang=fr")"

# --- renvoi du lien
sq "DELETE FROM rate_limits WHERE action IN ('verif_renvoi','verif_renvoi_global')"; rm -f _mail_verif/*.eml
r=$(rn45 ve45c@example.invalid)
check_in "VE14 renvoi : message neutre" "Si un compte en attente existe" "$r"
# le mail du renvoi part après la réponse de la page : on attend son arrivée (10 s au plus)
for i in $(seq 1 20); do [ -s _mail_verif/rcpt_ve45c.eml ] && break; sleep 0.5; done
J45C2=$(jeton45 ve45c)
check_eq "VE14b nouveau lien envoyé, différent de l'ancien" "oui" "$([ -n "$J45C2" ] && [ "$J45C2" != "$J45C" ] && echo oui || echo non)"
check_in "VE14c l'ancien lien ne marche plus" "pas valable" "$(conf45 "$J45C")"
check_in "VE14d le nouveau lien marche (bouton)" "Confirmer mon adresse" "$(curl -s "$BASE/pages/verifier_email.php?token=$J45C2&lang=fr")"
rm -f _mail_verif/*.eml
r=$(rn45 ve45c@example.invalid)
check_in "VE15 second renvoi aussitôt : même message" "Si un compte en attente existe" "$r"
check_eq "VE15b ... mais aucun nouveau mail (2 minutes entre deux envois)" "non" "$([ -s _mail_verif/rcpt_ve45c.eml ] && echo oui || echo non)"
r1=$(rn45 inconnu45@example.invalid); rm -f _mail_verif/*.eml; sq "DELETE FROM rate_limits WHERE action IN ('verif_renvoi','verif_renvoi_global')"; r2=$(rn45 ve45a@example.invalid)
check_in "VE15c adresse inconnue : même message" "Si un compte en attente existe" "$r1"
check_in "VE15d adresse d'un compte déjà confirmé : même message" "Si un compte en attente existe" "$r2"
check_eq "VE15e ... aucun mail pour un compte déjà confirmé" "non" "$([ -s _mail_verif/rcpt_ve45a.eml ] && echo oui || echo non)"
sq "DELETE FROM rate_limits WHERE action IN ('verif_renvoi','verif_renvoi_global')"
for i in 1 2 3; do rn45 inconnu45@example.invalid >/dev/null; done
check_in "VE15f 4e demande en 5 min depuis la même IP : refusée" "Trop de tentatives" "$(rn45 inconnu45@example.invalid)"
sq "DELETE FROM rate_limits WHERE action IN ('verif_renvoi','verif_renvoi_global')"

# --- réinscription : l'adresse reprend son compte en attente ; un indicatif en attente est protégé tant que son lien est valable
reg45 SKY9454 Dan Quarante ve45d@example.invalid >/dev/null; ID45D1=$(pid45 SKY9454)
r=$(PW45="Autre45!mdp" reg45 "" Dan Quarante ve45d@example.invalid)
check_in "VE16 même adresse, lien encore valable, autre mot de passe : refusée (jamais remplacé par un tiers)" "attend sa confirmation" "$r"
check_eq "VE16a ... l'ancien compte en attente est intact" "1 1" "$(sq "SELECT COUNT(*), SUM(id=$ID45D1) FROM PILOTES WHERE email='ve45d@example.invalid'" | tr '\t' ' ')"
# même personne (formulaire renvoyé : même adresse, même mot de passe) : pas de second compte, nouveau lien vers la même adresse
rm -f _mail_verif/rcpt_ve45d.eml; r=$(reg45 "" Dan Quarante ve45d@example.invalid)
check_in "VE16i formulaire renvoyé par la même personne : accepté" "mail de confirmation" "$r"
check_eq "VE16j ... aucun second compte, même indicatif" "1 $ID45D1" "$(sq "SELECT COUNT(*), MAX(id) FROM PILOTES WHERE email='ve45d@example.invalid'" | tr '\t' ' ')"
sq "UPDATE verifications_email SET expires_at = NOW() - INTERVAL 1 HOUR WHERE pilote_id=$ID45D1"
r=$(reg45 "" Dan Quarante ve45d@example.invalid)
check_in "VE16g même adresse, lien expiré : acceptée" "mail de confirmation" "$r"
check_eq "VE16b un seul compte pour l'adresse, ancien compte en attente remplacé" "1 1" "$(sq "SELECT COUNT(*), SUM(id<>$ID45D1) FROM PILOTES WHERE email='ve45d@example.invalid'" | tr '\t' ' ')"
reg45 SKY9455 Eve Quarante ve45e@example.invalid >/dev/null
r=$(reg45 SKY9455 Fay Quarante ve45f@example.invalid)
check_in "VE16c indicatif d'un compte en attente (lien valable) : refusé" "déjà utilisé" "$r"
check_eq "VE16d ancien compte intact" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='ve45e@example.invalid'")"
sq "UPDATE verifications_email SET expires_at = NOW() - INTERVAL 1 HOUR WHERE pilote_id=$(pid45 SKY9455)"
r=$(reg45 SKY9455 Fay Quarante ve45f@example.invalid)
check_in "VE16e lien expiré depuis moins de 5 jours : l'indicatif reste retenu pour son compte" "déjà utilisé" "$r"
check_eq "VE16f l'indicatif appartient toujours à l'ancien compte" "ve45e@example.invalid" "$(sq "SELECT email FROM PILOTES WHERE callsign='SKY9455'")"
r=$(reg45 SKY9455 Eve Quarante ve45e@example.invalid)
check_in "VE16h même adresse et même indicatif, lien expiré : le compte est repris" "mail de confirmation" "$r"

# --- nettoyage : comptes jamais confirmés dont le lien a expiré depuis plus de 5 jours (7 jours en tout)
mkcpt45(){ sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('$1',1,'$HASH','Net','Quarante','$2',${4:-0},${5:-0}); INSERT INTO verifications_email (pilote_id,token_hash,expires_at) SELECT id, SHA2('$1',256), NOW() - INTERVAL $3 DAY FROM PILOTES WHERE callsign='$1'"; }
mkcpt45 SKY9456 ve45n1@example.invalid 6
mkcpt45 SKY9457 ve45n2@example.invalid 6
sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule) VALUES (CURDATE() - INTERVAL 9 DAY,$(pid45 SKY9457),(SELECT id FROM FLOTTE WHERE immat='F-TEST1'),'$DEP1','$ARR1',500,400,'10:00','12:00','01:00:00',0)"
mkcpt45 SKY9458 ve45n3@example.invalid 6 1 0
mkcpt45 SKY9459 ve45n4@example.invalid 6 0 1
mkcpt45 SKY9460 ve45n5@example.invalid 2
reg45 SKY9461 Gus Quarante ve45g@example.invalid >/dev/null
check_eq "VE17 compte sans vol, lien expiré depuis 6 jours : supprimé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE callsign='SKY9456'")"
check_eq "VE17b ... son jeton aussi" "0" "$(sq "SELECT COUNT(*) FROM verifications_email WHERE token_hash=SHA2('SKY9456',256)")"
check_eq "VE17c avec un vol : conservé" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE callsign='SKY9457'")"
check_eq "VE17d administrateur : conservé" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE callsign='SKY9458'")"
check_eq "VE17e compte actif avec un jeton resté en base : conservé" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE callsign='SKY9459'")"
check_eq "VE17f lien expiré depuis 2 jours seulement : conservé" "1" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE callsign='SKY9460'")"
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$(pid45 SKY9457)"

# --- inscription et jeton dans une seule transaction : si le jeton ne peut pas s'écrire, le compte n'existe pas
sq "RENAME TABLE verifications_email TO verifications_email_hs"
r=$(reg45 SKY9462 Hal Quarante ve45h@example.invalid)
sq "RENAME TABLE verifications_email_hs TO verifications_email"
check_in "VE18 jeton impossible à écrire : erreur d'inscription" "Erreur lors de l" "$r"
check_eq "VE18b aucun compte orphelin créé" "0" "$(sq "SELECT COUNT(*) FROM PILOTES WHERE email='ve45h@example.invalid'")"

# --- admin : valider à la main, renvoyer le lien, case « Actif »
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('SKY9463',1,'$HASH','Admin','Quarante','ve45adm@example.invalid',1,1)"
CA45=$(mktemp); sq "DELETE FROM rate_limits WHERE action='login'"
curl -s -c "$CA45" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9463" --data-urlencode "password=testpw"
adm45(){ curl -s -b "$CA45" -X POST "$BASE/admin/admin_gestion_pilotes.php?lang=fr" --data-urlencode "pilote_id=$1" "${@:2}"; }
reg45 SKY9464 Ivan Quarante ve45i@example.invalid >/dev/null; I45=$(pid45 SKY9464)
r=$(adm45 $I45)
check_in "VE19 fiche d'un compte en attente : état et boutons" "attend la confirmation" "$r"; check_in "VE19b bouton de validation" "Valider sans mail" "$r"
r=$(adm45 $(pid45 SKY9451)); not_in "VE19c compte déjà confirmé : pas de bouton de validation" "Valider sans mail" "$r"
rm -f _mail_verif/*.eml; J45I=$(sq "SELECT token_hash FROM verifications_email WHERE pilote_id=$I45")
r=$(adm45 $I45 --data-urlencode "renvoyer_mail=1")
check_in "VE20 admin : renvoyer le lien" "Nouveau lien envoyé" "$r"
check_eq "VE20b ... nouveau jeton, mail reçu" "oui" "$([ -n "$(jeton45 ve45i)" ] && [ "$(sq "SELECT token_hash FROM verifications_email WHERE pilote_id=$I45")" != "$J45I" ] && echo oui || echo non)"
r=$(adm45 $I45 --data-urlencode "valider_mail=1")
check_in "VE21 admin : valider sans mail" "Compte validé" "$r"
check_eq "VE21b compte actif, jeton supprimé" "1 0" "$(sq "SELECT actif, (SELECT COUNT(*) FROM verifications_email WHERE pilote_id=$I45) FROM PILOTES WHERE id=$I45" | tr '\t' ' ')"
r=$(adm45 $(pid45 SKY9452) --data-urlencode "valider_mail=1")
check_in "VE21c compte désactivé par l'admin (sans jeton) : pas de validation" "n&#039;attend pas de confirmation" "$r"
check_eq "VE21d ... toujours inactif" "0" "$(sq "SELECT actif FROM PILOTES WHERE callsign='SKY9452'")"
reg45 SKY9465 Jo Quarante ve45j@example.invalid >/dev/null; J45=$(pid45 SKY9465)
adm45 $J45 --data-urlencode "update=1" --data-urlencode "prenom=Jo" --data-urlencode "nom=Quarante" --data-urlencode "email=ve45j@example.invalid" --data-urlencode "actif=1" --data-urlencode "grade_id=1" >/dev/null
check_eq "VE22 case « Actif » cochée sur un compte en attente : actif, jeton supprimé" "1 0" "$(sq "SELECT actif, (SELECT COUNT(*) FROM verifications_email WHERE pilote_id=$J45) FROM PILOTES WHERE id=$J45" | tr '\t' ' ')"
rm -f "$CA45"

docker rm -f simweb-smtp-verif >/dev/null 2>&1
rm -rf _mail_verif _mk45; rm -f "$CJ45"
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global','verif_renvoi','verif_renvoi_global','login'); DELETE FROM simaddon_tokens WHERE token='tok-ve45'; DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id IN (SELECT id FROM PILOTES WHERE callsign LIKE 'SKY945%' OR callsign LIKE 'SKY946%'); DELETE FROM PILOTES WHERE email LIKE 've45%@example.invalid' OR callsign LIKE 'SKY945%' OR callsign LIKE 'SKY946%'; DELETE FROM verifications_email WHERE pilote_id NOT IN (SELECT id FROM PILOTES)"

echo "== 46. Validation du compte par mail, parcours réels : SimAddon, mot de passe oublié, formulaire renvoyé, double clic, admin (testeur, 22/12/2026) =="
# Section à part (budget de 30 s : la 45 en prend déjà 22). Indicatifs SKY947x, adresses ve46*@example.invalid.
LI46=../scripts/logs/inscriptions.log
docker rm -f simweb-smtp-verif >/dev/null 2>&1; rm -rf _mail_verif46; mkdir -p _mail_verif46; chmod 777 _mail_verif46 2>/dev/null
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-verif --network container:simweb-web-test \
  -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" -v "$PWD/_mail_verif46:/out" python:3.12-alpine python -u /s/fake_smtp.py 25 /out >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-verif python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done
jeton46(){ [ -s "_mail_verif46/rcpt_$1.eml" ] && python -I lire_mail.py "_mail_verif46/rcpt_$1.eml" texte 2>&1 | tr -d '\r' | grep -o '[0-9a-f]\{64\}' | head -1; }
# reg46 <callsign> <prénom> <email> [jeton du formulaire] : formulaire d'inscription (compteurs de limite remis à zéro avant)
reg46(){ sq "DELETE FROM rate_limits WHERE action IN ('register','register_global')"; curl -s --max-time 20 -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=${4-$REGTOK}" --data-urlencode "ref_interne=" --data-urlencode "callsign=$1" --data-urlencode "prenom=$2" --data-urlencode "nom=Quarante" --data-urlencode "email=$3" --data-urlencode "motdepasse=Motdepasse46!" --data-urlencode "motdepasse2=Motdepasse46!"; }
conf46(){ curl -s --max-time 20 -X POST "$BASE/pages/verifier_email.php?lang=fr" --data-urlencode "token=$1"; }
# login46 <callsign> <mot de passe> [token] [redirect] : formulaire de connexion (navigateur ou SimAddon)
login46(){ curl -s -w ' HTTP%{http_code} %{redirect_url}' -X POST "$BASE/login.php?lang=fr" --data-urlencode "callsign=$1" --data-urlencode "password=$2" --data-urlencode "token=${3:-}" --data-urlencode "redirect=${4:-}"; }
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global','login','forgot_password','forgot_global'); DELETE FROM PILOTES WHERE email LIKE 've46%@example.invalid' OR callsign LIKE 'SKY947%'; DELETE FROM verifications_email WHERE pilote_id NOT IN (SELECT id FROM PILOTES)
  ; INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('SKY9470',1,'$HASH','Admin','Quarante','ve46adm@example.invalid',1,1),('SKY9471',1,'$HASH','Desac','Quarante','ve46d0@example.invalid',0,0)"
CA46=$(mktemp); curl -s -c "$CA46" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=SKY9470" --data-urlencode "password=testpw"

# page d'inscription laissée ouverte plus de 12 h : refus avec message, la page renvoyée porte un nouveau jeton (renvoyé à la fin, après 3 s)
r=$(reg46 "" Pia ve46p@example.invalid "$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; require "/var/www/html/includes/verification_email.php"; echo inscription_jeton_creer(time() - 43300);')")
check_in "VE30 formulaire affiché depuis plus de 12 h : refusé avec un message" "pas pu être validé" "$r"
TF46P=$(printf '%s' "$r" | grep -o 'name="t_form" value="[^"]*"' | sed 's/.*value="//; s/"$//'); T46P=$(date +%s)
# champ piège : masqué par la feuille servie (sinon un humain le verrait, le remplirait, et n'aurait ni compte ni mail)
check_in "VE31 champ piège hors écran dans la feuille de style servie" ".champ-piege { position: absolute; left: -10000px" "$(curl -s "$BASE/css/styles.css")"
check_in "VE31b champ piège hors tabulation, sans saisie automatique, facultatif" 'name="ref_interne" value="" tabindex="-1" autocomplete="off">' "$(curl -s "$BASE/pages/register.php?lang=fr")"

# SimAddon 6.1.1 à 6.1.3 (SiteConnection.Login) : navigateur sur login.php?token=&redirect=http://127.0.0.1:port/simaddon-callback/?token=, compte pas encore confirmé
reg46 SKY9472 Kim ve46k@example.invalid >/dev/null
TK46=tst46simaddon; CBK46="http://127.0.0.1:50946/simaddon-callback/?token=$TK46"
r=$(login46 SKY9472 'Motdepasse46!' "$TK46" "$CBK46")
check_in "VE23 SimAddon, compte non confirmé : page de connexion, pas de retour vers 127.0.0.1" "HTTP200" "$r"
check_in "VE23b ... message « pas encore confirmée »" "pas encore confirmée" "$r"
check_in "VE23c ... le formulaire garde le jeton de SimAddon" "name=\"token\" value=\"$TK46\"" "$r"
check_in "VE23d ... et l'adresse de retour vers SimAddon" "name=\"redirect\" value=\"$CBK46\"" "$r"
check_eq "VE23e ... aucun jeton SimAddon enregistré" "0" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='$TK46'")"
conf46 "$(jeton46 ve46k)" >/dev/null
r=$(login46 SKY9472 'Motdepasse46!' "$TK46" "$CBK46")
check_eq "VE23f confirmé dans un autre onglet, même formulaire renvoyé : retour vers SimAddon" "302 $CBK46" "${r##* HTTP}"
check_eq "VE23g ... jeton SimAddon enregistré" "1" "$(sq "SELECT COUNT(*) FROM simaddon_tokens WHERE token='$TK46'")"

# mot de passe oublié avant d'avoir confirmé : le mot de passe change, le compte reste en attente, la connexion le dit
reg46 SKY9473 Lea ve46l@example.invalid >/dev/null; J46L=$(jeton46 ve46l)
check_in "VE24 mot de passe oublié sur un compte non confirmé : message habituel" "Si un compte existe" "$(curl -s -X POST "$BASE/pages/forgot_password.php?lang=fr" --data-urlencode "email=ve46l@example.invalid")"
curl -s -o /dev/null -X POST "$BASE/pages/reset_password.php?token=$(sq "SELECT token FROM password_resets WHERE email='ve46l@example.invalid' ORDER BY id DESC LIMIT 1")&lang=fr" --data-urlencode "newpass=Nouveau46pw!"
r=$(login46 SKY9473 'Nouveau46pw!')
check_in "VE24b connexion avec le nouveau mot de passe : « pas encore confirmée », pas « incorrect »" "pas encore confirmée" "$r"
check_eq "VE24c ... compte toujours en attente, lien de l'inscription gardé" "0 1" "$(sq "SELECT p.actif, (SELECT COUNT(*) FROM verifications_email v WHERE v.pilote_id=p.id) FROM PILOTES p WHERE p.callsign='SKY9473'" | tr '\t' ' ')"
check_in "VE24d le lien reçu à l'inscription confirme toujours" "Adresse confirmée" "$(conf46 "$J46L")"
check_in "VE24e connexion avec le nouveau mot de passe acceptée" "HTTP302" "$(login46 SKY9473 'Nouveau46pw!')"

# mail pas reçu : le pilote renvoie le même formulaire (même indicatif, même adresse, lien encore valable)
reg46 SKY9474 Max ve46m@example.invalid >/dev/null; J46M1=$(jeton46 ve46m)
check_in "VE25 même formulaire renvoyé : accepté" "mail de confirmation" "$(reg46 SKY9474 Max ve46m@example.invalid)"
check_eq "VE25b un seul compte, indicatif gardé" "1 SKY9474" "$(sq "SELECT COUNT(*), MAX(callsign) FROM PILOTES WHERE email='ve46m@example.invalid'" | tr '\t' ' ')"
J46M2=$(jeton46 ve46m)
check_in "VE25c le premier lien ne marche plus" "pas valable" "$(conf46 "$J46M1")"
check_in "VE25d le second lien confirme" "Adresse confirmée" "$(conf46 "$J46M2")"

# double clic sur « Confirmer » (deux POST en même temps) : une seule confirmation, mails admin et bienvenue une seule fois
reg46 SKY9475 Noe ve46n@example.invalid >/dev/null; J46N=$(jeton46 ve46n)
MK46=$(wc -l < "$LI46")
# un seul curl, deux transferts ouverts en même temps (deux curl lancés par le shell arrivent l'un après l'autre sous Windows)
curl -s -Z --parallel-immediate --max-time 20 -X POST --data-urlencode "token=$J46N" "$BASE/pages/verifier_email.php?lang=fr" "$BASE/pages/verifier_email.php?lang=fr" > _dc46
check_eq "VE26 double clic : une seule page « Adresse confirmée »" "1" "$(grep -c 'Adresse confirmée' _dc46)"
check_eq "VE26b compte actif, jeton supprimé" "1 0" "$(sq "SELECT actif, (SELECT COUNT(*) FROM verifications_email WHERE pilote_id=p.id) FROM PILOTES p WHERE callsign='SKY9475'" | tr '\t' ' ')"
for i in $(seq 1 20); do tail -n +$((MK46+1)) "$LI46" | grep -qF "SUCCESS: Mail de bienvenue envoye - callsign: SKY9475" && break; sleep 0.5; done; sleep 0.5
check_eq "VE26c mail admin et mail de bienvenue envoyés une seule fois" "1 1" "$(tail -n +$((MK46+1)) "$LI46" | grep -c 'SUCCESS: Mail admin envoye (inscription) - callsign: SKY9475') $(tail -n +$((MK46+1)) "$LI46" | grep -c 'SUCCESS: Mail de bienvenue envoye - callsign: SKY9475')"

# pilote désactivé par l'admin (actif = 0, sans jeton, comme en prod) : ni son adresse ni son indicatif ne sont repris par une inscription
check_in "VE27 adresse d'un pilote désactivé : refusée" "Un compte avec cet email existe déjà" "$(reg46 "" Zed ve46d0@example.invalid)"
check_in "VE27b indicatif d'un pilote désactivé : refusé" "déjà utilisé" "$(reg46 SKY9471 Zed ve46z@example.invalid)"
check_eq "VE27c pilote désactivé intact (non supprimé par le nettoyage)" "1 0 ve46d0@example.invalid" "$(sq "SELECT COUNT(*), MAX(actif), MAX(email) FROM PILOTES WHERE callsign='SKY9471'" | tr '\t' ' ')"

# admin : adresse mal saisie corrigée sans cocher « Actif » ; compte absent de la comparaison des vols ; lien renvoyé à la bonne adresse
reg46 SKY9476 Oda ve46typo@example.invalid >/dev/null; O46=$(sq "SELECT id FROM PILOTES WHERE callsign='SKY9476'")
H46O=$(sq "SELECT token_hash FROM verifications_email WHERE pilote_id=$O46")
curl -s -o /dev/null -b "$CA46" -X POST "$BASE/admin/admin_gestion_pilotes.php?lang=fr" --data-urlencode "pilote_id=$O46" --data-urlencode "update=1" --data-urlencode "prenom=Oda" --data-urlencode "nom=Quarante" --data-urlencode "email=ve46o@example.invalid" --data-urlencode "grade_id=1"
check_eq "VE28 adresse corrigée par l'admin, case « Actif » non cochée : toujours en attente" "0 1 ve46o@example.invalid" "$(sq "SELECT actif, (SELECT COUNT(*) FROM verifications_email WHERE pilote_id=$O46), email FROM PILOTES WHERE id=$O46" | tr '\t' ' ')"
check_eq "VE28a adresse corrigée : l'ancien lien est invalidé, un nouveau est parti vers la nouvelle adresse" "1 oui" "$(sq "SELECT COUNT(*) FROM verifications_email WHERE pilote_id=$O46 AND token_hash<>'$H46O'" | tr -d '\r') $([ -s _mail_verif46/rcpt_ve46o.eml ] && echo oui || echo non)"
r=$(curl -s -b "$CA46" "$BASE/pages/comparer_vols.php?lang=fr")
not_in "VE29 comparaison des vols : compte en attente absent de la liste des pilotes" 'value="SKY9476"' "$r"
check_in "VE29b ... pilote confirmé présent" 'value="SKY9474"' "$r"
check_in "VE28b admin : lien renvoyé" "Nouveau lien envoyé" "$(curl -s -b "$CA46" -X POST "$BASE/admin/admin_gestion_pilotes.php?lang=fr" --data-urlencode "pilote_id=$O46" --data-urlencode "renvoyer_mail=1")"
check_in "VE28c le lien reçu à la nouvelle adresse confirme" "Adresse confirmée" "$(conf46 "$(jeton46 ve46o)")"

# fuseaux : dans Docker, PHP (Europe/Paris) a 1 h d'avance sur MariaDB (UTC) ; un lien qui expire dans 30 min à l'heure de la base marche
reg46 SKY9477 Uma ve46u@example.invalid >/dev/null; J46U=$(jeton46 ve46u)
sq "UPDATE verifications_email SET expires_at = NOW() + INTERVAL 30 MINUTE WHERE pilote_id=(SELECT id FROM PILOTES WHERE callsign='SKY9477')"
check_in "VE32 lien valable encore 30 min (heure de la base) : bouton affiché" "Confirmer mon adresse" "$(curl -s "$BASE/pages/verifier_email.php?token=$J46U&lang=fr")"
check_in "VE32b ... et clic accepté" "Adresse confirmée" "$(conf46 "$J46U")"

# page restée ouverte (suite de VE30) : le jeton de la page de refus est accepté une fois les 3 s passées
while [ $(( $(date +%s) - T46P )) -lt 4 ]; do sleep 1; done
check_in "VE30b formulaire renvoyé depuis la page de refus : accepté" "mail de confirmation" "$(reg46 "" Pia ve46p@example.invalid "$TF46P")"
check_eq "VE30c ... un compte créé, en attente" "1 0" "$(sq "SELECT COUNT(*), MAX(actif) FROM PILOTES WHERE email='ve46p@example.invalid'" | tr '\t' ' ')"

# serveur SMTP muet (connexion acceptée, aucune réponse) : l'inscription n'attend pas plus de ~20 s, le compte existe, message d'échec + lien de renvoi
docker rm -f simweb-smtp-verif >/dev/null 2>&1
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-verif --network container:simweb-web-test \
  -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" python:3.12-alpine python -u /s/fake_smtp.py 25 - muet >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-verif python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done
T33=$(date +%s); r=$(reg46 SKY9480 Muet ve46s@example.invalid); D33=$(( $(date +%s) - T33 ))
check_eq "VE33 serveur SMTP muet : l'inscription rend la main en moins de 20 s" "oui" "$([ "$D33" -lt 20 ] && echo oui || echo "non ($D33 s)")"
check_in "VE33b ... message d'échec d'envoi et lien de renvoi" "n'a pas pu être envoyé" "$r"
check_eq "VE33c ... le compte est créé, en attente, avec son jeton" "1 0 1" "$(sq "SELECT COUNT(*), MAX(actif), (SELECT COUNT(*) FROM verifications_email WHERE pilote_id=PILOTES.id) FROM PILOTES WHERE callsign='SKY9480'" | tr '\t' ' ')"
docker rm -f simweb-smtp-verif >/dev/null 2>&1
rm -rf _mail_verif46 _dc46; rm -f "$CA46"
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global','login','forgot_password','forgot_global'); DELETE FROM simaddon_tokens WHERE token='$TK46'; DELETE FROM password_resets WHERE email LIKE 've46%@example.invalid'; DELETE FROM PILOTES WHERE email LIKE 've46%@example.invalid' OR callsign LIKE 'SKY947%'; DELETE FROM verifications_email WHERE pilote_id NOT IN (SELECT id FROM PILOTES)"

echo "== 47. Repli sur mail() quand le SMTP refuse (quota d'OVH) : inscription, confirmation, mot de passe oublié (testeur, 23/12/2026) =="
# Incident du 23/12/2026 : le SMTP d'OVH refuse « 550 5.7.0 Mail quota exceeded » (200 mails/h, IP partagée) pour une adresse qui n'a rien d'invalide.
# Parcours réels du site (Apache, PHP 8.2 du conteneur du site) : le faux SMTP (port 25 du site) imite ce refus pour ovhquota@ ; la fonction mail()
# du conteneur est un faux /usr/sbin/sendmail qui range chaque message dans /tmp/via_mail (retiré en fin de section). Aucun vrai envoi.
LI47=../scripts/logs/inscriptions.log
docker rm -f simweb-smtp-repli >/dev/null 2>&1; rm -rf _mail_repli _mail_repli_sm _mk47; mkdir -p _mail_repli; chmod 777 _mail_repli 2>/dev/null
MSYS_NO_PATHCONV=1 docker run -d --rm --name simweb-smtp-repli --network container:simweb-web-test \
  -v "$PWD/fake_smtp.py:/s/fake_smtp.py:ro" -v "$PWD/_mail_repli:/out" python:3.12-alpine python -u /s/fake_smtp.py 25 /out >/dev/null
for i in $(seq 1 30); do docker exec simweb-smtp-repli python -c "import socket; socket.create_connection(('127.0.0.1',25),1)" 2>/dev/null && break; sleep 1; done
MSYS_NO_PATHCONV=1 docker exec -i -u root simweb-web-test sh -c 'rm -rf /tmp/via_mail; mkdir -p /tmp/via_mail && chmod 777 /tmp/via_mail && cat > /usr/sbin/sendmail && chmod 755 /usr/sbin/sendmail' <<'EOS'
#!/bin/sh
cat > "$(mktemp /tmp/via_mail/m.XXXXXX)"
EOS
vm47(){ rm -rf _mail_repli_sm; mkdir -p _mail_repli_sm; MSYS_NO_PATHCONV=1 docker cp simweb-web-test:/tmp/via_mail/. _mail_repli_sm >/dev/null 2>&1; }
# mt47 <partie locale> <motif> : texte du premier mail parti par mail() pour cette adresse dont le texte contient le motif (attend 5 s au plus)
mt47(){ local f t i; for i in $(seq 1 10); do vm47; for f in _mail_repli_sm/m.*; do [ -f "$f" ] || continue
    grep -q "^To: $1@" "$f" || continue; t=$(python -I lire_mail.py "$f" texte 2>&1 | tr -d '\r'); printf '%s' "$t" | grep -qF -- "$2" && { printf '%s' "$t"; return 0; }; done; sleep 0.5; done; return 1; }
# nm47 <partie locale> : nombre de mails partis par mail() pour cette adresse
nm47(){ vm47; local n=0 f; for f in _mail_repli_sm/m.*; do [ -f "$f" ] && grep -q "^To: $1@" "$f" && n=$((n+1)); done; echo $n; }
reg47(){ sq "DELETE FROM rate_limits WHERE action IN ('register','register_global')"
  curl -s --max-time 20 -X POST "$BASE/pages/register.php?lang=fr" --data-urlencode "t_form=$1" --data-urlencode "ref_interne=" --data-urlencode "callsign=$2" \
    --data-urlencode "prenom=Rep" --data-urlencode "nom=Li" --data-urlencode "email=$3" --data-urlencode "motdepasse=Motdepasse47!" --data-urlencode "motdepasse2=Motdepasse47!"; }
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global','forgot_password','forgot_global'); DELETE FROM password_resets WHERE email LIKE 've47%@example.invalid' OR email='ovhquota@example.invalid'; DELETE FROM PILOTES WHERE email IN ('ovhquota@example.invalid') OR email LIKE 've47%@example.invalid' OR callsign LIKE 'SKY948%'; DELETE FROM verifications_email WHERE pilote_id NOT IN (SELECT id FROM PILOTES)"
TA47=$(regtok); TB47=$(regtok); sleep 3.5
wc -l < "$LI47" > _mk47 2>/dev/null || echo 0 > _mk47
T47=$(date +%s)

# --- 1. inscription avec une adresse que le SMTP refuse pour cause de quota : le visiteur ne voit aucune erreur
r=$(reg47 "$TA47" SKY9481 ovhquota@example.invalid)
check_in "RM1 inscription, SMTP en quota : message « mail de confirmation » (pas d'échec d'envoi)" "mail de confirmation" "$r"
not_in "RM1b ... sans message « n'a pas pu être envoyé »" "n'a pas pu être envoyé" "$r"
check_eq "RM1c compte créé, en attente" "1 0" "$(sq "SELECT COUNT(*), MAX(actif) FROM PILOTES WHERE callsign='SKY9481'" | tr '\t' ' ')"
t=$(mt47 ovhquota "/pages/verifier_email.php?token="); J47=$(printf '%s' "$t" | grep -o '[0-9a-f]\{64\}' | head -1)
check_eq "RM1d le mail de confirmation est parti par mail() avec un lien" "oui" "$([ -n "$J47" ] && echo oui || echo non)"
check_eq "RM1e ... le SMTP ne l'a pas gardé (quota)" "non" "$([ -s _mail_repli/rcpt_ovhquota.eml ] && echo oui || echo non)"
check_eq "RM1f ... le jeton du mail est celui de la base (empreinte)" "1" "$(sq "SELECT COUNT(*) FROM verifications_email WHERE token_hash=SHA2('$J47',256) AND pilote_id=(SELECT id FROM PILOTES WHERE callsign='SKY9481')")"
check_in "RM1g envoi tracé comme réussi" "SUCCESS: Mail de confirmation envoye - callsign: SKY9481" "$(tail -n +$(( $(cat _mk47) + 1 )) "$LI47")"

# --- 2. clic sur le lien reçu par mail() : compte actif, puis mails admin et bienvenue (le bienvenue repart aussi par mail())
r=$(curl -s --max-time 20 -X POST "$BASE/pages/verifier_email.php?lang=fr" --data-urlencode "token=$J47")
check_in "RM2 clic sur le lien du mail reçu par mail() : adresse confirmée" "Adresse confirmée" "$r"
check_eq "RM2b compte actif, jeton supprimé" "1 0" "$(sq "SELECT actif, (SELECT COUNT(*) FROM verifications_email WHERE pilote_id=PILOTES.id) FROM PILOTES WHERE callsign='SKY9481'" | tr '\t' ' ')"
for i in $(seq 1 20); do tail -n +$(( $(cat _mk47) + 1 )) "$LI47" | grep -qF "SUCCESS: Mail de bienvenue envoye - callsign: SKY9481" && break; sleep 0.5; done
check_in "RM2c mail de bienvenue tracé comme réussi" "SUCCESS: Mail de bienvenue envoye - callsign: SKY9481" "$(tail -n +$(( $(cat _mk47) + 1 )) "$LI47")"
check_eq "RM2d ... il est parti par mail() (2 mails au total pour l'adresse : confirmation + bienvenue)" "2" "$(nm47 ovhquota)"
check_in "RM2e mail à l'admin (adresse acceptée par le SMTP) tracé" "SUCCESS: Mail admin envoye (inscription) - callsign: SKY9481" "$(tail -n +$(( $(cat _mk47) + 1 )) "$LI47")"

# --- 3. mot de passe oublié avec la même adresse : la page annonce l'envoi, le mail part par mail()
sq "DELETE FROM rate_limits WHERE action IN ('forgot_password','forgot_global')"
r=$(curl -s --max-time 20 -X POST "$BASE/pages/forgot_password.php?lang=fr" --data-urlencode "email=ovhquota@example.invalid")
check_in "RM3 mot de passe oublié, SMTP en quota : message de succès" "un email de réinitialisation vient d" "$r"
t=$(mt47 ovhquota "/pages/reset_password.php?token="); R47=$(printf '%s' "$t" | grep -o 'token=[0-9a-f]\{64\}' | head -1 | cut -d= -f2)
check_eq "RM3b le mail de réinitialisation est parti par mail()" "oui" "$([ -n "$R47" ] && echo oui || echo non)"
check_eq "RM3c ... avec le jeton créé en base pour cette adresse" "1" "$(sq "SELECT COUNT(*) FROM password_resets WHERE email='ovhquota@example.invalid' AND token='$R47'")"
check_eq "RM3d ... et le lien ouvre la page de nouveau mot de passe" "oui" "$([ -n "$R47" ] && [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/pages/reset_password.php?token=$R47&lang=fr")" = 200 ] && echo oui || echo non)"

# --- 4. garde-fou : SMTP en bon état = le SMTP d'abord, mail() jamais utilisé
r=$(reg47 "$TB47" SKY9482 ve47ok@example.invalid)
check_in "RM4 inscription, SMTP en bon état : message « mail de confirmation »" "mail de confirmation" "$r"
check_eq "RM4b ... le mail est passé par le SMTP" "oui" "$([ -s _mail_repli/rcpt_ve47ok.eml ] && echo oui || echo non)"
check_eq "RM4c ... mail() n'a pas été utilisé" "0" "$(nm47 ve47ok)"
D47=$(( $(date +%s) - T47 ))
check_eq "RM5 la section tient dans le budget de 30 s" "oui" "$([ "$D47" -lt 30 ] && echo oui || echo "non ($D47 s)")"

docker rm -f simweb-smtp-repli >/dev/null 2>&1
MSYS_NO_PATHCONV=1 docker exec -u root simweb-web-test sh -c 'rm -rf /tmp/via_mail /usr/sbin/sendmail'
rm -rf _mail_repli _mail_repli_sm _mk47
sq "DELETE FROM rate_limits WHERE action IN ('register','register_global','forgot_password','forgot_global','login'); DELETE FROM password_resets WHERE email LIKE 've47%@example.invalid' OR email='ovhquota@example.invalid'; DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id IN (SELECT id FROM PILOTES WHERE callsign LIKE 'SKY948%'); DELETE FROM PILOTES WHERE email IN ('ovhquota@example.invalid') OR email LIKE 've47%@example.invalid' OR callsign LIKE 'SKY948%'; DELETE FROM verifications_email WHERE pilote_id NOT IN (SELECT id FROM PILOTES)"

echo "== 48. Mails publics : plafond du site et un mail par adresse et par 2 minutes (mot de passe oublié, renvoi du lien) (23/12/2026) =="
# Section courte (budget 30 s) : rien n'attend un SMTP, adresses ve48*@example.invalid, indicatif SKY9481.
T48=$(date +%s)
cl48(){ sq "DELETE FROM rate_limits WHERE action IN ('forgot_password','forgot_global','verif_renvoi','verif_renvoi_global')"; }
fp48(){ curl -s --max-time 20 -X POST "$BASE/pages/forgot_password.php?lang=fr" --data-urlencode "email=$1"; }
rn48(){ curl -s --max-time 20 -X POST "$BASE/pages/renvoyer_verification.php?lang=fr" --data-urlencode "email=$1"; }
# heure de PHP avec le fuseau du site (celle que la page compare à expires_at), lue une fois, décalée de $1 secondes
B48=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r 'require "/var/www/html/includes/config.php"; echo date("Y-m-d H:i:s");')
E48=$(date -d "$B48" +%s)
ph48(){ date -d "@$((E48 + $1))" '+%Y-%m-%d %H:%M:%S'; }
sq "DELETE FROM password_resets WHERE email LIKE '%48@example.invalid'; DELETE FROM PILOTES WHERE email LIKE 've48%@example.invalid'"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('SKY9481',1,'x','Ve','Quarante','ve48@example.invalid',0,1)"
cl48

# --- mot de passe oublié : plafond de 20 demandes par heure pour tout le site
r=$(fp48 inconnu48@example.invalid)
check_in "PL1 mot de passe oublié sous le plafond : message habituel" "Si un compte existe" "$r"
check_eq "PL1b ... une demande comptée pour le site" "1" "$(sq "SELECT attempts FROM rate_limits WHERE ip='*' AND action='forgot_global'")"
sq "DELETE FROM rate_limits WHERE action='forgot_password'; UPDATE rate_limits SET attempts=20 WHERE action='forgot_global'"
L48a=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test sh -c "grep -c 'Mot de passe oublie refuse : plafond' /var/www/html/scripts/logs/login.log 2>/dev/null || true")
r=$(fp48 ve48@example.invalid)
check_in "PL2 plafond atteint : demandes suspendues" "momentanément suspendues" "$r"
check_eq "PL2h ... la fermeture est écrite dans le log (login.log)" "$((L48a+1))" "$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test sh -c "grep -c 'Mot de passe oublie refuse : plafond' /var/www/html/scripts/logs/login.log 2>/dev/null || true")"
check_in "PL2d ... affiché en rouge, avec la durée restante (60 minutes, fenêtre qui vient de commencer) et sans :minutes" "Réessayez dans 60 minute(s)" "$r"
check_in "PL2e ... message d'erreur, pas de succès" 'class="alert error"' "$r"
check_eq "PL2b ... aucun lien créé" "0" "$(sq "SELECT COUNT(*) FROM password_resets WHERE email='ve48@example.invalid'")"
r=$(curl -s --max-time 20 -X POST "$BASE/pages/forgot_password.php?lang=en" --data-urlencode "email=inconnu48@example.invalid"); sq "DELETE FROM rate_limits WHERE action='forgot_password'"
check_in "PL2f ... en anglais" "Email requests are temporarily suspended. Please try again in 60 minute(s)." "$r"
r=$(curl -s --max-time 20 -X POST "$BASE/pages/forgot_password.php?lang=es" --data-urlencode "email=inconnu48@example.invalid"); sq "DELETE FROM rate_limits WHERE action='forgot_password'"
check_in "PL2g ... en espagnol" "Las solicitudes de correo están suspendidas temporalmente. Inténtelo de nuevo en 60 minuto(s)." "$r"
sq "DELETE FROM rate_limits WHERE action='forgot_password'"
r=$(fp48 inconnu48@example.invalid)
check_in "PL2c ... même réponse pour une adresse inconnue (rien à deviner)" "momentanément suspendues" "$r"
sq "DELETE FROM rate_limits WHERE action='forgot_password'; UPDATE rate_limits SET first_attempt = NOW() - INTERVAL 61 MINUTE WHERE action='forgot_global'"
r=$(fp48 inconnu48@example.invalid)
check_in "PL3 après une heure : de nouveau possible" "Si un compte existe" "$r"
check_eq "PL3b ... compteur reparti à 1" "1" "$(sq "SELECT attempts FROM rate_limits WHERE ip='*' AND action='forgot_global'")"
# limite exacte : la 20e demande de l'heure passe, la 21e est refusée
sq "DELETE FROM rate_limits WHERE action='forgot_password'; UPDATE rate_limits SET attempts=19 WHERE action='forgot_global'"
check_in "PL3c 20e demande de l'heure : acceptée" "Si un compte existe" "$(fp48 inconnu48@example.invalid)"
sq "DELETE FROM rate_limits WHERE action='forgot_password'"
check_in "PL3d 21e demande de l'heure : refusée" "momentanément suspendues" "$(fp48 inconnu48@example.invalid)"

# --- mot de passe oublié : un mail par adresse et par 2 minutes
cl48
sq "INSERT INTO password_resets (email, token, expires_at) VALUES ('ve48@example.invalid', 'tok48recent', '$(ph48 3540)')"
r=$(fp48 ve48@example.invalid)
check_in "PL4 lien créé il y a 1 minute : message habituel" "Si un compte existe" "$r"
check_eq "PL4b ... aucun nouveau lien, aucun mail" "1" "$(sq "SELECT COUNT(*) FROM password_resets WHERE email='ve48@example.invalid'")"
cl48
r=$(fp48 VE48@Example.Invalid)
check_in "PL4c même adresse écrite autrement (majuscules) : même message, toujours aucun nouveau lien" "Si un compte existe" "$r"
check_eq "PL4d ... un seul lien en base" "1" "$(sq "SELECT COUNT(*) FROM password_resets WHERE LOWER(email)='ve48@example.invalid'")"
cl48
sq "UPDATE password_resets SET expires_at='$(ph48 3400)' WHERE token='tok48recent'"
r=$(fp48 ve48@example.invalid)
check_in "PL5 lien créé il y a 3 minutes : un nouveau mail est tenté (SMTP absent ici : message d'erreur)" "Erreur d&#039;envoi du mail" "$r"
check_eq "PL5b ... l'envoi raté efface son lien : réessai possible tout de suite" "1" "$(sq "SELECT COUNT(*) FROM password_resets WHERE email='ve48@example.invalid'")"
check_eq "PL5c ... l'ancien lien est resté" "tok48recent" "$(sq "SELECT token FROM password_resets WHERE email='ve48@example.invalid'")"
# le lien récent d'une AUTRE adresse ne bloque pas cette adresse-ci
cl48; sq "DELETE FROM password_resets WHERE email='ve48@example.invalid'; INSERT INTO password_resets (email, token, expires_at) VALUES ('autre48@example.invalid', 'tok48autre', '$(ph48 3590)')"
r=$(fp48 ve48@example.invalid)
check_in "PL5e lien récent d'une autre adresse : cette adresse est servie (envoi tenté)" "Erreur d&#039;envoi du mail" "$r"
# parcours : lien utilisé (mot de passe changé), nouvelle demande aussitôt : pas bloquée par le lien qui vient d'être consommé
cl48; sq "DELETE FROM password_resets WHERE email LIKE '%48@example.invalid'; INSERT INTO password_resets (email, token, expires_at) VALUES ('ve48@example.invalid', 'tok48use', '$(ph48 3590)')"
r=$(curl -s --max-time 20 -X POST "$BASE/pages/reset_password.php?token=tok48use&lang=fr" --data-urlencode "newpass=Motdepasse48!Long")
check_eq "PL5f lien récent utilisé : mot de passe changé, lien consommé" "0" "$(sq "SELECT COUNT(*) FROM password_resets WHERE token='tok48use'")"
r=$(fp48 ve48@example.invalid)
check_in "PL5g demande aussitôt après le changement : nouvel envoi tenté (le lien consommé ne bloque pas)" "Erreur d&#039;envoi du mail" "$r"

# --- renvoi du lien de confirmation : plafond de 20 demandes par heure pour tout le site
cl48
r=$(rn48 inconnu48@example.invalid)
check_in "PL6 renvoi du lien sous le plafond : message habituel" "Si un compte en attente existe" "$r"
check_eq "PL6b ... une demande comptée pour le site" "1" "$(sq "SELECT attempts FROM rate_limits WHERE ip='*' AND action='verif_renvoi_global'")"
sq "DELETE FROM rate_limits WHERE action='verif_renvoi'; UPDATE rate_limits SET attempts=20 WHERE action='verif_renvoi_global'"
L48b=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test sh -c "grep -c 'Renvoi du lien refuse : plafond' /var/www/html/scripts/logs/inscriptions.log 2>/dev/null || true")
r=$(rn48 inconnu48@example.invalid)
check_in "PL7 plafond atteint : demandes suspendues" "momentanément suspendues" "$r"
check_eq "PL7d ... la fermeture est écrite dans le log (inscriptions.log)" "$((L48b+1))" "$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test sh -c "grep -c 'Renvoi du lien refuse : plafond' /var/www/html/scripts/logs/inscriptions.log 2>/dev/null || true")"
sq "DELETE FROM rate_limits WHERE action='verif_renvoi'; UPDATE rate_limits SET first_attempt = NOW() - INTERVAL 61 MINUTE WHERE action='verif_renvoi_global'"
r=$(rn48 inconnu48@example.invalid)
check_in "PL8 après une heure : de nouveau possible" "Si un compte en attente existe" "$r"
sq "DELETE FROM rate_limits WHERE action='verif_renvoi'; UPDATE rate_limits SET attempts=19 WHERE action='verif_renvoi_global'"
check_in "PL8b 20e demande de l'heure : acceptée" "Si un compte en attente existe" "$(rn48 inconnu48@example.invalid)"
sq "DELETE FROM rate_limits WHERE action='verif_renvoi'"
check_in "PL8c 21e demande de l'heure : refusée" "momentanément suspendues" "$(rn48 inconnu48@example.invalid)"

# --- les deux plafonds sont indépendants, et celui des inscriptions n'est pas touché
cl48; sq "DELETE FROM rate_limits WHERE action IN ('register','register_global')"
sq "INSERT INTO rate_limits (ip,action,attempts,first_attempt,last_attempt) VALUES ('*','forgot_global',20,NOW(),NOW())"
r=$(rn48 inconnu48@example.invalid)
check_in "PL9 plafond du mot de passe oublié atteint : le renvoi du lien reste possible" "Si un compte en attente existe" "$r"
check_eq "PL9b ... le plafond des inscriptions n'est pas compté" "0" "$(sq "SELECT COUNT(*) FROM rate_limits WHERE action='register_global'")"
D48=$(( $(date +%s) - T48 ))
echo "   section 48 : $D48 s"
check_eq "PL10 la section tient dans le budget de 30 s" "oui" "$([ "$D48" -lt 30 ] && echo oui || echo "non ($D48 s)")"
cl48
sq "DELETE FROM password_resets WHERE email LIKE '%48@example.invalid'; DELETE FROM PILOTES WHERE email LIKE 've48%@example.invalid'"


echo "== 49. Mes vols : total des heures de vol, global et selon les filtres (23/12/2026) =="
sq "DELETE FROM PILOTES WHERE callsign='TST49'"
H49=$(php -r "echo password_hash('testpw', PASSWORD_DEFAULT);")
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('TST49',1,'$H49','Heures','Test','tst49@example.invalid',0,1)"
P49=$(sq "SELECT id FROM PILOTES WHERE callsign='TST49'")
vol49(){ sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule) VALUES (CURDATE(),$P49,(SELECT id FROM FLOTTE WHERE immat='$1'),'$DEP1','$ARR1',500,400,'10:00','23:00',$2,$3)"; }
vol49 F-TEST1 "'10:40:00'" 0
vol49 F-TEST1 "'15:35:30'" 0
vol49 F-TEST3 "'02:05:00'" 0
vol49 F-TEST3 NULL 0
vol49 F-TEST1 "'07:00:00'" 1
CJ49=$(mktemp)
sq "DELETE FROM rate_limits WHERE action='login'"
curl -s -c "$CJ49" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TST49" --data-urlencode "password=testpw"
fl49(){ curl -s -b "$CJ49" "$BASE/pages/flights.php?lang=${2:-fr}&$1"; }
r=$(fl49 "")
check_in "TH1 titre : nombre de vols et total des heures (vol annulé exclu)" 'Mes vols (4)' "$r"
check_in "TH2 total général 28 h 20 (au-delà de 24 h)" 'Temps de vol total : <strong>28 h 20</strong>' "$r"
not_in "TH3 sans filtre : pas de ligne de résultat filtré" 'trouvé(s) avec ce filtre' "$r"
r=$(fl49 "fleetType=Cessna+172")
check_in "TH4 filtre type d'avion seul : nombre de vols affiché" '2 vol(s) trouvé(s) avec ce filtre' "$r"
check_in "TH5 filtre type d'avion : total de ce type" 'Temps de vol avec ce filtre : <strong>26 h 15</strong>' "$r"
r=$(fl49 "immat=F-TEST3")
check_in "TH6 filtre immatriculation : total (vol sans durée compté 0)" 'Temps de vol avec ce filtre : <strong>2 h 05</strong>' "$r"
r=$(fl49 "fleetType=H125")
check_in "TH7 filtre sans résultat : 0 h 00" 'Temps de vol avec ce filtre : <strong>0 h 00</strong>' "$r"
check_in "TH8 anglais" 'Total flight time: <strong>28 h 20</strong>' "$(fl49 "" en)"
not_in "TH10 vol sans commentaire : aucune alerte PHP dans la page" 'Deprecated' "$(fl49 "")"
check_in "TH9 espagnol" 'Tiempo de vuelo total: <strong>28 h 20</strong>' "$(fl49 "" es)"
rm -f "$CJ49"
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P49; DELETE FROM PILOTES WHERE id=$P49"

echo "== 50. Mon compte : messages d'annulation, jeton CSRF du mot de passe, heures, top 3, temps par type d'avion (23/12/2026) =="
sq "DELETE FROM PILOTES WHERE callsign='TST50'"
H50=$(php -r "echo password_hash('testpw', PASSWORD_DEFAULT);")
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) VALUES ('TST50',1,'$H50','Compte','Test','tst50@example.invalid',0,1)"
P50=$(sq "SELECT id FROM PILOTES WHERE callsign='TST50'")
CJ50=$(mktemp)
sq "DELETE FROM rate_limits WHERE action='login'"
curl -s -c "$CJ50" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TST50" --data-urlencode "password=testpw"
mc50(){ curl -s -b "$CJ50" -c "$CJ50" "$BASE/pages/mon_compte.php?lang=${1:-fr}"; }
po50(){ local l=$1; shift; curl -s -b "$CJ50" -c "$CJ50" -X POST "$BASE/pages/mon_compte.php?lang=$l" "$@"; }
r=$(mc50)
not_in "MC1 pilote sans vol : pas de graphique" 'id="type-chart"' "$r"
TK50=$(printf '%s' "$r" | grep -o 'name="csrf_token" value="[0-9a-f]*"' | head -1 | sed 's/.*value="//; s/"$//')
check_eq "MC2 le formulaire du mot de passe porte le jeton" "1" "$(printf '%s' "$r" | grep -A2 'class="form-mdp"' | grep -c 'name="csrf_token"')"
r=$(po50 fr --data-urlencode "old_password=testpw" --data-urlencode "new_password=autrepw123" --data-urlencode "new_password_confirm=autrepw123")
check_in "MC3 changement de mot de passe sans jeton : refusé" "Le formulaire a expiré" "$r"
check_eq "MC3b ... mot de passe inchangé" "$H50" "$(sq "SELECT password FROM PILOTES WHERE id=$P50")"

vol50(){ sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule) VALUES (CURDATE(),$P50,(SELECT id FROM FLOTTE WHERE immat='$1'),'$2','$3',500,400,'10:00','23:00','$4',$5)"; }
vol50 F-TEST1 "$DEP1" "$ARR1" 10:40:00 0
vol50 F-TEST1 "$DEP1" "$ARR1" 15:35:00 0
vol50 F-TEST3 "$DEP1" "$DEP1" 02:05:00 0
vol50 F-TEST2 "$DEP2" "$ARR2" 07:00:00 1
r=$(mc50)
check_in "MC4 heures de vol au format 28 h 20" "28 h 20" "$r"
check_in "MC5 graphique présent" 'id="type-chart"' "$r"
check_in "MC5b données du graphique : par type, le plus long d'abord, vol annulé exclu" '[["Cessna 172",94500],["A320neo",7500]]' "$r"
check_eq "MC6 top aéroports : départs comptés, un vol local compté une fois" "3" "$(printf '%s' "$r" | grep -A2 "data-icao=\"$DEP1\"" | grep -o '[0-9]* vols' | head -1 | cut -d' ' -f1)"

resa50(){ sq "DELETE FROM RESERVATIONS WHERE pilote_id=$P50; INSERT INTO RESERVATIONS (ligne_id,pilote_id,immat,statut) VALUES (99050,$P50,'F-TEST1','reserved')"; sq "SELECT id FROM RESERVATIONS WHERE pilote_id=$P50"; }
an50(){ po50 "$1" --data-urlencode "cancel_reservation_id=$2" --data-urlencode "csrf_token=$TK50"; }
R50=$(resa50)
check_in "MC8 confirmation d'annulation traduite (en)" 'Confirm reservation cancellation?' "$(mc50 en)"
r=$(an50 fr "$R50")
check_in "MC9 annulation réussie : message vert" "<div class='message-success'>Réservation annulée." "$r"
r=$(an50 en "$(resa50)")
check_in "MC10 annulation réussie en anglais" "<div class='message-success'>Reservation cancelled." "$r"
r=$(an50 es 999999999)
check_in "MC11 réservation introuvable, en espagnol, en rouge" "<div class='message-error'>Reserva no encontrada." "$r"
R50=$(resa50); sq "UPDATE RESERVATIONS SET statut='cancelled' WHERE id=$R50"
r=$(an50 en "$R50")
check_in "MC12 réservation déjà annulée : refus traduit" "This reservation can no longer be cancelled." "$r"
R50=$(resa50)
sq "DROP TRIGGER IF EXISTS t50; CREATE TRIGGER t50 BEFORE UPDATE ON RESERVATIONS FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='secret-technique-50'"
r=$(an50 fr "$R50")
sq "DROP TRIGGER IF EXISTS t50"
check_in "MC13 erreur de base : message simple" "n&#039;a pas pu être annulée" "$r"
not_in "MC13b ... sans le message technique" "secret-technique-50" "$r"

r=$(po50 fr --data-urlencode "old_password=testpw" --data-urlencode "new_password=autrepw123" --data-urlencode "new_password_confirm=autrepw123" --data-urlencode "csrf_token=$TK50")
check_in "MC14 changement de mot de passe avec jeton : accepté" "<div class='message-success'>Mot de passe modifié avec succès." "$r"
# testeur 23/12 : jetons d'un autre formulaire, page restée ouverte, regroupement « Autres », heures du dernier salaire
mdp50(){ po50 fr --data-urlencode "old_password=autrepw123" --data-urlencode "new_password=encorepw123" --data-urlencode "new_password_confirm=encorepw123" "$@"; }
HA50=$(sq "SELECT password FROM PILOTES WHERE id=$P50")
r=$(mdp50 --data-urlencode "csrf_token[]=x")
check_in "MC15 jeton envoyé en tableau : refus propre" "Le formulaire a expiré" "$r"
curl -s -b "$CJ50" -c "$CJ50" -o /dev/null "$BASE/logout.php"
sq "DELETE FROM rate_limits WHERE action='login'"
curl -s -b "$CJ50" -c "$CJ50" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TST50" --data-urlencode "password=autrepw123"
r=$(mdp50 --data-urlencode "csrf_token=$TK50")
check_in "MC16 page restée ouverte, déconnexion puis reconnexion : ancien jeton refusé" "Le formulaire a expiré" "$r"
check_eq "MC16b ... mot de passe inchangé" "$HA50" "$(sq "SELECT password FROM PILOTES WHERE id=$P50")"
TK50=$(printf '%s' "$r" | grep -o 'name="csrf_token" value="[0-9a-f]*"' | head -1 | sed 's/.*value="//; s/"$//')
r=$(mdp50 --data-urlencode "csrf_token=$TK50")
check_in "MC16c ... et la page réaffichée permet de recommencer" "Mot de passe modifié avec succès." "$r"
r=$(po50 fr --data-urlencode "old_password=encorepw123" --data-urlencode "new_password=testpw123" --data-urlencode "new_password_confirm=testpw123" --data-urlencode "csrf_token=$TK50")
check_in "MC16d second changement depuis la page réaffichée (session régénérée)" "Mot de passe modifié avec succès." "$r"

sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P50; DELETE FROM FLOTTE WHERE immat LIKE 'F-T50%'; DELETE FROM FLEET_TYPE WHERE fleet_type LIKE 'Type50%'"
for n in A B; do
  sq "INSERT INTO FLEET_TYPE (fleet_type,cout_horaire,cout_appareil) VALUES ('Type50 <$n>',1,1); INSERT INTO FLOTTE (fleet_type,immat) VALUES (LAST_INSERT_ID(),'F-T50$n')"
done
vm50(){ sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule) VALUES (DATE_FORMAT(CURDATE() - INTERVAL 1 MONTH,'%Y-%m-15'),$P50,$1,'$DEP1','$ARR1',500,400,'10:00','23:00','$2',0)"; }
i=7
for immat in F-T50A F-TEST1 F-TEST2 F-TEST3 F-TEST4 F-TEST5 F-T50B; do vm50 "(SELECT id FROM FLOTTE WHERE immat='$immat')" "0$i:00:00"; i=$((i-1)); done
vm50 999999 00:20:00
sq "INSERT INTO SALAIRES (id_pilote,date_de_paiement,montant) VALUES ($P50,DATE_FORMAT(CURDATE(),'%Y-%m-01'),100)"
r=$(mc50)
check_in "MC17 plus de 5 types : les 5 premiers, puis « Autres » (types restants + appareil disparu), nom échappé" '[["Type50 \u003CA\u003E",25200],["Cessna 172",21600],["PA-44 Seminole",18000],["A320neo",14400],["H125",10800],["Autres",12000]]' "$r"
check_in "MC17b légende : nom de type échappé" 'Type50 &lt;A&gt;</td>' "$r"
not_in "MC17c ... jamais en HTML brut" 'Type50 <A>' "$r"
check_eq "MC18b ... 28 h 20 pour le mois payé" "1" "$(printf '%s' "$r" | grep -cF "heures volées :</strong> 28 h 20</p>")"
sq "DELETE FROM SALAIRES WHERE id_pilote=$P50; DELETE FROM FLOTTE WHERE immat LIKE 'F-T50%'; DELETE FROM FLEET_TYPE WHERE fleet_type LIKE 'Type50%'"
rm -f "$CJ50"
sq "DELETE FROM RESERVATIONS WHERE pilote_id=$P50; DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=$P50; DELETE FROM PILOTES WHERE id=$P50"

echo "== 51. Fonds gris perle sur toutes les pages : plus de blanc écrit en dur (23/12/2026) =="
BL51='background(-color)?: *(#ffffff|#fff|white|#f7fbff|#fafdff|#fafaf5|#f7fafc|#f9f9f9|#f8f9fa|#f4f6f8|#f4f8fb|#f8faff|#f7f7fa|#f5f5f5|#f6f6f6)\b'
r=$(grep -rniE "$BL51" ../css/styles.css ../pages ../admin ../index.php ../login.php ../includes/menu_logged.php ../includes/menu_guest.php ../includes/flight_details_table.php | grep -vE -- '--fond-' | head -5)
check_eq "FG1 aucun fond blanc ou blanchâtre écrit en dur (feuille de style et pages)" "" "$r"
r=$(curl -s "$BASE/css/styles.css")
check_in "FG2 teinte de la page définie" '--fond-page:#dfe3e8' "$r"
check_in "FG3 teinte du contenu définie" '--fond-contenu:#eef0f3' "$r"
check_in "FG4 teinte des cadres définie" '--fond-carte:#f7f8f9' "$r"
CJ51=$(mktemp); sq "DELETE FROM rate_limits WHERE action='login'"
curl -s -c "$CJ51" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
sq "INSERT INTO CARNET_DE_VOL_GENERAL (date_vol,pilote_id,appareil_id,depart,destination,fuel_depart,fuel_arrivee,heure_depart,heure_arrivee,temps_vol,annule) VALUES (CURDATE(),(SELECT id FROM PILOTES WHERE callsign='TEST01'),(SELECT id FROM FLOTTE WHERE immat='F-TEST1'),'$DEP1','$ARR1',500,400,'23:58','23:59','00:01:00',0)"
not_in "FG5 Carnet de vol : vol sans commentaire ni mission, aucune alerte PHP" 'Deprecated' "$(curl -s -b "$CJ51" "$BASE/pages/tableau_vols.php?lang=fr")"
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE heure_depart='23:58' AND heure_arrivee='23:59'"; rm -f "$CJ51"

echo "== 52. Vol crashé : le fret est perdu (import, saisie manuelle, annulation) ; phrases du Trésorier (27/12/2026) =="
sq "DELETE FROM CARNET_DE_VOL_GENERAL WHERE pilote_id=(SELECT id FROM PILOTES WHERE callsign='TEST01') AND fuel_depart BETWEEN 5200 AND 5299"
sq "UPDATE PILOTES SET password='$HASH', actif=1 WHERE callsign='TEST01'; DELETE FROM rate_limits WHERE action='login'"
# jeton propre à la section : celui du seed (token-test-123) ne survit pas à la batterie complète
sq "DELETE FROM simaddon_tokens WHERE token='token-52'; INSERT INTO simaddon_tokens (user_id, token, expires_at) SELECT id,'token-52',NULL FROM PILOTES WHERE callsign='TEST01'"
sq "DROP TABLE IF EXISTS _fret52; CREATE TABLE _fret52 AS SELECT ident, fret FROM AEROPORTS WHERE ident IN ('$DEP1','$ARR1')"
raz52(){ sq "UPDATE FLOTTE SET status=0, controle_a_faire=0, etat=100, compteur_immo=0, en_vol=0 WHERE immat='F-TEST1'; UPDATE AEROPORTS SET fret=1000000 WHERE ident='$DEP1'; UPDATE AEROPORTS SET fret=500000 WHERE ident='$ARR1'"; }
fr52(){ sq "SELECT CONCAT((SELECT fret FROM AEROPORTS WHERE ident='$DEP1'),' ',(SELECT fret FROM AEROPORTS WHERE ident='$ARR1'))"; }
# imp52 <carburant départ> <charge> <note>
imp52(){ curl -s -X POST "$BASE/api/api_import_vol_direct.php" --data "callsign=TEST01" --data "immatriculation=F-TEST1" --data "departure_icao=$DEP1" --data "arrival_icao=$ARR1" \
    --data "departure_fuel=$1" --data "arrival_fuel=300" --data "departure_time=10:00" --data "arrival_time=11:00" --data "payload=$2" --data "note_du_vol=$3" --data "mission=Vol%20Libre" --data "session_token=token-52"; }
vid52(){ sq "SELECT id FROM CARNET_DE_VOL_GENERAL WHERE fuel_depart=$1 AND annule=0 ORDER BY id DESC LIMIT 1"; }
rec52(){ sq "SELECT commentaire FROM finances_recettes WHERE reference_type='vol' AND reference_id=$(vid52 $1) ORDER BY id DESC LIMIT 1"; }
raz52
check_in "FC1 crash envoyé par SimAddon : vol accepté" '"status":"success"' "$(imp52 5201 100 1)"
check_eq "FC1b fret retiré du départ, pas livré à l'arrivée" "999900 500000" "$(fr52)"
check_in "FC1c recette du vol : fret perdu indiqué" "(fret perdu)" "$(rec52 5201)"
V52C=$(vid52 5201)
raz52
check_in "FC2 vol normal (note 2) : accepté" '"status":"success"' "$(imp52 5202 200 2)"
check_eq "FC2b fret livré comme avant" "999800 500200" "$(fr52)"
not_in "FC2c pas de mention de fret perdu" "fret perdu" "$(rec52 5202)"
V52N=$(vid52 5202)
raz52
CJ52=$(mktemp); curl -s -c "$CJ52" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=TEST01" --data-urlencode "password=testpw"
D52=$(date -d '-1 day' +%Y-%m-%d)
r=$(curl -s -b "$CJ52" -X POST "$BASE/pages/saisie_manuelle.php?lang=fr" --data-urlencode "callsign=TEST01" --data-urlencode "immatriculation=F-TEST1" \
    --data-urlencode "departure_icao=$DEP1" --data-urlencode "arrival_icao=$ARR1" --data-urlencode "departure_fuel=5203" --data-urlencode "arrival_fuel=300" \
    --data-urlencode "departure_datetime=${D52}T12:00" --data-urlencode "arrival_datetime=${D52}T13:00" --data-urlencode "payload=300" --data-urlencode "note_du_vol=1" --data-urlencode "mission=Vol Libre")
check_in "FC3 crash en saisie manuelle : vol ajouté" "Vol ajouté avec succès" "$r"
check_eq "FC3b fret retiré du départ, pas livré" "999700 500000" "$(fr52)"
check_in "FC3c recette du vol : fret perdu indiqué" "(fret perdu)" "$(rec52 5203)"
# Crash d'avant la règle (fret livré, recette sans la mention) : l'annulation continue de le retirer de l'arrivée
raz52; imp52 5204 400 1 >/dev/null; V52A=$(vid52 5204)
sq "UPDATE finances_recettes SET commentaire=REPLACE(commentaire,' (fret perdu)','') WHERE reference_type='vol' AND reference_id=$V52A"
sq "UPDATE PILOTES SET admin=1 WHERE callsign='SKY0707'"
sq "INSERT INTO PILOTES (callsign,grade_id,password,prenom,nom,email,admin,actif) SELECT 'SKY0707',1,'$HASH','Super','Admin','sup@example.invalid',1,1 FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM PILOTES WHERE callsign='SKY0707')"
sq "UPDATE PILOTES SET password='$HASH', actif=1, admin=1 WHERE callsign='SKY0707'; DELETE FROM rate_limits WHERE action='login'"
CK52=$(mktemp); curl -s -c "$CK52" -o /dev/null -X POST "$BASE/login.php" --data-urlencode "callsign=SKY0707" --data-urlencode "password=testpw"
AN52="$BASE/admin/admin_annulation_vol.php"
sim52(){ curl -s -b "$CK52" -c "$CK52" -X POST "$AN52?lang=${2:-fr}" --data "vol_id=$1" --data "motif=test52" --data "action=simulate"; }
TOK52=$(sim52 "$V52C" | grep -o 'name="csrf_token" value="[0-9a-f]*"' | head -1 | sed 's/.*value="//;s/"//')
can52(){ curl -s -b "$CK52" -o /dev/null -X POST "$AN52?lang=fr" --data "vol_id=$1" --data "motif=test52" --data "action=cancel" --data "confirm_cancel=1" --data "csrf_token=$TOK52"; }
check_in "FC4 récapitulatif d'un crash : fret perdu, rien retiré de la destination" "rien n'est retiré de la destination" "$(sim52 "$V52C" | sed "s/&#039;/'/g")"
check_in "FC4b en anglais" "nothing is removed from the destination" "$(sim52 "$V52C" en)"
check_in "FC4c en espagnol" "no se retira nada del destino" "$(sim52 "$V52C" es)"
check_in "FC4d vol normal : texte habituel" "les retirer de la destination" "$(sim52 "$V52N")"
check_in "FC4e crash d'avant la règle : texte habituel" "les retirer de la destination" "$(sim52 "$V52A")"
raz52; can52 "$V52C"
check_eq "FC5 annulation d'un crash : fret rendu au départ, arrivée inchangée" "1000100 500000" "$(fr52)"
raz52; can52 "$V52N"
check_eq "FC6 annulation d'un vol normal : comme avant" "1000200 499800" "$(fr52)"
raz52; can52 "$V52A"
check_eq "FC7 annulation d'un crash d'avant la règle : retiré de l'arrivée" "1000400 499600" "$(fr52)"
# La mention écrite par la saisie manuelle est elle aussi reconnue à l'annulation (testeur, 27/12/2026)
V52M=$(vid52 5203); raz52; can52 "$V52M"
check_eq "FC8 annulation d'un crash saisi à la main : fret rendu au départ, arrivée inchangée" "1000300 500000" "$(fr52)"
raz52
check_in "FC9 crash à vide (charge 0) : accepté" '"status":"success"' "$(imp52 5205 0 1)"
not_in "FC9b pas de mention de fret perdu" "fret perdu" "$(rec52 5205)"
V52Z=$(vid52 5205); can52 "$V52Z"
check_eq "FC9c annulation d'un crash à vide : aucun fret bougé" "1000000 500000" "$(fr52)"
# Trésorier : 8 phrases par humeur dans les trois langues, une différente à chaque ouverture
QK=$(MSYS_NO_PATHCONV=1 docker exec simweb-web-test php -r '$ko=[]; foreach(["fr","en","es"] as $l){ $t=include "/var/www/html/lang/$l.php"; foreach(["happy","ok","neutral","worried","panic"] as $m){ $v=[]; for($i=1;$i<=8;$i++){ $k="tresorier_quote_$m".($i>1?"_$i":""); if(empty($t[$k])) $ko[]="$l:$k"; else $v[]=$t[$k]; } if(count(array_unique($v))!==count($v)) $ko[]="$l:$m doublon"; } } echo $ko ? implode(" ",array_slice($ko,0,4)) : "ok";' 2>&1)
check_eq "TQ1 8 phrases différentes par humeur en FR, EN, ES" "ok" "$QK"
q52(){ curl -s -b "$CJ52" -c "$CJ52" "$BASE/pages/tresorier.php?lang=${1:-fr}" | tr -d '\r' | grep -A1 'class="tresorier-quote"' | tail -1 | sed 's/^ *//'; }
prec=""; rep=0; vues=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do q=$(q52); [ "$q" = "$prec" ] && rep=$((rep+1)); prec="$q"; vues="$vues$q"$'\n'; done
check_eq "TQ2 jamais deux fois de suite la même phrase (12 ouvertures)" "0" "$rep"
n=$(printf '%s' "$vues" | sort -u | grep -c .); if [ "$n" -ge 3 ]; then ok "TQ3 les phrases tournent ($n différentes)"; else ko "TQ3 les phrases tournent | $n différente(s)"; fi
not_in "TQ4 aucune clé affichée à la place d'une phrase" "tresorier_quote" "$vues"
rm -f "$CJ52" "$CK52"
raz52
sq "UPDATE AEROPORTS a JOIN _fret52 b ON b.ident=a.ident SET a.fret=b.fret; DROP TABLE _fret52"
sq "DELETE FROM simaddon_tokens WHERE token='token-52'"

echo "== Résultat: $PASS OK, $FAIL KO =="
[ "$FAIL" -eq 0 ]
