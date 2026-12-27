<?php
/*
-------------------------------------------------------------
 Script : api_import_vol_direct.php
 Emplacement : api/

 Description :
 API REST permettant d'importer un vol ACARS en base via une requête POST.
 Vérifie et formate les données reçues, rejette les vols invalides, met à jour le fret, la flotte, les finances, le carnet de vol, et applique l'usure.
 Toutes les opérations et erreurs sont enregistrées dans api/logs/importer_vol_direct.log via logMsg().

 Fonctionnement :
 1. Vérifie la méthode HTTP (POST uniquement).
 2. Vérifie la présence et la validité des champs requis dans $_POST.
 3. Formate et nettoie les données reçues.
 4. Contrôles métier : validité des données, existence du pilote et de l'avion, détection doublons.
 5. Met à jour le fret, la flotte, les finances, le carnet de vol, et l'usure.
    Après l'enregistrement (commit) : libère l'avion resté « en vol » si le flying=0 de SimAddon s'est perdu
    (libererAvionArrive, 09/12/2026 ; jamais d'erreur renvoyée à SimAddon pour cette étape).
 6. Logue chaque étape et erreur dans le fichier log.
 7. Retourne une réponse JSON indiquant le succès ou l'erreur.
 8. Après la réponse seulement (lot 3, 07/12/2026) : mail au pilote (vol enregistré ou rejeté, dans sa langue, sauf case
    décochée dans « Mon Compte » ou rejet pour doublon) et mail à l'admin si le vol est rejeté. Voir envoyerMailsVolApresReponse().
    Corps et codes HTTP de la réponse inchangés (SimAddon 6.1.1 à 6.1.3).

 Utilisation :
 - À appeler via une requête HTTP POST depuis un client ACARS ou une interface web.
 - Vérifier le log en cas d'anomalie ou d'échec d'opération.

 Auteur :
 - Automatisé avec GitHub Copilot
-------------------------------------------------------------
*/

// Tout est tamponné : la réponse peut être terminée (Content-Length) avant les mails, voir terminerReponse()
ob_start();

// Connexion BDD
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/mail_utils.php';
require_once __DIR__ . '/../includes/fonctions_financieres.php';
require_once __DIR__ . '/../includes/fonctions_importer_vol.php';
require_once __DIR__ . '/../includes/fonctions_maintenance.php';
require_once __DIR__ . '/../includes/fonctions_controle_vol.php';
require_once __DIR__ . '/../includes/calcul_cout.php';
require_once __DIR__ . '/../includes/api_auth.php';
require_once __DIR__ . '/../lang.php';

date_default_timezone_set('Europe/Paris');
$logFile = dirname(__DIR__) . '/scripts/logs/importer_vol_direct.log';
$mailSummaryEnabled = false; // Active l'envoi du mail récapitulatif (mettre à false pour désactiver)

// Réponse en JSON
header('Content-Type: application/json');

// file_put_contents('/tmp/acars_post.txt', print_r($_POST, true), FILE_APPEND);

// Refuser toute méthode autre que POST
if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405); // Méthode non autorisée
    echo json_encode(['status' => 'error', 'message' => 'Méthode non autorisée']);
    exit;
}

// Récupération des données POST
$data = $_POST;

// Champs obligatoires
$required = [
    'callsign', 'immatriculation', 'departure_icao', 'departure_fuel', 'departure_time',
    'arrival_icao', 'arrival_fuel', 'arrival_time', 'payload', 'note_du_vol', 'mission','session_token'
];

// Vérification des champs requis
foreach ($required as $field) {
    if (!isset($data[$field]) || trim($data[$field]) === '') {
        http_response_code(400); // Mauvaise requête
        echo json_encode(['status' => 'error', 'message' => "Champ requis manquant ou vide : $field"]);
        exit;
    }
}

$session_token = $data['session_token'];

// G-05 : le jeton doit être valide et appartenir au pilote du callsign (HTTP 401 sinon, vol non enregistré)
api_require_pilote($pdo, $session_token, $data['callsign'], $logFile, ' Le vol reste dans le carnet local de SimAddon : renvoyez-le après reconnexion.');


// Formatage et nettoyage
// M-02 : heures au format de la langue de Windows ("14:30", "2:30 PM", "14 h 30", "14.30"...)
$departure_time = normaliserHeureVol($data['departure_time']);
$arrival_time = normaliserHeureVol($data['arrival_time']);
$heuresInvalides = [];
if ($departure_time === null) { $heuresInvalides[] = "Heure de départ illisible : '" . substr($data['departure_time'], 0, 40) . "'"; $departure_time = '00:00:00'; }
if ($arrival_time === null) { $heuresInvalides[] = "Heure d'arrivée illisible : '" . substr($data['arrival_time'], 0, 40) . "'"; $arrival_time = '00:00:00'; }
$callsign = trim($data['callsign']);
$immat = trim($data['immatriculation']);
$departure_icao = strtoupper(trim($data['departure_icao']));
$arrival_icao = strtoupper(trim($data['arrival_icao']));
$departure_fuel = floatval($data['departure_fuel']);
$arrival_fuel = floatval($data['arrival_fuel']);
$payload = floatval($data['payload']);
$note = intval($data['note_du_vol']);
$commentaire = isset($data['commentaire']) ? trim($data['commentaire']) : '';
$mission = trim($data['mission']);
// Champs optionnels envoyés par le SimAddon pour valider un vol de contrôle post-maintenance
$stall_ok = !empty($data['stall_ok']);
$engine_cut_ok = !empty($data['engine_cut_ok']);
// Diagnostic : loggue les champs de vol de contrôle reçus (stall_ok / engine_cut_ok) pour tracer ce que l'ACARS envoie
logMsg("[api_import_vol_direct] Champs contrôle reçus: stall_ok=" . ($stall_ok ? '1' : '0') . " engine_cut_ok=" . ($engine_cut_ok ? '1' : '0'), $logFile);
$horodateur = date("Y-m-d H:i:s");
$tracegps = isset($data['tracegps']) ? trim($data['tracegps']) : '';

logMsg("[api_import_vol_direct] ✅ Début traitement vol (callsign: $callsign)", $logFile);
// Données communes des mails du vol (envoyés après la réponse)
$mailVol = [
    'callsign' => $callsign, 'immat' => $immat, 'icao_dep' => $departure_icao, 'icao_arr' => $arrival_icao,
    'mission' => $mission, 'note' => $note, 'payload' => $payload, 'fuel_dep' => $departure_fuel, 'fuel_arr' => $arrival_fuel,
    'heure_dep' => $departure_time, 'heure_arr' => $arrival_time, 'commentaire' => $commentaire, 'source' => 'SimAddon',
];
$mailVolEnregistre = null;
$estDoublon = false;
// Harmonisation avec importer_vol.php :
try {
    $erreurs = $heuresInvalides;

    // 1. Contrôles basiques
    if (!$callsign || !$immat || !$departure_icao || !$arrival_icao) {
        $erreurs[] = "Vol invalide : données manquantes (callsign, immat, depart ou destination)";
    }

    if ($note < 1 || $note > 10) {
        $erreurs[] = "Note du vol invalide ($note) pour le vol";
    }

    // 2. Contrôle carburant nul : départ à 0 (carburant non lu) ou consommation à 0.
    // Une arrivée à 0 est réelle (crash, panne sèche) : acceptée depuis le 16/12/2026.
    $conso = $departure_fuel - $arrival_fuel;
    if ($departure_fuel == 0 || $conso == 0) {
        $erreurs[] = "Vol rejeté automatiquement : carburant au départ ou consommation à 0";
    } elseif ($arrival_fuel == 0 && !is_numeric(str_replace(',', '.', trim($data['arrival_fuel'])))) {
        // illisible (ex. "abc") : floatval donne 0, refusé comme avant que l'arrivée à 0 soit acceptée
        $erreurs[] = "Vol rejeté automatiquement : carburant à l'arrivée illisible";
    }

    // 3. Vérification du pilote
    $stmtPilote = $pdo->prepare("SELECT id FROM PILOTES WHERE callsign = :callsign");
    $stmtPilote->execute(['callsign' => $callsign]);
    $pilote = $stmtPilote->fetch();
    if (!$pilote) {
        $erreurs[] = "Pilote '$callsign' introuvable dans PILOTES.";
    }

    // 4. Vérification de l'avion actif
    $stmtAvion = $pdo->prepare("SELECT f.id, f.controle_a_faire, ft.type AS categorie FROM FLOTTE f LEFT JOIN FLEET_TYPE ft ON f.fleet_type = ft.id WHERE f.immat = :immat AND f.actif = 1");
    $stmtAvion->execute(['immat' => $immat]);
    $avion = $stmtAvion->fetch(PDO::FETCH_ASSOC);
    if (!$avion) {
        $erreurs[] = "Avion '$immat' introuvable ou inactif dans FLOTTE.";
    } else {
        // 4b. Vol de contrôle post-maintenance : l'avion en attente n'accepte que la mission de contrôle,
        // et une mission de contrôle exige stall_ok (+ engine_cut_ok pour un bimoteur)
        $erreurControle = null;
        if (!verifierVolControle($pdo, (int)$avion['id'], $mission, $stall_ok, $engine_cut_ok, $erreurControle)) {
            $erreurs[] = $erreurControle;
        }
        // 4c. Compatibilité mission / type d'appareil (ex. pas de mission Liner sur un monomoteur)
        if (!empty($avion['categorie']) && !missionCompatibleAvecType($pdo, $mission, $avion['categorie'])) {
            $erreurs[] = "Mission '$mission' incompatible avec un appareil de type {$avion['categorie']}.";
        }
    }

    // 5. Vérification des doublons
    $estDoublon = detecterDoublonVol($pdo, $callsign, $departure_icao, $arrival_icao, $departure_fuel, $arrival_fuel, $payload, $note, $mission, $logFile);
    if ($estDoublon) {
        $erreurs[] = "Vol doublon détecté pour le pilote '$callsign' (depart=$departure_icao, dest=$arrival_icao, payload=$payload, fuelDep=$departure_fuel, fuelArr=$arrival_fuel, note=$note, mission=$mission)";        
    }

    // Si erreurs, rejeter le vol avec tous les motifs
    if (!empty($erreurs)) {
        foreach ($erreurs as $err) {
            logMsg("[api_import_vol_direct] ❌ $err", $logFile);
        }
        rejeterVolDirect($pdo, $callsign, $immat, $departure_icao, $arrival_icao, $departure_fuel, $arrival_fuel, $departure_time, $arrival_time, $payload, $commentaire, $note, $mission, implode(' | ', $erreurs), $horodateur, $logFile);
        // S-01 / M-10 : code HTTP d'erreur, pour que SimAddon (6.1.1 compris) affiche le refus
        http_response_code(422);
        echo json_encode(['status' => 'error', 'message' => implode(' | ', $erreurs)]);
        // Mails (admin, et pilote sauf doublon) après la réponse : SimAddon reçoit le refus tout de suite
        envoyerMailsVolApresReponse($pdo, $mailVol + [
            'statut' => 'rejete', 'motif' => implode(' | ', $erreurs), 'doublon' => (bool)$estDoublon,
        ], $logFile, 'api_import_vol_direct');
        return;
    }

    // M-01 : tout l'enregistrement du vol dans une transaction (fret, carnet, flotte, finances, usure)
    $pdo->beginTransaction();

    // 6. Traitement du fret
    if ($payload > 0) {
        $fret_transporte = deduireFretDepart($departure_icao, $payload, $logFile);
        // Crash (note 1) : le fret parti est perdu avec l'appareil, rien n'arrive (27/12/2026)
        if ($note !== 1) ajouterFretDestination($arrival_icao, $fret_transporte, $logFile);
    }

    // 7. Calcul du coût du vol
    $distance = ComputeFlightDistance($departure_icao, $arrival_icao);
    logMsg("[api_import_vol_direct] Distance calculée : $distance NM", $logFile);
    $majoration_mission = getMajorationMission($mission);
    $cout_horaire = getCoutHoraire($immat);
    $carburant = $departure_fuel - $arrival_fuel;
    // Temps de vol : arrivée - départ, ou durée sans les pauses si SimAddon l'envoie (flight_time_seconds, facultatif)
    $temps_vol = calculerTempsVol($departure_time, $arrival_time, $data['flight_time_seconds'] ?? null, $logFile);
    $cout_vol = calculerRevenuNetVol($payload, $temps_vol,$distance, $majoration_mission, $carburant, $note, $cout_horaire,$immat);

    // 8. Ajout au carnet de vol avec le coût
    $vol_id = remplirCarnetVolGeneral($horodateur, $callsign, $immat, $departure_icao, $arrival_icao, $departure_fuel, $arrival_fuel, $payload, $departure_time, $arrival_time, $mission, $commentaire, $note, $cout_vol, $temps_vol, $logFile);
    logMsg("[api_import_vol_direct] Ajout au carnet de vol : callsign=$callsign, immat=$immat, depart=$departure_icao, dest=$arrival_icao, payload=$payload, cout_vol=$cout_vol", $logFile);

    // 8b. Si c'était un vol de contrôle post-maintenance, l'appareil redevient disponible
    if ($vol_id && missionEstControle($pdo, $mission) && avionEnAttenteControle($pdo, (int)$avion['id'])) {
        marquerControleEffectue($pdo, (int)$avion['id'], $immat, $vol_id, $logFile);
    }

    // 9. Ajout de la trace GPS si fournie
    if (empty($tracegps)) {
        $tracegps = "Aucune trace GPS fournie pour le vol $vol_id";
    }else{
        // M-05 : une trace GPS refusée n'empêche plus l'enregistrement du vol
        try {
            ajouterTraceGPS($vol_id, $tracegps, $logFile);
            logMsg("[api_import_vol_direct] Ajout de la trace GPS ajoutée pour le vol ID $vol_id", $logFile);
        } catch (PDOException $eTrace) {
            logMsg("[api_import_vol_direct] ⚠ Trace GPS refusée pour le vol ID $vol_id, vol gardé sans trace : " . $eTrace->getMessage(), $logFile);
        }
    }
    
    // 10. Mise à jour de la flotte
    mettreAJourFlotte($immat, $arrival_fuel, $callsign, $arrival_icao, $logFile);
    logMsg("[api_import_vol_direct] Mise à jour flotte : immat=$immat, fuel=$arrival_fuel, callsign=$callsign, localisation=$arrival_icao", $logFile);

    // 11. Mettre à jour finances
    mettreAJourFinances($immat, $cout_vol, $logFile);
    logMsg("[api_import_vol_direct] Mise à jour finances : immat=$immat, cout_vol=$cout_vol", $logFile);

    // 12. Mise à jour de la balance commerciale via fonction dédiée
    $commentaire = "Vol importé depuis ACARS : $departure_icao -> $arrival_icao, pilote: $callsign, immat: $immat";
    // « (fret perdu) » : lu par admin_annulation_vol.php pour ne pas retirer de la destination un fret jamais livré
    mettreAJourRecettes($cout_vol, $vol_id, $immat, $callsign, 'vol', 'Recette vol ACARS' . ($note === 1 && $payload > 0 ? ' (fret perdu)' : ''));
    logMsg("[api_import_vol_direct] Ajout recette dans finances_recettes : cout_vol=$cout_vol, vol_id=$vol_id", $logFile);

    // 13. Usure
    deduireUsure($immat, $note, $logFile);
    logMsg("[api_import_vol_direct] Usure avion $immat, note=$note", $logFile);

    // 14. Mise en maintenance crash immédiate si note = 1 (sans attendre le script nuit)
    if ($note === 1) {
        $stmtCrashData = $pdo->prepare("
            SELECT f.id, ft.cout_maintenance, ft.fleet_type AS type_nom
            FROM FLOTTE f
            LEFT JOIN FLEET_TYPE ft ON f.fleet_type = ft.id
            WHERE f.immat = :immat
        ");
        $stmtCrashData->execute(['immat' => $immat]);
        $avionCrash = $stmtCrashData->fetch(PDO::FETCH_ASSOC);

        if ($avionCrash) {
            $avionCrashId = $avionCrash['id'];
            $cout_maintenance_crash = floatval($avionCrash['cout_maintenance'] ?? 0);
            $type_nom_crash = $avionCrash['type_nom'] ?? '';

            // Récupérer le multiplicateur crash (défaut : 3)
            $multiplicateur_crash = 3;
            $stmtMult = $pdo->prepare("SELECT valeur FROM VARIABLES_CONFIG WHERE nom = 'multiplicateur_crash'");
            $stmtMult->execute();
            $valMult = $stmtMult->fetchColumn();
            if ($valMult !== false && is_numeric($valMult)) {
                $multiplicateur_crash = intval($valMult);
            }

            // Entrée immédiate en maintenance crash (status=2 déjà positionné par deduireUsure)
            $stmtMaint = $pdo->prepare("UPDATE FLOTTE SET compteur_immo = 1, nb_maintenance = (nb_maintenance + 1) WHERE id = :id");
            $stmtMaint->execute(['id' => $avionCrashId]);
            logMsg("[api_import_vol_direct] ❌ CRASH — $immat mise en maintenance crash immédiate (×$multiplicateur_crash)", $logFile);

            // Enregistrement du coût de maintenance crash (l'assurance en prend 90 %, 11/12/2026)
            if ($cout_maintenance_crash > 0) {
                $cout_crash = coutMaintenanceCrash($cout_maintenance_crash, $multiplicateur_crash);
                $commentaire_crash = "Maintenance crash (×$multiplicateur_crash, assurance 90 %) — $immat ($type_nom_crash)";
                mettreAJourDepenses($cout_crash, $vol_id, $immat, $callsign, 'maintenance_crash', $commentaire_crash);
                logMsg("[api_import_vol_direct] Coût maintenance crash enregistré : {$cout_crash} € pour $immat (×$multiplicateur_crash)", $logFile);
                // Enregistrement dans MAINTENANCES_LOG
                logMaintenance($pdo, $avionCrashId, 'crash', 0, 0, $cout_crash, $commentaire_crash, $logFile);
            }
        }
    }

    $pdo->commit();

    // 14b. Vol enregistré : l'avion n'est plus en vol, même si le flying=0 de SimAddon s'est perdu (09/12/2026).
    // Après le commit : une erreur ici ne peut ni annuler le vol ni changer la réponse (tracée seulement).
    // function_exists : si ce fichier arrive en prod avant includes/fonctions_importer_vol.php, le vol reste accepté
    if (function_exists('libererAvionArrive')) libererAvionArrive($pdo, $immat, $callsign, $departure_icao, $logFile);

    // 15. Envoi du mail recapitulatif enrichi
    if ($mailSummaryEnabled && function_exists('sendSummaryMail')) {
        $subject = "[SimWeb] Rapport import vol direct ACARS - " . date('d/m/Y H:i');
        $body = "Bonjour,\r\n\r\nImport d'un vol ACARS direct termine.\r\n\r\n";
        // Nettoyer les caracteres speciaux pour eviter problemes SMTP
        $callsign_clean = iconv('UTF-8', 'ASCII//TRANSLIT//IGNORE', $callsign);
        $immat_clean = iconv('UTF-8', 'ASCII//TRANSLIT//IGNORE', $immat);
        $mission_clean = iconv('UTF-8', 'ASCII//TRANSLIT//IGNORE', $mission);
        $body .= "Pilote : " . $callsign_clean . "\r\n";
        $body .= "Trajet : " . $departure_icao . " -> " . $arrival_icao . "\r\n";
        $body .= "Immatriculation : " . $immat_clean . "\r\n";
        $body .= "Mission : " . $mission_clean . "\r\n";
        // Formater payload avec une virgule comme séparateur décimal et ajouter l'unité Kg
        $payload_fmt = number_format(floatval($payload), 2, ',', '');
        $body .= "Payload : {$payload_fmt} Kg\r\n";
        $body .= "Note : " . intval($note) . "\r\n";
        // Formater le montant de la recette avec une virgule comme séparateur décimal
        $cout_vol_fmt = number_format(floatval($cout_vol), 2, ',', '');
        $body .= "Recettes du vol : {$cout_vol_fmt} EUR\r\n";
        if ($note === 1 && isset($cout_crash)) {
            $cout_crash_fmt = number_format(floatval($cout_crash), 2, ',', '');
            $body .= "\r\n/!\\ CRASH DETECTE /!\\\r\n";
            $body .= "L'appareil $immat_clean a ete place en maintenance crash immediate.\r\n";
            $body .= "Cout maintenance crash (x$multiplicateur_crash, assurance 90%) : {$cout_crash_fmt} EUR\r\n";
        }
        
        $body .= "\r\n\r\nCeci est un message automatique.\r\n";
        // Lot 3 : envoyé après la réponse, avec les mails du vol (envoyerMailsVol, recap_admin)
        $recapAdminApi = ['subject' => $subject, 'body' => $body];
    }

    logMsg("[api_import_vol_direct] ✅ Vol traité avec succès (callsign: $callsign)", $logFile);
    $compagnyName = t('company_name');
    echo json_encode(['status' => 'success', 'message' => "Thank you for flying with $compagnyName!"]);
    $mailVolEnregistre = $mailVol + ['statut' => 'enregistre', 'temps_vol' => $temps_vol, 'recette' => $cout_vol];
    if (isset($recapAdminApi)) {
        $mailVolEnregistre['recap_admin'] = $recapAdminApi;
    }
} catch (Throwable $e) {
    if ($pdo->inTransaction()) {
        $pdo->rollBack();
    }
    logMsg("[api_import_vol_direct] ❌ Erreur : " . $e->getMessage(), $logFile);
    http_response_code(500); // Erreur serveur
    echo json_encode(['status' => 'error', 'message' => '❌ Erreur serveur : vol non enregistré, réessayez plus tard.']);
}

// 16. Mail au pilote « vol enregistré » : après la réponse, hors du try ci-dessus (une erreur de mail ne doit pas
// être journalisée comme « vol non enregistré »)
if ($mailVolEnregistre !== null) {
    envoyerMailsVolApresReponse($pdo, $mailVolEnregistre, $logFile, 'api_import_vol_direct');
}
